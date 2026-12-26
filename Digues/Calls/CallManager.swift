import AVFoundation
import CallKit
import Chatmail
import SwiftUI
@preconcurrency import WebRTC

/// Thin seam over CallKit so tests can simulate system rejections on the simulator.
@MainActor
protocol CallKitBackend: AnyObject {
    func setDelegate(_ delegate: (any CXProviderDelegate)?)
    func request(_ action: CXAction, completion: @escaping @Sendable ((any Error)?) -> Void)
    func reportNewIncomingCall(with uuid: UUID, update: CXCallUpdate) async throws
    func reportOutgoingCall(with uuid: UUID, connectedAt: Date?)
    func reportCall(with uuid: UUID, endedAt: Date?, reason: CXCallEndedReason)
    func invalidate()
}

@MainActor
private final class LiveCallKitBackend: CallKitBackend {
    private let provider: CXProvider
    private let controller = CXCallController()

    init() {
        let configuration = CXProviderConfiguration()
        configuration.supportsVideo = true
        configuration.maximumCallsPerCallGroup = 1
        configuration.maximumCallGroups = 1
        configuration.supportedHandleTypes = [.generic]
        configuration.includesCallsInRecents = false
        provider = CXProvider(configuration: configuration)
    }

    func setDelegate(_ delegate: (any CXProviderDelegate)?) {
        provider.setDelegate(delegate, queue: nil)
    }

    func request(_ action: CXAction, completion: @escaping @Sendable ((any Error)?) -> Void) {
        controller.request(CXTransaction(action: action), completion: completion)
    }

    func reportNewIncomingCall(with uuid: UUID, update: CXCallUpdate) async throws {
        try await provider.reportNewIncomingCall(with: uuid, update: update)
    }

    func reportOutgoingCall(with uuid: UUID, connectedAt: Date?) {
        provider.reportOutgoingCall(with: uuid, connectedAt: connectedAt)
    }

    func reportCall(with uuid: UUID, endedAt: Date?, reason: CXCallEndedReason) {
        provider.reportCall(with: uuid, endedAt: endedAt, reason: reason)
    }

    func invalidate() {
        provider.invalidate()
    }
}

/// CallKit owns the iPhone audio session and reports calls to the system.
@MainActor @Observable
class CallManager: CallCoordinator {
    var failure: String?
    @ObservationIgnored private(set) var manualAudioActive = false
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private var callKit: (any CallKitBackend)?
    private let audio = RTCAudioSession.sharedInstance()

    init(callKit: (any CallKitBackend)? = nil) {
        if let callKit {
            self.callKit = callKit
        } else {
            #if targetEnvironment(simulator)
                self.callKit = nil
            #else
                self.callKit = LiveCallKitBackend()
            #endif
        }
        super.init()
        self.callKit?.setDelegate(self)
        // CallKit activates the audio session; WebRTC waits for it.
        audio.useManualAudio = true
        audio.isAudioEnabled = false
    }

    nonisolated static func isCallKitUnentitled(_ error: any Error) -> Bool {
        switch error {
        case let error as CXErrorCodeRequestTransactionError:
            error.code == .unentitled
        case let error as CXErrorCodeIncomingCallError:
            error.code == .unentitled
        case let error as CXError:
            error.code == .unentitled || error.code == .missingVoIPBackgroundMode
        default:
            false
        }
    }

    /// The system refuses CallKit (missing entitlement or restricted region): continue in-app for this session.
    private func disableCallKit() {
        guard let backend = callKit else { return }
        callKit = nil
        backend.setDelegate(nil)
        backend.invalidate()
    }

    override func beginOutgoing(_ call: Call) {
        showWindow()
        if let callKit {
            let start = CXStartCallAction(call: call.id, handle: CXHandle(type: .generic, value: call.name))
            start.isVideo = call.hasVideo
            callKit.request(start) { [weak self] error in
                guard let error else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if Self.isCallKitUnentitled(error) {
                        self.disableCallKit()
                        guard self.call === call else { return }
                        self.activateAudioWithoutCallKit(video: call.hasVideo)
                    } else {
                        self.fail(call, error)
                    }
                }
            }
        } else {
            activateAudioWithoutCallKit(video: call.hasVideo)
        }
    }

    override func didConnect(_ call: Call) {
        if call.direction == .outgoing { callKit?.reportOutgoingCall(with: call.id, connectedAt: nil) }
    }

    override func didFinish(_ call: Call) {
        hideWindow()
        if manualAudioActive { deactivateAudioWithoutCallKit() }
    }

    override func remoteEnded(_ call: Call, answeredElsewhere: Bool) {
        callKit?.reportCall(with: call.id, endedAt: nil, reason: answeredElsewhere ? .answeredElsewhere : .remoteEnded)
    }

    override func reportFailure(_ description: String) { failure = description }

    /// Caller label shown by CallKit: hides the name when previews are off or the locked chat is set to No Details.
    nonisolated static func callerLabel(
        name: String, profile: String?, accountId: Int, chatId: Int, in defaults: UserDefaults = NotificationPreferences.store
    ) -> String {
        let showsCaller =
            ChatLockPreferences.effectiveNotificationLevel(accountId: accountId, chatId: chatId, in: defaults) != .hidden
        return showsCaller ? profile.map { "\(name) (\($0))" } ?? name : String(localized: "Incoming Call")
    }

    override func presentIncoming(_ call: Call) async -> Bool {
        guard let callKit else {
            return showWindow()
        }
        let update = CXCallUpdate()
        let caller = Self.callerLabel(
            name: call.name, profile: call.profile, accountId: call.accountId, chatId: call.chatId)
        update.remoteHandle = CXHandle(type: .generic, value: caller)
        update.localizedCallerName = caller
        update.hasVideo = call.hasVideo
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false
        do {
            try await callKit.reportNewIncomingCall(with: call.id, update: update)
            if self.call !== call {
                callKit.reportCall(with: call.id, endedAt: nil, reason: .remoteEnded)
                return false
            }
            return true
        } catch {
            guard Self.isCallKitUnentitled(error) else {
                // CallKit suppresses calls during Do Not Disturb, block lists, or restricted modes.
                return false
            }
            disableCallKit()
            guard self.call === call else { return false }
            // shortcut: foreground CallScreen only, no ringing; add a local notification for background calls.
            return showWindow()
        }
    }

    /// Answers the ringing call. With CallKit this goes through the system, which answers back in `CXAnswerCallAction`.
    func answer() {
        guard let call, call.direction == .incoming, call.phase == .ringing else { return }
        if let callKit {
            callKit.request(CXAnswerCallAction(call: call.id)) { [weak self] error in
                guard let error else { return }
                Task { @MainActor [weak self] in
                    guard let self, Self.isCallKitUnentitled(error) else { return }
                    self.disableCallKit()
                    guard self.call === call, call.phase == .ringing else { return }
                    self.activateAudioWithoutCallKit(video: call.hasVideo)
                    self.accept(call)
                }
            }
        } else {
            activateAudioWithoutCallKit(video: call.hasVideo)
            accept(call)
        }
    }

    /// Hangs up, declines or cancels.
    override func end() {
        guard let call else { return }
        if let callKit {
            callKit.request(CXEndCallAction(call: call.id)) { [weak self] error in
                guard let error else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if Self.isCallKitUnentitled(error) { self.disableCallKit() }
                    self.finish(call, tellCore: true)
                }
            }
        } else {
            finish(call, tellCore: true)
        }
    }

    func setMicrophone(_ on: Bool) {
        guard let call else { return }
        if let callKit {
            callKit.request(CXSetMutedCallAction(call: call.id, muted: !on)) { [weak self] error in
                guard let error else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if Self.isCallKitUnentitled(error) { self.disableCallKit() }
                    guard self.call === call else { return }
                    call.connection?.setMicrophone(on)
                }
            }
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

    // MARK: - Window

    /// The call screen stays above every sheet and pushed screen, in a window of its own.
    @discardableResult
    func showWindow() -> Bool {
        guard window == nil else { return true }
        guard let call, let scene = UIApplication.shared.activeWindow?.windowScene else { return false }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert - 1
        let host = UIHostingController(rootView: CallScreen(manager: self, call: call))
        host.view.backgroundColor = .black
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
        return true
    }

    func hideWindow() {
        window?.isHidden = true
        window = nil
        UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first?.windows.first?.makeKey()
    }

    // MARK: - Audio without CallKit

    private func activateAudioWithoutCallKit(video: Bool) {
        manualAudioActive = true
        configureAudio(video: video)
        audio.lockForConfiguration()
        try? audio.setActive(true)
        audio.unlockForConfiguration()
        audio.isAudioEnabled = true
        if let call, call.isSpeakerOn { setSpeaker(true) }
    }

    private func deactivateAudioWithoutCallKit() {
        manualAudioActive = false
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
