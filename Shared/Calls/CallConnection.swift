import AVFoundation
import Foundation
@preconcurrency import WebRTC

/// One WebRTC peer connection, speaking the protocol of Delta Chat's other clients: the SDP travels through core, the
/// ICE candidates found later through the negotiated `iceTrickling` channel and the camera/microphone state through
/// `mutedState`.
@MainActor @Observable
final class CallConnection: NSObject {
    private(set) var localVideo: RTCVideoTrack?
    private(set) var remoteVideo: RTCVideoTrack?
    /// What the peer says on `mutedState`; until it says anything, its first SDP decides.
    private(set) var remoteVideoEnabled: Bool
    /// The media path broke for good (`.failed`); the call can't recover.
    var onFailure: (() -> Void)?

    @ObservationIgnored private var peer: RTCPeerConnection?
    @ObservationIgnored private var iceChannel: RTCDataChannel?
    @ObservationIgnored private var mutedChannel: RTCDataChannel?
    /// Candidates found before `iceTrickling` opened.
    @ObservationIgnored private var pendingCandidates: [Data] = []
    @ObservationIgnored private var audioTrack: RTCAudioTrack?
    @ObservationIgnored private var capturer: RTCCameraVideoCapturer?
    @ObservationIgnored private var hasEnoughCandidates = false
    @ObservationIgnored private var candidateWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var facing: AVCaptureDevice.Position = .front
    private(set) var isMicrophoneOn = true
    private(set) var isCameraOn: Bool

    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory()
    }()

    static let relayOnlyKey = "callsRelayOnly"

    init(iceServers: [IceServer], video: Bool) {
        isCameraOn = video
        remoteVideoEnabled = video
        super.init()
        let config = RTCConfiguration()
        // Relay only: the peer sees the relay's address, never this device's; without a TURN server the call fails.
        config.iceTransportPolicy = UserDefaults.standard.bool(forKey: Self.relayOnlyKey) ? .relay : .all
        config.bundlePolicy = .maxBundle
        config.iceCandidatePoolSize = 1
        config.iceServers = iceServers.map {
            RTCIceServer(urlStrings: $0.urls, username: $0.username, credential: $0.credential)
        }
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let peer = Self.factory.peerConnection(with: config, constraints: constraints, delegate: self) else { return }
        self.peer = peer
        iceChannel = channel("iceTrickling", id: 1)
        mutedChannel = channel("mutedState", id: 3)

        let audio = Self.factory.audioTrack(with: Self.factory.audioSource(with: constraints), trackId: "localAudioTrack")
        peer.add(audio, streamIds: ["localStream"])
        audioTrack = audio
        let source = Self.factory.videoSource()
        capturer = RTCCameraVideoCapturer(delegate: source)
        let video = Self.factory.videoTrack(with: source, trackId: "localVideoTrack")
        // A video transceiver even for voice calls, so either side can turn its camera on later.
        peer.add(video, streamIds: ["localStream"])
        video.isEnabled = isCameraOn
        localVideo = video
        if isCameraOn { startCapture() }
    }

    private func channel(_ label: String, id: Int32) -> RTCDataChannel? {
        let config = RTCDataChannelConfiguration()
        config.isNegotiated = true
        config.channelId = id
        let channel = peer?.dataChannel(forLabel: label, configuration: config)
        channel?.delegate = self
        return channel
    }

    /// The caller's SDP for `place_outgoing_call`, sent once enough ICE candidates are in it.
    func makeOffer() async throws -> String {
        guard let peer else { throw CallError.noConnection }
        let offer = try await peer.offer(for: Self.noConstraints)
        try await peer.setLocalDescription(offer)
        await enoughCandidates()
        return peer.localDescription?.sdp ?? offer.sdp
    }

    /// The callee's SDP for `accept_incoming_call`.
    func makeAnswer(to offer: String) async throws -> String {
        guard let peer else { throw CallError.noConnection }
        try await peer.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: offer))
        let answer = try await peer.answer(for: Self.noConstraints)
        try await peer.setLocalDescription(answer)
        await enoughCandidates()
        return peer.localDescription?.sdp ?? answer.sdp
    }

    func accept(answer: String) async throws {
        try await peer?.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: answer))
    }

    func setMicrophone(_ on: Bool) {
        isMicrophoneOn = on
        audioTrack?.isEnabled = on
        shareMutedState()
    }

    func setCamera(_ on: Bool) {
        isCameraOn = on
        localVideo?.isEnabled = on
        peer?.transceivers.first { $0.mediaType == .video }?.sender.track = on ? localVideo : nil
        if on { startCapture() } else { capturer?.stopCapture() }
        shareMutedState()
    }

    func flipCamera() {
        facing = facing == .front ? .back : .front
        if isCameraOn { startCapture() }
    }

    func close() {
        capturer?.stopCapture()
        peer?.close()
        peer = nil
        onFailure = nil
        releaseWaiters()
    }

    private static let noConstraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)

    #if os(macOS)
        static var macCamera: AVCaptureDevice? {
            AVCaptureDevice.systemPreferredCamera ?? RTCCameraVideoCapturer.captureDevices().first
        }
    #endif

    private func startCapture() {
        #if os(macOS)
            let camera = Self.macCamera
        #else
            let camera = RTCCameraVideoCapturer.captureDevices().first { $0.position == facing }
        #endif
        guard let capturer, let device = camera,
            let format = Self.format(for: device)
        else { return }
        let fps = Int(format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 30)
        // Older devices' encoders complain above 40 fps.
        capturer.startCapture(with: device, format: format, fps: min(fps, 40))
    }

    /// The largest format up to 720p, at more than 30 fps when the camera has one.
    private static func format(for device: AVCaptureDevice) -> AVCaptureDevice.Format? {
        let formats = RTCCameraVideoCapturer.supportedFormats(for: device)
        let fast = formats.filter { $0.videoSupportedFrameRateRanges.contains { $0.maxFrameRate > 30 } }
        guard !fast.isEmpty else { return formats.last }
        let dimensions = { (format: AVCaptureDevice.Format) in format.formatDescription.dimensions }
        return fast.last { dimensions($0).width * dimensions($0).height <= 1280 * 720 } ?? fast.last
    }

    private func shareMutedState() {
        guard mutedChannel?.readyState == .open,
            let data = try? JSONEncoder().encode(MutedState(audioEnabled: isMicrophoneOn, videoEnabled: isCameraOn))
        else { return }
        mutedChannel?.sendData(RTCDataBuffer(data: data, isBinary: false))
    }

    /// Like calls-webapp: a relay candidate is enough, a server-reflexive one after 150 ms, or the end of gathering.
    private func enoughCandidates() async {
        guard !hasEnoughCandidates else { return }
        await withCheckedContinuation { candidateWaiters.append($0) }
    }

    private func releaseWaiters() {
        hasEnoughCandidates = true
        let waiters = candidateWaiters
        candidateWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    private func found(_ candidate: IceCandidate) {
        if !hasEnoughCandidates {
            if candidate.candidate.contains("typ relay") {
                releaseWaiters()
            } else if candidate.candidate.contains("typ srflx") {
                Task {
                    try? await Task.sleep(for: .milliseconds(150))
                    releaseWaiters()
                }
            }
        }
        guard let data = try? JSONEncoder().encode(candidate) else { return }
        if iceChannel?.readyState == .open {
            iceChannel?.sendData(RTCDataBuffer(data: data, isBinary: false))
        } else {
            pendingCandidates.append(data)
        }
    }

    private func channelOpened(_ label: String) {
        switch label {
        case iceChannel?.label:
            for data in pendingCandidates { iceChannel?.sendData(RTCDataBuffer(data: data, isBinary: false)) }
            pendingCandidates = []
        case mutedChannel?.label:
            shareMutedState()
        default: break
        }
    }

    private func received(_ data: Data, on label: String) {
        switch label {
        case iceChannel?.label:
            guard let candidate = try? JSONDecoder().decode(IceCandidate.self, from: data) else { return }
            peer?.add(
                RTCIceCandidate(sdp: candidate.candidate, sdpMLineIndex: candidate.sdpMLineIndex, sdpMid: candidate.sdpMid)
            ) { _ in }
        case mutedChannel?.label:
            if let state = try? JSONDecoder().decode(MutedState.self, from: data) { remoteVideoEnabled = state.videoEnabled }
        default: break
        }
    }
}

extension CallConnection: RTCPeerConnectionDelegate {
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    nonisolated func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}

    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        guard newState == .failed else { return }
        Task { @MainActor in self.onFailure?() }
    }

    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {
        guard newState == .complete else { return }
        Task { @MainActor in self.releaseWaiters() }
    }

    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let found = IceCandidate(candidate: candidate.sdp, sdpMLineIndex: candidate.sdpMLineIndex, sdpMid: candidate.sdpMid)
        Task { @MainActor in self.found(found) }
    }

    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didStartReceivingOn transceiver: RTCRtpTransceiver) {
        guard transceiver.mediaType == .video else { return }
        nonisolated(unsafe) let track = transceiver.receiver.track as? RTCVideoTrack
        Task { @MainActor in self.remoteVideo = track }
    }
}

extension CallConnection: RTCDataChannelDelegate {
    nonisolated func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        guard dataChannel.readyState == .open else { return }
        let label = dataChannel.label
        Task { @MainActor in self.channelOpened(label) }
    }

    nonisolated func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        let label = dataChannel.label
        let data = buffer.data
        Task { @MainActor in self.received(data, on: label) }
    }
}

/// An entry of core's `ice_servers` JSON.
struct IceServer: Decodable, Sendable {
    let urls: [String]
    let username: String?
    let credential: String?
}

/// `RTCIceCandidate` as calls-webapp writes it on `iceTrickling`.
private struct IceCandidate: Codable, Sendable {
    let candidate: String
    let sdpMLineIndex: Int32
    let sdpMid: String?
}

private struct MutedState: Codable {
    let audioEnabled: Bool
    let videoEnabled: Bool
}

enum CallError: LocalizedError {
    case noConnection, microphoneDenied

    var errorDescription: String? {
        switch self {
        case .noConnection: String(localized: "The call couldn’t start.")
        case .microphoneDenied: String(localized: "Calls need access to the microphone. You can allow it in Settings.")
        }
    }
}
