import AVFoundation
import CallKit
import Chatmail
import SwiftUI
@preconcurrency import WebRTC

/// The call on screen: who, where it is, and its WebRTC connection once there is one.
@MainActor @Observable
final class Call: Identifiable {
    enum Direction { case incoming, outgoing }
    enum Phase: Equatable { case ringing, connecting, active }

    let id = UUID()
    let accountId: Int
    let chatId: Int
    let name: String
    /// The profile an incoming call reached, when there are several to tell apart.
    let profile: String?
    let avatarPath: String?
    let direction: Direction
    let hasVideo: Bool
    /// The call's info message; an outgoing call has one once core placed it.
    fileprivate(set) var messageId: Int?
    /// The caller's SDP, for an incoming call.
    fileprivate let offer: String?
    fileprivate(set) var phase: Phase
    fileprivate(set) var connectedAt: Date?
    fileprivate(set) var connection: CallConnection?
    fileprivate(set) var isSpeakerOn: Bool

    fileprivate init(
        accountId: Int, chat: ChatInfo, direction: Direction, hasVideo: Bool, messageId: Int?, offer: String?,
        profile: String? = nil
    ) {
        self.accountId = accountId
        chatId = chat.id
        name = chat.name
        self.profile = profile
        avatarPath = chat.profileImage
        self.direction = direction
        self.hasVideo = hasVideo
        self.messageId = messageId
        self.offer = offer
        phase = direction == .incoming ? .ringing : .connecting
        isSpeakerOn = hasVideo
    }
}

/// One call at a time, signalled through core (`place_outgoing_call`, `accept_incoming_call`, `end_call`) and carried
/// by WebRTC like Delta Chat's other clients. CallKit rings and owns the audio session; the simulator has no CallKit, so
/// there Digues rings in its own screen.
@MainActor @Observable
final class CallManager: NSObject {
    private(set) var call: Call?
    /// A call that couldn't start, for an alert.
    var failure: String?
    /// The call started or ended; core's network must keep running during a call, even in the background.
    @ObservationIgnored var onCallChanged: (() -> Void)?
    /// The name of a profile, or nil when there is only one and nothing to tell apart.
    @ObservationIgnored var profileName: ((Int) -> String?)?

    @ObservationIgnored private var client: RPCClient?
    @ObservationIgnored private var setupTask: Task<Void, Never>?
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private let provider: CXProvider?
    @ObservationIgnored private let controller = CXCallController()
    private let audio = RTCAudioSession.sharedInstance()
    /// What the caller hears while the other side rings.
    @ObservationIgnored private var ringback: AVAudioPlayer?
    /// Incoming calls whose chat is still being read, as "account-message"; one that ends meanwhile never rings.
    @ObservationIgnored private var pendingRings: Set<String> = []

    override init() {
        #if targetEnvironment(simulator)
            provider = nil
        #else
            let configuration = CXProviderConfiguration()
            configuration.supportsVideo = true
            configuration.maximumCallsPerCallGroup = 1
            configuration.maximumCallGroups = 1
            configuration.supportedHandleTypes = [.generic]
            configuration.includesCallsInRecents = false
            provider = CXProvider(configuration: configuration)
        #endif
        super.init()
        provider?.setDelegate(self, queue: nil)
        // CallKit activates the audio session; WebRTC waits for it.
        audio.useManualAudio = true
        audio.isAudioEnabled = false
    }

    func attach(_ session: CoreSession) {
        client = session.client
        session.events.register { [weak self] in self?.handle($0) }
    }

    // MARK: - Starting and answering

    /// Calls the peer of a one-to-one chat.
    func start(accountId: Int, chat: ChatInfo, video: Bool) {
        guard call == nil else { return }
        let call = Call(accountId: accountId, chat: chat, direction: .outgoing, hasVideo: video, messageId: nil, offer: nil)
        begin(call)
        if provider != nil {
            let start = CXStartCallAction(call: call.id, handle: CXHandle(type: .generic, value: call.name))
            start.isVideo = video
            controller.request(CXTransaction(action: start)) { error in
                guard let error else { return }
                Task { @MainActor in self.fail(call, error) }
            }
        } else {
            activateAudioWithoutCallKit(video: video)
        }
        setupTask = Task { await self.connectOutgoing(call) }
    }

    /// Answers the ringing call. With CallKit this goes through the system, which answers back in `CXAnswerCallAction`.
    func answer() {
        guard let call, call.direction == .incoming, call.phase == .ringing else { return }
        if provider != nil {
            controller.request(CXTransaction(action: CXAnswerCallAction(call: call.id))) { _ in }
        } else {
            activateAudioWithoutCallKit(video: call.hasVideo)
            accept(call)
        }
    }

    /// Hangs up, declines or cancels.
    func end() {
        guard let call else { return }
        if provider != nil {
            controller.request(CXTransaction(action: CXEndCallAction(call: call.id))) { error in
                guard error != nil else { return }
                Task { @MainActor in self.finish(call, tellCore: true) }
            }
        } else {
            finish(call, tellCore: true)
        }
    }

    func setMicrophone(_ on: Bool) {
        guard let call else { return }
        if provider != nil {
            controller.request(CXTransaction(action: CXSetMutedCallAction(call: call.id, muted: !on))) { _ in }
        } else {
            call.connection?.setMicrophone(on)
        }
    }

    func setSpeaker(_ on: Bool) {
        guard let call else { return }
        call.isSpeakerOn = on
        audio.lockForConfiguration()
        defer { audio.unlockForConfiguration() }
        try? audio.overrideOutputAudioPort(on ? .speaker : .none)
    }

    private func begin(_ call: Call) {
        self.call = call
        showWindow()
        onCallChanged?()
    }

    private func connectOutgoing(_ call: Call) async {
        do {
            let connection = try await connection(for: call)
            let offer = try await connection.makeOffer()
            guard self.call === call, !Task.isCancelled, let client else { return }
            let messageId = try await client.request(
                "place_outgoing_call", [call.accountId, call.chatId, offer, call.hasVideo], as: Int.self)
            guard self.call === call else {
                // Hung up while core was placing it.
                _ = try? await client.request("end_call", [call.accountId, messageId], as: CoreNull.self)
                return
            }
            call.messageId = messageId
            call.phase = .ringing
            startRingback()
        } catch {
            fail(call, error)
        }
    }

    private func accept(_ call: Call) {
        call.phase = .connecting
        setupTask = Task {
            do {
                guard let offer = call.offer else { throw CallError.noConnection }
                let connection = try await connection(for: call)
                let answer = try await connection.makeAnswer(to: offer)
                guard self.call === call, !Task.isCancelled, let client, let messageId = call.messageId else { return }
                _ = try await client.request("accept_incoming_call", [call.accountId, messageId, answer], as: CoreNull.self)
                guard self.call === call else { return }
                connected(call)
            } catch {
                fail(call, error)
            }
        }
    }

    private func connection(for call: Call) async throws -> CallConnection {
        guard await AVAudioApplication.requestRecordPermission() else { throw CallError.microphoneDenied }
        // Without the camera the call goes on with video off.
        if call.hasVideo { _ = await AVCaptureDevice.requestAccess(for: .video) }
        guard let client else { throw CallError.noConnection }
        var servers: [IceServer] = []
        do {
            let json = try await client.request("ice_servers", [call.accountId], as: String.self)
            servers = try JSONDecoder().decode([IceServer].self, from: Data(json.utf8))
        } catch {
            // No ICE servers: the call tries direct candidates only.
        }
        try Task.checkCancellation()
        guard self.call === call else { throw CancellationError() }
        let connection = CallConnection(
            iceServers: servers, video: call.hasVideo && AVCaptureDevice.authorizationStatus(for: .video) == .authorized)
        connection.onFailure = { [weak self, weak call] in
            guard let self, let call else { return }
            self.end(call)
        }
        call.connection = connection
        return connection
    }

    private func connected(_ call: Call) {
        ringback?.stop()
        ringback = nil
        call.phase = .active
        call.connectedAt = .now
        if call.direction == .outgoing { provider?.reportOutgoingCall(with: call.id, connectedAt: nil) }
    }

    private func fail(_ call: Call, _ error: any Error) {
        guard self.call === call, !(error is CancellationError) else { return }
        failure = error.localizedDescription
        end(call)
    }

    private func end(_ call: Call) {
        guard self.call === call else { return }
        end()
    }

    /// Tears down the call. `tellCore` is false when core reported the end.
    private func finish(_ call: Call, tellCore: Bool) {
        guard self.call === call else { return }
        setupTask?.cancel()
        setupTask = nil
        ringback?.stop()
        ringback = nil
        call.connection?.close()
        self.call = nil
        hideWindow()
        if provider == nil { deactivateAudioWithoutCallKit() }
        if tellCore, let client, let messageId = call.messageId {
            Task {
                _ = try? await client.request("end_call", [call.accountId, messageId], as: CoreNull.self)
            }
        }
        onCallChanged?()
    }

    // MARK: - Core events

    private func handle(_ event: CoreEvent) {
        switch event.kind {
        case .incomingCall:
            guard let messageId = event.msgId, let chatId = event.chatId, let offer = event.callInfo else { return }
            ring(accountId: event.contextId, chatId: chatId, messageId: messageId, offer: offer, video: event.hasVideo ?? false)
        case .outgoingCallAccepted:
            guard let call, call.accountId == event.contextId, call.messageId == event.msgId, let answer = event.callInfo,
                let connection = call.connection
            else { return }
            Task {
                do {
                    try await connection.accept(answer: answer)
                    guard self.call === call else { return }
                    connected(call)
                } catch {
                    fail(call, error)
                }
            }
        case .incomingCallAccepted:
            if event.fromThisDevice == false, let messageId = event.msgId {
                pendingRings.remove("\(event.contextId)-\(messageId)")
            }
            // Answered on another device of this profile.
            guard let call, call.accountId == event.contextId, call.messageId == event.msgId, event.fromThisDevice == false
            else { return }
            provider?.reportCall(with: call.id, endedAt: nil, reason: .answeredElsewhere)
            finish(call, tellCore: false)
        case .callEnded:
            if let messageId = event.msgId { pendingRings.remove("\(event.contextId)-\(messageId)") }
            guard let call, call.accountId == event.contextId, call.messageId == event.msgId else { return }
            provider?.reportCall(with: call.id, endedAt: nil, reason: .remoteEnded)
            finish(call, tellCore: false)
        default:
            break
        }
    }

    /// A second call while one is going on keeps ringing elsewhere until core ends it as missed.
    private func ring(accountId: Int, chatId: Int, messageId: Int, offer: String, video: Bool) {
        guard call == nil, let client else { return }
        let ring = "\(accountId)-\(messageId)"
        pendingRings.insert(ring)
        Task {
            let chat = try? await client.getBasicChatInfo(accountId: accountId, chatId: chatId)
            // A muted chat doesn't ring; core ends the call as missed.
            guard pendingRings.remove(ring) != nil, let chat, !chat.isMuted, self.call == nil else { return }
            let profile = profileName?(accountId)
            let call = Call(
                accountId: accountId, chat: chat, direction: .incoming, hasVideo: video, messageId: messageId, offer: offer,
                profile: profile)
            self.call = call
            onCallChanged?()
            guard let provider else {
                showWindow()
                return
            }
            let update = CXCallUpdate()
            // Without notification previews the lock screen names no one, like a message banner.
            let caller =
                NotificationPreferences.showsPreview()
                ? profile.map { "\(chat.name) (\($0))" } ?? chat.name : String(localized: "Incoming Call")
            update.remoteHandle = CXHandle(type: .generic, value: caller)
            update.localizedCallerName = caller
            update.hasVideo = video
            update.supportsHolding = false
            update.supportsGrouping = false
            update.supportsUngrouping = false
            update.supportsDTMF = false
            do { try await provider.reportNewIncomingCall(with: call.id, update: update) } catch {
                // Do Not Disturb or a blocked caller: core ends it as missed.
                if self.call === call {
                    self.call = nil
                    onCallChanged?()
                }
            }
        }
    }

    private func startRingback() {
        do {
            let player = try AVAudioPlayer(data: Self.ringbackTone)
            player.numberOfLoops = -1
            player.play()
            ringback = player
        } catch {
            // No ringback tone; the call goes on silently.
        }
    }

    /// One 6 s loop of the usual ringback: 440 + 480 Hz for 2 s, then 4 s of silence, as a 16-bit mono WAV.
    nonisolated static let ringbackTone: Data = {
        let rate = 16000
        let samples = (0..<rate * 6).map { index -> Int16 in
            guard index < rate * 2 else { return 0 }
            let t = Double(index) / Double(rate)
            return Int16(0.125 * (sin(2 * .pi * 440 * t) + sin(2 * .pi * 480 * t)) * Double(Int16.max))
        }
        var wav = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) } }
        let bytes = samples.count * 2
        wav.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + bytes))
        wav.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))  // PCM
        append(UInt16(1))  // mono
        append(UInt32(rate))
        append(UInt32(rate * 2))
        append(UInt16(2))
        append(UInt16(16))
        wav.append(contentsOf: Array("data".utf8))
        append(UInt32(bytes))
        for sample in samples { append(sample) }
        return wav
    }()

    // MARK: - Window

    /// The call screen stays above every sheet and pushed screen, in a window of its own.
    private func showWindow() {
        guard window == nil, let call, let scene = UIApplication.shared.activeWindow?.windowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert - 1
        let host = UIHostingController(rootView: CallScreen(manager: self, call: call))
        host.view.backgroundColor = .black
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
    }

    private func hideWindow() {
        window?.isHidden = true
        window = nil
        UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first?.windows.first?.makeKey()
    }

    // MARK: - Audio without CallKit

    private func activateAudioWithoutCallKit(video: Bool) {
        configureAudio(video: video)
        audio.lockForConfiguration()
        defer { audio.unlockForConfiguration() }
        try? audio.setActive(true)
        audio.isAudioEnabled = true
    }

    private func deactivateAudioWithoutCallKit() {
        audio.isAudioEnabled = false
        audio.lockForConfiguration()
        defer { audio.unlockForConfiguration() }
        try? audio.setActive(false)
    }

    private func configureAudio(video: Bool) {
        MessageSpeech.shared.stop()
        let configuration = RTCAudioSessionConfiguration.webRTC()
        configuration.category = AVAudioSession.Category.playAndRecord.rawValue
        configuration.mode = (video ? AVAudioSession.Mode.videoChat : .voiceChat).rawValue
        audio.lockForConfiguration()
        defer { audio.unlockForConfiguration() }
        try? audio.setConfiguration(configuration)
    }
}

// The provider's queue is nil, so CallKit calls these on the main queue.
extension CallManager: @preconcurrency CXProviderDelegate {
    func providerDidReset(_ provider: CXProvider) {
        if let call { finish(call, tellCore: true) }
    }

    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        configureAudio(video: action.isVideo)
        action.fulfill()
        provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: nil)
    }

    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        guard let call, call.id == action.callUUID, call.phase == .ringing else { return action.fail() }
        configureAudio(video: call.hasVideo)
        showWindow()
        accept(call)
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        if let call, call.id == action.callUUID { finish(call, tellCore: true) }
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        call?.connection?.setMicrophone(!action.isMuted)
        action.fulfill()
    }

    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        audio.audioSessionDidActivate(audioSession)
        audio.isAudioEnabled = true
        if let call, call.isSpeakerOn { setSpeaker(true) }
    }

    func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        audio.audioSessionDidDeactivate(audioSession)
        audio.isAudioEnabled = false
    }
}
