package dev.ondori.digues.calls

import android.Manifest.permission.*
import android.content.Intent
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import androidx.compose.runtime.*
import dev.ondori.digues.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import java.util.UUID
import kotlinx.coroutines.*
import org.webrtc.EglBase

internal enum class CallPhase { Ringing, Connecting, Active }
internal enum class CallPermission { Join, Video }

internal class ActiveCall(
    val key: ChatKey, val chat: ChatInfo, val hasVideo: Boolean, val offer: String? = null, messageId: Long? = null
) {
    val signals = CallSignals(key, messageId)
    val uri = Uri.Builder().scheme("digues-call").authority("session").appendPath(key.accountId.toString())
        .appendPath(key.chatId.toString()).appendPath((messageId ?: 0L).toString()).appendPath(UUID.randomUUID().toString()).build()
    val waiting get() = offer != null && phase == CallPhase.Ringing
    var phase by mutableStateOf(if (offer != null) CallPhase.Ringing else CallPhase.Connecting)
    var permission by mutableStateOf(if (offer == null) CallPermission.Join else null)
    var connectedAt by mutableLongStateOf(0L)
    var muted by mutableStateOf(false)
    var speaker by mutableStateOf(hasVideo)
    var camera by mutableStateOf(false)
    var front by mutableStateOf(true)
    var canFlip by mutableStateOf(false)
    var remote by mutableStateOf(MutedState(true, hasVideo))
    var egl by mutableStateOf<EglBase.Context?>(null)
    var comparison by mutableStateOf<MessageKeyComparison.Result?>(null)
    var minimized by mutableStateOf(false)
    var rtc: RtcSession? = null
    var setup: Job? = null
    var placing = false
    var enableCamera = false
    var tone: Job? = null
    var timeout: Job? = null
}

internal class Calls(private val store: AppStore) {
    private val app get() = store.app
    private val scope get() = store.scope
    private val pending = mutableSetOf<MessageKey>()
    private val audio = CallAudio(app) { scope.launch { current?.let(::end) } }
    var current by mutableStateOf<ActiveCall?>(null)
        private set

    fun place(key: ChatKey, chat: ChatInfo?, video: Boolean) {
        if (current != null || store.changing || key.accountId != store.accountId || chat?.id != key.chatId ||
            !chat.canCall()) return
        show(ActiveCall(key, chat, video))
    }

    private fun show(call: ActiveCall) {
        current = call
        store.inCall = true
        store.reconcile()
        if (call.waiting) {
            val alert = try { CallService.alert(app, call) } catch (_: RuntimeException) { false }
            if (!alert && store.foreground) {
                call.tone = store.action {
                    withContext(Dispatchers.IO) {
                        val sound = RingtoneManager.getRingtone(app, RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE))
                            ?: return@withContext
                        try {
                            if (Build.VERSION.SDK_INT >= 28) sound.isLooping = true
                            sound.play()
                            awaitCancellation()
                        } finally { sound.stop() }
                    }
                }
            }
        }
        timeout(call, 75_000)
        scope.launch {
            val keys = optional { MessageKeyComparison.load(store.client, call.key) }
            if (current === call) call.comparison = keys
        }
    }

    fun open(intent: Intent) {
        val call = current?.takeIf { it.uri == intent.data } ?: return
        call.minimized = false
        if (intent.action == CallService.ANSWER) answer(call)
    }

    fun answer(call: ActiveCall) {
        if (call !== current || !call.waiting) return
        stopRinger(call)
        call.phase = CallPhase.Connecting
        call.permission = CallPermission.Join
    }

    fun camera(call: ActiveCall) {
        if (call !== current || call.egl == null) return
        if (call.camera) call.rtc?.camera(false)
        else call.permission = CallPermission.Video
    }

    fun mute(call: ActiveCall) {
        if (call !== current) return
        call.muted = !call.muted
        call.rtc?.microphone(!call.muted)
    }

    fun speaker(call: ActiveCall) {
        if (call !== current) return
        if (audio.route(!call.speaker)) call.speaker = !call.speaker
    }

    fun granted(call: ActiveCall) {
        val request = call.permission ?: return
        if (call !== current) return
        call.permission = null
        if (!app.granted(RECORD_AUDIO)) {
            store.error = R.string.d_calls_need_access_to_the_microphone_you_can_allow_it_in_settings
            end(call)
            return
        }
        val camera = app.granted(CAMERA) && (request == CallPermission.Video || call.hasVideo)
        if (!camera && request == CallPermission.Video) {
            store.error = R.string.d_no_camera_available
            return
        }
        call.enableCamera = camera
        try {
            CallService.start(app, camera)
        } catch (_: RuntimeException) { failed(call) }
    }

    fun serviceReady(call: ActiveCall) {
        if (call !== current) return
        if (call.rtc != null) {
            if (call.enableCamera) call.rtc?.camera(true)
            return
        }
        audio.start(call.speaker)
        val rtc = RtcSession(app, store.options.relayCalls) { result ->
            scope.launch { updated(call, result) }
        }
        call.rtc = rtc
        call.setup = run(call) {
            val account = call.key.accountId
            val servers = optional {
                val json = store.client.rpc<String>("ice_servers", account)
                wire.decodeFromString<List<IceServer>>(json)
            }.orEmpty()
            val sdp = rtc.negotiate(servers, call.enableCamera, call.offer)
            if (current !== call) return@run
            if (call.offer == null) {
                call.placing = true
                val id = try {
                    store.client.rpc<Long>("place_outgoing_call", account, call.key.chatId, sdp, call.hasVideo)
                } finally { call.placing = false }
                if (current !== call) {
                    hangUp(account, id)
                    return@run
                }
                call.phase = CallPhase.Ringing
                call.tone = store.action { audio.ringback() }
                for (early in call.signals.placed(id)) receive(early)
            } else {
                store.client.command("accept_incoming_call", account, requireNotNull(call.signals.messageId), sdp)
                if (current === call && call.phase != CallPhase.Active) timeout(call, 35_000)
            }
        }
    }

    private fun run(call: ActiveCall, block: suspend () -> Unit) = scope.launch {
        try {
            block()
        } catch (_: TimeoutCancellationException) {
            failed(call)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            if (current === call) failed(call) else if (call.signals.messageId == null) idle()
        }
    }

    fun receive(event: CoreEvent) {
        if (event.kind !in callEvents && !event.overflow) return
        if (event.overflow) {
            current?.let { call ->
                val id = call.signals.messageId ?: return
                scope.launch {
                    val info = optional { store.client.rpc<CallInfo>("call_info", call.key.accountId, id) }
                    if (info?.terminal == true) finish(call, false)
                }
            }
            return
        }
        val id = MessageKey(event.contextId, event.msgId ?: return)
        val key = ChatKey(id.accountId, event.chatId ?: return)
        if (event.kind == "IncomingCall") {
            val offer = event.callInfo ?: return
            if (current != null || store.changing || !pending.add(id)) return
            scope.launch {
                val chat = optional { store.client.getBasicChatInfo(key) }
                if (pending.remove(id) && chat?.id == key.chatId && !chat.isMuted && chat.canCall() &&
                    current == null && !store.changing && store.profiles.any { it.id == key.accountId }) {
                    show(ActiveCall(key, chat, event.hasVideo == true, offer, id.messageId))
                }
            }
            return
        }
        val ended = event.kind == "CallEnded" || event.kind == "IncomingCallAccepted" && event.fromThisDevice == false
        if (ended) pending.remove(id)
        val call = current ?: return
        if (!call.signals.matches(event)) return
        if (ended) {
            finish(call, false)
        } else if (event.kind == "OutgoingCallAccepted" && call.offer == null && call.phase == CallPhase.Ringing) {
            val answer = event.callInfo ?: return
            call.phase = CallPhase.Connecting
            stopRinger(call)
            timeout(call, 35_000)
            call.setup = run(call) { requireNotNull(call.rtc).accept(answer) }
        }
    }

    private fun updated(call: ActiveCall, event: RtcUpdate) {
        if (call !== current) return
        when (event) {
            is RtcUpdate.Media -> {
                call.egl = event.egl
                if (call.muted) call.rtc?.microphone(false)
            }
            is RtcUpdate.Local -> {
                call.camera = event.camera
                call.front = event.front
                call.canFlip = event.canFlip
            }
            is RtcUpdate.Remote -> call.remote = event.state
            RtcUpdate.Connected -> {
                stopRinger(call)
                call.timeout?.cancel()
                if (call.connectedAt == 0L) call.connectedAt = SystemClock.elapsedRealtime()
                call.phase = CallPhase.Active
            }
            RtcUpdate.Lost -> {
                call.phase = CallPhase.Connecting
                timeout(call, 15_000)
            }
            RtcUpdate.Failed -> failed(call)
            RtcUpdate.CameraFailed -> store.error = R.string.d_no_camera_available
        }
    }

    private fun timeout(call: ActiveCall, ms: Long) {
        call.timeout?.cancel()
        call.timeout = scope.launch {
            delay(ms)
            if (call.waiting) finish(call, false) else failed(call)
        }
    }

    fun failed(call: ActiveCall) {
        if (current !== call) return
        // A peer can close the media connection before its hangup reaches the relay.
        if (call.connectedAt == 0L) store.error = R.string.d_the_call_couldn_t_start
        end(call)
    }

    private fun stopRinger(call: ActiveCall) {
        call.tone?.cancel()
        call.tone = null
        CallService.cancelAlert(app)
    }

    fun end(call: ActiveCall) = finish(call, true)

    private fun finish(call: ActiveCall, send: Boolean) {
        if (call !== current) return
        current = null
        call.timeout?.cancel()
        // Let an in-flight placement return its id so we can end that exact call.
        if (!call.placing) call.setup?.cancel()
        stopRinger(call)
        call.rtc?.close()
        try {
            audio.stop()
        } finally {
            CallService.stop(app)
            val id = call.signals.messageId
            if (send && id != null) hangUp(call.key.accountId, id)
            else if (!call.placing) idle()
        }
    }

    private fun hangUp(account: Long, id: Long) {
        store.action(R.string.d_call_failed) {
            try { store.client.command("end_call", account, id) } finally { idle() }
        }
    }

    private fun idle() {
        if (current != null) return
        store.inCall = false
        store.reconcile()
        store.refresh()
    }

    private companion object {
        val callEvents = setOf("IncomingCall", "IncomingCallAccepted", "OutgoingCallAccepted", "CallEnded")
    }
}
