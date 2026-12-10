import AVFoundation
import CallKit
import Chatmail
import SwiftUI
@preconcurrency import WebRTC

/// CallKit owns the iPhone audio session and reports calls to the system.
@MainActor @Observable
final class CallManager: CallCoordinator {
    var failure: String?
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private let provider: CXProvider?
    @ObservationIgnored private let controller = CXCallController()
    private let audio = RTCAudioSession.sharedInstance()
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

    override func beginOutgoing(_ call: Call) {
        showWindow()
        if provider != nil {
            let start = CXStartCallAction(call: call.id, handle: CXHandle(type: .generic, value: call.name))
            start.isVideo = call.hasVideo
            controller.request(CXTransaction(action: start)) { error in
                guard let error else { return }
                Task { @MainActor in self.fail(call, error) }
            }
        } else {
            activateAudioWithoutCallKit(video: call.hasVideo)
        }
    }

    override func didConnect(_ call: Call) {
        if call.direction == .outgoing { provider?.reportOutgoingCall(with: call.id, connectedAt: nil) }
    }

    override func didFinish(_ call: Call) {
        hideWindow()
        if provider == nil { deactivateAudioWithoutCallKit() }
    }

    override func remoteEnded(_ call: Call, answeredElsewhere: Bool) {
        provider?.reportCall(with: call.id, endedAt: nil, reason: answeredElsewhere ? .answeredElsewhere : .remoteEnded)
    }

    override func reportFailure(_ description: String) { failure = description }

    override func presentIncoming(_ call: Call) async -> Bool {
        guard let provider else {
            showWindow()
            return true
        }
        let update = CXCallUpdate()
        // Without notification previews the lock screen names no one, like a message banner.
        let caller =
            NotificationPreferences.showsPreview()
            ? call.profile.map { "\(call.name) (\($0))" } ?? call.name : String(localized: "Incoming Call")
        update.remoteHandle = CXHandle(type: .generic, value: caller)
        update.localizedCallerName = caller
        update.hasVideo = call.hasVideo
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false
        do {
            try await provider.reportNewIncomingCall(with: call.id, update: update)
            return true
        } catch {
            // CallKit suppresses calls during Do Not Disturb.
            return false
        }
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
    override func end() {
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
