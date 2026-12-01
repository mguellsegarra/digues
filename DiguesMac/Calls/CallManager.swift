import Chatmail

// shortcut: no calls on the Mac yet, AppModel only needs these hooks; replace with a WebRTC manager when calls come.
@MainActor
final class CallManager {
    let call: Never? = nil
    var onCallChanged: () -> Void = {}
    func attach(_ session: CoreSession) {}
}
