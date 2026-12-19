package dev.ondori.digues.calls

import android.content.Context
import dev.ondori.digues.core.wire
import dev.ondori.digues.domain.*
import dev.ondori.digues.domain.IceServer
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.*
import kotlinx.serialization.SerializationException
import org.webrtc.*
import org.webrtc.PeerConnection.*

/** One shared EGL context. All native calls and disposal are serialized, independently of the UI. */
private object RtcRuntime {
    val worker = Dispatchers.IO.limitedParallelism(1)
    lateinit var egl: EglBase
    private lateinit var factory: PeerConnectionFactory

    fun initialize(context: Context): PeerConnectionFactory {
        if (!::factory.isInitialized) {
            PeerConnectionFactory.initialize(PeerConnectionFactory.InitializationOptions.builder(context)
                .setEnableInternalTracer(false).createInitializationOptions())
            Logging.enableLogToDebugOutput(Logging.Severity.LS_NONE)
            egl = EglBase.create()
            factory = PeerConnectionFactory.builder()
                .setVideoEncoderFactory(DefaultVideoEncoderFactory(egl.eglBaseContext, true, true))
                .setVideoDecoderFactory(DefaultVideoDecoderFactory(egl.eglBaseContext))
                .createPeerConnectionFactory()
        }
        return factory
    }
}

/** Detach the renderer before Android releases its surface. */
internal class FrameSink : VideoSink {
    private var target: VideoSink? = null
    @Synchronized fun attach(sink: VideoSink) { target = sink }
    @Synchronized fun detach(sink: VideoSink) { if (target === sink) target = null }
    @Synchronized override fun onFrame(frame: VideoFrame) { target?.onFrame(frame) }
}

internal sealed interface RtcUpdate {
    data class Media(val egl: EglBase.Context) : RtcUpdate
    data class Local(val camera: Boolean, val front: Boolean, val canFlip: Boolean) : RtcUpdate
    data class Remote(val state: MutedState) : RtcUpdate
    data object Connected : RtcUpdate
    data object Lost : RtcUpdate
    data object Failed : RtcUpdate
    data object CameraFailed : RtcUpdate
}

internal class RtcSession(
    private val context: Context,
    private val relay: Boolean,
    private val update: (RtcUpdate) -> Unit
) : Observer {
    val local = FrameSink()
    val remote = FrameSink()
    private val worker = RtcRuntime.worker
    private val scope = CoroutineScope(SupervisorJob() + worker)
    private val closing = AtomicBoolean()
    private val gathered = CompletableDeferred<Unit>()
    private val early = ArrayDeque<String>()
    private lateinit var pc: PeerConnection
    private var audioSource: AudioSource? = null
    private var videoSource: VideoSource? = null
    private var audio: AudioTrack? = null
    private var video: VideoTrack? = null
    private var capture: CameraVideoCapturer? = null
    private var texture: SurfaceTextureHelper? = null
    private var trickle: DataChannel? = null
    private var muted: DataChannel? = null
    private var microphoneOn = true
    private var cameraOn = false
    private var front = true
    private var frontId: String? = null
    private var backId: String? = null
    private val canFlip get() = frontId != null && backId != null
    private var switching = false

    suspend fun negotiate(servers: List<IceServer>, video: Boolean, offer: String?): String = withContext(worker) {
        check(!closing.get())
        if (relay) require(servers.any { it.hasTurn })
        val factory = RtcRuntime.initialize(context)
        val config = RTCConfiguration(servers.map {
            PeerConnection.IceServer.builder(it.urls).setUsername(it.username.orEmpty())
                .setPassword(it.credential.orEmpty()).createIceServer()
        }).apply {
            iceTransportsType = if (relay) IceTransportsType.RELAY else IceTransportsType.ALL
            iceCandidatePoolSize = 1
            bundlePolicy = BundlePolicy.MAXBUNDLE
            sdpSemantics = SdpSemantics.UNIFIED_PLAN
        }
        pc = requireNotNull(factory.createPeerConnection(config, this@RtcSession))
        trickle = channel("iceTrickling", 1)
        muted = channel("mutedState", 3)
        val stream = listOf("localStream")
        audioSource = factory.createAudioSource(MediaConstraints())
        audio = factory.createAudioTrack("localAudioTrack", requireNotNull(audioSource)).also {
            it.setEnabled(microphoneOn)
            pc.addTrack(it, stream)
        }
        videoSource = factory.createVideoSource(false)
        this@RtcSession.video = factory.createVideoTrack("localVideoTrack", requireNotNull(videoSource)).also {
            // Negotiate a camera transceiver even on audio calls so either end can enable video later.
            it.setEnabled(false)
            it.addSink(local)
            pc.addTrack(it, stream)
        }
        update(RtcUpdate.Media(RtcRuntime.egl.eglBaseContext))
        if (video) setCapture(true)
        if (offer != null) describe { pc.setRemoteDescription(it, SessionDescription(SessionDescription.Type.OFFER, offer)) }
        val sdp = requireNotNull(describe {
            if (offer == null) pc.createOffer(it, MediaConstraints()) else pc.createAnswer(it, MediaConstraints())
        })
        describe { pc.setLocalDescription(it, sdp) }
        withTimeoutOrNull(8_000) { gathered.await() }
        check(!closing.get())
        val description = pc.localDescription?.description ?: sdp.description
        if (relay) check(description.lineSequence().any { it.startsWith("a=candidate:") && " typ relay" in it })
        description
    }

    suspend fun accept(answer: String) = withContext(worker) {
        describe { pc.setRemoteDescription(it, SessionDescription(SessionDescription.Type.ANSWER, answer)) }
        Unit
    }

    private suspend fun describe(action: (SdpObserver) -> Unit): SessionDescription? {
        check(!closing.get())
        val result = CompletableDeferred<SessionDescription?>()
        action(object : SdpObserver {
            override fun onCreateSuccess(sdp: SessionDescription) { result.complete(sdp) }
            override fun onSetSuccess() { result.complete(null) }
            override fun onCreateFailure(reason: String) { result.completeExceptionally(IllegalStateException()) }
            override fun onSetFailure(reason: String) { result.completeExceptionally(IllegalStateException()) }
        })
        return withTimeout(12_000) { result.await() }
    }

    private fun dispatch(block: () -> Unit) {
        scope.launch {
            if (closing.get()) return@launch
            try { block() } catch (_: RuntimeException) { update(RtcUpdate.Failed) }
        }
    }

    fun microphone(enabled: Boolean) = dispatch {
        microphoneOn = enabled
        audio?.setEnabled(enabled)
        sendState()
    }

    fun camera(enabled: Boolean) = dispatch { setCapture(enabled) }

    fun flip() = dispatch {
        if (!cameraOn || switching || !canFlip) return@dispatch
        val next = (if (front) backId else frontId) ?: return@dispatch
        switching = true
        capture?.switchCamera(object : CameraVideoCapturer.CameraSwitchHandler {
            override fun onCameraSwitchDone(isFrontCamera: Boolean) = dispatch {
                switching = false
                front = isFrontCamera
                update(RtcUpdate.Local(cameraOn, front, canFlip))
            }

            override fun onCameraSwitchError(reason: String) = dispatch {
                switching = false
                update(RtcUpdate.CameraFailed)
            }
        }, next)
    }

    private val cameraEvents = object : CameraVideoCapturer.CameraEventsHandler {
        override fun onCameraError(reason: String) = lost()
        override fun onCameraDisconnected() = lost()
        override fun onCameraFreezed(reason: String) = lost()
        override fun onCameraOpening(name: String) = Unit
        override fun onFirstFrameAvailable() = Unit
        override fun onCameraClosed() = Unit

        private fun lost() = dispatch {
            if (cameraOn) {
                setCapture(false)
                update(RtcUpdate.CameraFailed)
            }
        }
    }

    private fun setCapture(enabled: Boolean) {
        try {
            if (enabled && capture == null) {
                val cameras = if (Camera2Enumerator.isSupported(context)) Camera2Enumerator(context) else Camera1Enumerator(true)
                val devices = cameras.deviceNames
                frontId = devices.firstOrNull(cameras::isFrontFacing)
                backId = devices.firstOrNull(cameras::isBackFacing)
                val id = frontId ?: backId ?: devices.first()
                front = cameras.isFrontFacing(id)
                val capturer = requireNotNull(cameras.createCapturer(id, cameraEvents))
                capture = capturer
                texture = SurfaceTextureHelper.create("Digues Camera", RtcRuntime.egl.eglBaseContext)
                capturer.initialize(texture, context, requireNotNull(videoSource).capturerObserver)
            }
            if (enabled && !cameraOn) capture?.startCapture(1280, 720, 30)
            if (!enabled && cameraOn) capture?.stopCapture()
            cameraOn = enabled
        } catch (_: Exception) {
            cameraOn = false
            update(RtcUpdate.CameraFailed)
        }
        video?.setEnabled(cameraOn)
        update(RtcUpdate.Local(cameraOn, front, canFlip))
        sendState()
    }

    private fun channel(label: String, number: Int): DataChannel {
        val channel = requireNotNull(pc.createDataChannel(label, DataChannel.Init().apply {
            negotiated = true
            id = number
        }))
        channel.registerObserver(object : DataChannel.Observer {
            override fun onBufferedAmountChange(amount: Long) = Unit
            override fun onStateChange() = dispatch {
                if (channel.state() != DataChannel.State.OPEN) return@dispatch
                if (number == 1) while (early.isNotEmpty()) channel.text(early.removeFirst()) else sendState()
            }
            override fun onMessage(buffer: DataChannel.Buffer) {
                if (buffer.binary || buffer.data.remaining() !in 1..8192) return
                val bytes = ByteArray(buffer.data.remaining()).also { buffer.data.get(it) }
                dispatch {
                    try {
                        if (number == 1) {
                            val ice = wire.decodeFromString<Candidate>(bytes.decodeToString())
                            if (ice.valid) pc.addIceCandidate(IceCandidate(ice.sdpMid, ice.sdpMLineIndex, ice.candidate))
                        } else update(RtcUpdate.Remote(wire.decodeFromString<MutedState>(bytes.decodeToString())))
                    } catch (_: SerializationException) {
                        // An older peer can send an unsupported control frame. Continue the media stream.
                    }
                }
            }
        })
        return channel
    }

    private fun DataChannel.text(value: String) = send(DataChannel.Buffer(ByteBuffer.wrap(value.toByteArray()), false))

    private fun sendState() {
        muted?.takeIf { it.state() == DataChannel.State.OPEN }?.text(wire.encodeToString(MutedState(microphoneOn, cameraOn)))
    }

    override fun onIceCandidate(found: IceCandidate) = dispatch {
        val ice = Candidate(found.sdp, found.sdpMLineIndex, found.sdpMid)
        if (!ice.valid || relay && !ice.relay) return@dispatch
        if (ice.relay) gathered.complete(Unit)
        if (!gathered.isCompleted && ice.reflexive) scope.launch { delay(150); gathered.complete(Unit) }
        val data = wire.encodeToString(ice)
        val channel = trickle
        if (channel != null && channel.state() == DataChannel.State.OPEN) channel.text(data)
        else if (early.size < 256) early.addLast(data)
    }

    override fun onIceGatheringChange(state: IceGatheringState) {
        if (state == IceGatheringState.COMPLETE) gathered.complete(Unit)
    }

    override fun onConnectionChange(state: PeerConnectionState) = dispatch {
        when (state) {
            PeerConnectionState.CONNECTED -> update(RtcUpdate.Connected)
            PeerConnectionState.DISCONNECTED -> update(RtcUpdate.Lost)
            PeerConnectionState.FAILED -> update(RtcUpdate.Failed)
            else -> Unit
        }
    }

    override fun onIceConnectionChange(state: IceConnectionState) {
        if (state == IceConnectionState.FAILED) dispatch { update(RtcUpdate.Failed) }
    }
    override fun onTrack(transceiver: RtpTransceiver) = dispatch {
        (transceiver.receiver.track() as? VideoTrack)?.addSink(remote)
    }
    override fun onSignalingChange(state: SignalingState) = Unit
    override fun onIceConnectionReceivingChange(receiving: Boolean) = Unit
    override fun onIceCandidatesRemoved(candidates: Array<out IceCandidate>) = Unit
    override fun onAddStream(stream: MediaStream) = Unit
    override fun onRemoveStream(stream: MediaStream) = Unit
    override fun onDataChannel(channel: DataChannel) = Unit
    override fun onRenegotiationNeeded() = Unit

    fun close() {
        if (!closing.compareAndSet(false, true)) return
        gathered.complete(Unit)
        scope.launch {
            try {
                for (channel in listOfNotNull(trickle, muted)) {
                    channel.unregisterObserver()
                    channel.close()
                    channel.dispose()
                }
                if (::pc.isInitialized) pc.dispose()
                capture?.dispose()
                texture?.dispose()
                video?.removeSink(local)
                video?.dispose()
                audio?.dispose()
                videoSource?.dispose()
                audioSource?.dispose()
            } finally { scope.cancel() }
        }
    }
}
