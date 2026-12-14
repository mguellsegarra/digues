import AVFoundation
import Chatmail
import Foundation
import Observation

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
    /// The chat's core colour, so the call shows the same avatar as the chat.
    let color: String?
    let direction: Direction
    let hasVideo: Bool
    /// The call's info message; an outgoing call has one once core placed it.
    fileprivate(set) var messageId: Int?
    @ObservationIgnored fileprivate var applyingAnswer = false
    /// An acceptance or end can arrive before the placement RPC returns its message ID.
    @ObservationIgnored fileprivate var eventsDuringPlacement: [CoreEvent]?
    /// The caller's SDP, for an incoming call.
    fileprivate let offer: String?
    fileprivate(set) var phase: Phase
    fileprivate(set) var connectedAt: Date?
    fileprivate(set) var connection: CallConnection?
    var isSpeakerOn: Bool

    init(
        accountId: Int, chat: ChatInfo, direction: Direction, hasVideo: Bool, messageId: Int?, offer: String?,
        profile: String? = nil
    ) {
        self.accountId = accountId
        chatId = chat.id
        name = chat.name
        self.profile = profile
        avatarPath = chat.profileImage
        color = chat.color
        self.direction = direction
        self.hasVideo = hasVideo
        self.messageId = messageId
        self.offer = offer
        phase = direction == .incoming ? .ringing : .connecting
        isSpeakerOn = hasVideo
    }
}

/// Signaling state shared by the two platform call managers.
@MainActor @Observable
class CallCoordinator: NSObject {
    private(set) var call: Call?
    var onCallChanged: (() -> Void)?
    var profileName: ((Int) -> String?)?
    @ObservationIgnored private var client: (any CoreClient)?
    @ObservationIgnored private var setupTask: Task<Void, Never>?
    @ObservationIgnored private var pendingHangups: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var ringback: AVAudioPlayer?
    @ObservationIgnored private var pendingRings: Set<String> = []

    // The system-specific manager presents calls and owns audio routing.
    func beginOutgoing(_ call: Call) {}
    func presentIncoming(_ call: Call) async -> Bool { true }
    func didConnect(_ call: Call) {}
    func didFinish(_ call: Call) {}
    func remoteEnded(_ call: Call, answeredElsewhere: Bool) {}
    func reportFailure(_ description: String) {}

    func end() {
        if let call { finish(call, tellCore: true) }
    }

    func loadMessageKeyComparison(for call: Call) async -> MessageKeyComparison.Result? {
        guard let client else { return nil }
        return await MessageKeyComparison.load(client: client, accountId: call.accountId, chatId: call.chatId)
    }

    func attach(_ client: any CoreClient, events: EventDispatcher) {
        self.client = client
        events.register { [weak self] in self?.handle($0) }
    }

    func start(accountId: Int, chat: ChatInfo, video: Bool) {
        guard call == nil, client != nil else { return }
        let call = Call(accountId: accountId, chat: chat, direction: .outgoing, hasVideo: video, messageId: nil, offer: nil)
        self.call = call
        beginOutgoing(call)
        onCallChanged?()
        setupTask = Task { await self.connectOutgoing(call) }
    }

    func makeOffer(for call: Call) async throws -> String {
        let connection = try await connection(for: call)
        return try await connection.makeOffer()
    }

    private func connectOutgoing(_ call: Call) async {
        do {
            let offer = try await makeOffer(for: call)
            guard self.call === call, !Task.isCancelled, let client else { return }
            call.eventsDuringPlacement = []
            let messageId = try await client.request(
                "place_outgoing_call", [call.accountId, call.chatId, offer, call.hasVideo], as: Int.self)
            guard self.call === call else {
                // Hung up while core was placing it.
                _ = try? await client.request("end_call", [call.accountId, messageId], as: CoreNull.self)
                return
            }
            call.messageId = messageId
            call.phase = .ringing
            let early = call.eventsDuringPlacement ?? []
            call.eventsDuringPlacement = nil
            for event in early where event.msgId == messageId { handle(event) }
            if self.call === call, call.phase == .ringing, !call.applyingAnswer { startRingback() }
        } catch {
            fail(call, error)
        }
    }

    func accept(_ call: Call) {
        guard self.call === call, call.direction == .incoming, call.phase == .ringing else { return }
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
        try Task.checkCancellation()
        #if os(iOS)
            guard await AVAudioApplication.requestRecordPermission() else { throw CallError.microphoneDenied }
        #else
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw CallError.microphoneDenied }
        #endif
        try Task.checkCancellation()
        // Without the camera the call goes on with video off.
        if call.hasVideo { _ = await AVCaptureDevice.requestAccess(for: .video) }
        try Task.checkCancellation()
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
        var video = call.hasVideo && AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        #if os(macOS)
            video = video && CallConnection.macCamera != nil
        #endif
        let connection = CallConnection(iceServers: servers, video: video)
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
        didConnect(call)
    }

    func fail(_ call: Call, _ error: any Error) {
        guard self.call === call, !(error is CancellationError) else { return }
        reportFailure(error.localizedDescription)
        end(call)
    }

    private func end(_ call: Call) {
        guard self.call === call else { return }
        end()
    }

    /// Tears down the call. `tellCore` is false when core reported the end.
    func finish(_ call: Call, tellCore: Bool) {
        guard self.call === call else { return }
        // Cancelling a placement RPC drops its reply, but core may already have created a call.
        let placement = call.eventsDuringPlacement == nil ? nil : setupTask
        if placement == nil { setupTask?.cancel() }
        setupTask = nil
        ringback?.stop()
        ringback = nil
        call.connection?.close()
        self.call = nil
        didFinish(call)
        onCallChanged?()
        guard placement != nil || (tellCore && call.messageId != nil) else { return }
        pendingHangups[call.id] = Task { [client] in
            if let placement {
                // connectOutgoing ends the call when it receives the message ID.
                await placement.value
            } else if let client, let messageId = call.messageId {
                _ = try? await client.request("end_call", [call.accountId, messageId], as: CoreNull.self)
            }
            pendingHangups.removeValue(forKey: call.id)
        }
    }

    /// Keep the core alive until it has acknowledged every outstanding hangup.
    func endBeforeQuitting() async {
        if let call { finish(call, tellCore: true) }
        for task in pendingHangups.values { await task.value }
    }

    // MARK: - Core events

    func handle(_ event: CoreEvent) {
        if let call, call.eventsDuringPlacement != nil, call.accountId == event.contextId, call.chatId == event.chatId,
            event.kind == .outgoingCallAccepted || event.kind == .callEnded
        {
            call.eventsDuringPlacement?.append(event)
            return
        }
        switch event.kind {
        case .incomingCall:
            guard let messageId = event.msgId, let chatId = event.chatId, let offer = event.callInfo else { return }
            ring(accountId: event.contextId, chatId: chatId, messageId: messageId, offer: offer, video: event.hasVideo ?? false)
        case .outgoingCallAccepted:
            guard let call, call.phase == .ringing, !call.applyingAnswer, call.direction == .outgoing,
                call.accountId == event.contextId,
                call.messageId == event.msgId, let answer = event.callInfo,
                let connection = call.connection
            else { return }
            call.applyingAnswer = true
            setupTask = Task {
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
            remoteEnded(call, answeredElsewhere: true)
            finish(call, tellCore: false)
        case .callEnded:
            if let messageId = event.msgId { pendingRings.remove("\(event.contextId)-\(messageId)") }
            guard let call, call.accountId == event.contextId, call.messageId == event.msgId else { return }
            remoteEnded(call, answeredElsewhere: false)
            finish(call, tellCore: false)
        default:
            break
        }
    }

    /// Calls only happen in an accepted one-to-one chat with a contact who isn't blocked.
    static func canCall(_ chat: ChatInfo?, peer: PeerContact?) -> Bool {
        guard let chat else { return false }
        return chat.chatType == "Single" && !chat.isSelfTalk && !chat.isDeviceChat && !chat.isContactRequest
            && chat.canSend != false && peer?.isBlocked != true
    }

    /// A second call while one is going on keeps ringing elsewhere until core ends it as missed.
    private func ring(accountId: Int, chatId: Int, messageId: Int, offer: String, video: Bool) {
        guard call == nil, let client else { return }
        let ring = "\(accountId)-\(messageId)"
        guard pendingRings.insert(ring).inserted else { return }
        Task {
            let chat = try? await client.getBasicChatInfo(accountId: accountId, chatId: chatId)
            // A muted chat, a contact request or a chat we couldn't call from doesn't ring; core ends it as missed.
            guard pendingRings.remove(ring) != nil, let chat, !chat.isMuted, Self.canCall(chat, peer: nil), self.call == nil
            else { return }
            let profile = profileName?(accountId)
            let call = Call(
                accountId: accountId, chat: chat, direction: .incoming, hasVideo: video, messageId: messageId, offer: offer,
                profile: profile)
            self.call = call
            onCallChanged?()
            if !(await presentIncoming(call)), self.call === call {
                finish(call, tellCore: false)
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

}
