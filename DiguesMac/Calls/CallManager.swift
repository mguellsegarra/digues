import AVFoundation
import AppKit
import Chatmail
import UserNotifications

@MainActor
final class CallManager: CallCoordinator {
    private var controller: CallWindowController?
    private var cameraTask: Task<Void, Never>?

    static func canCall(_ chat: ChatInfo?, peer: PeerContact?) -> Bool {
        guard let chat else { return false }
        return chat.chatType == "Single" && !chat.isSelfTalk && !chat.isDeviceChat && !chat.isContactRequest
            && chat.canSend != false && peer?.isBlocked != true
    }

    override func beginOutgoing(_ call: Call) {
        MessageSpeech.shared.stop()
        present(call, bringForward: true)
    }

    override func presentIncoming(_ call: Call) async -> Bool {
        present(call, bringForward: NSApp.isActive)
        guard !NSApp.isActive, AppModel.supportsUserNotifications, NotificationPreferences.isEnabled() else { return true }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Incoming call")
        if NotificationPreferences.showsPreview() {
            content.title = call.name
            content.body = [call.statusText, call.profile].compactMap { $0 }.joined(separator: " · ")
        }
        content.categoryIdentifier = Self.category.identifier
        if NotificationPreferences.playsSound() { content.sound = .default }
        let request = UNNotificationRequest(identifier: call.id.uuidString, content: content, trigger: nil)
        // The call window remains available when notifications are disabled by macOS.
        try? await UNUserNotificationCenter.current().add(request)
        if self.call !== call || call.phase != .ringing { withdraw(call) }
        return true
    }

    private func present(_ call: Call, bringForward: Bool) {
        let controller = CallWindowController(manager: self, call: call)
        self.controller = controller
        if bringForward { controller.showWindow(nil) } else { controller.window?.orderBack(nil) }
    }

    override func didFinish(_ call: Call) {
        cameraTask?.cancel()
        cameraTask = nil
        withdraw(call)
        controller?.dismiss()
        controller = nil
    }

    private func withdraw(_ call: Call) {
        guard call.direction == .incoming, AppModel.supportsUserNotifications else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [call.id.uuidString])
        center.removeDeliveredNotifications(withIdentifiers: [call.id.uuidString])
    }

    func showCurrentCall() { controller?.showWindow(nil) }

    func answer() {
        guard let call, call.direction == .incoming, call.phase == .ringing else { return }
        MessageSpeech.shared.stop()
        withdraw(call)
        accept(call)
    }

    func toggleCamera() {
        guard let call, let connection = call.connection else { return }
        cameraTask?.cancel()
        if connection.isCameraOn {
            connection.setCamera(false)
        } else {
            cameraTask = Task {
                let allowed = await AVCaptureDevice.requestAccess(for: .video)
                guard !Task.isCancelled, self.call === call else { return }
                if allowed, CallConnection.macCamera != nil {
                    connection.setCamera(true)
                } else {
                    controller?.showMediaError(String(localized: "Video unavailable"))
                }
            }
        }
    }

    override func reportFailure(_ description: String) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Call Failed")
        alert.informativeText = description
        if let main = NSApp.windows.first(where: { $0.windowController is MainWindowController }) {
            alert.beginSheetModal(for: main)
        } else {
            alert.runModal()
        }
    }

    nonisolated static let categoryID = "incoming-call"
    static let category = UNNotificationCategory(
        identifier: categoryID,
        actions: [
            UNNotificationAction(identifier: "answer", title: String(localized: "Accept"), options: [.foreground]),
            UNNotificationAction(identifier: "decline", title: String(localized: "Decline"), options: [.destructive]),
        ], intentIdentifiers: [])

    func respond(to identifier: String, action: String) {
        guard let call, call.id.uuidString == identifier, call.direction == .incoming, call.phase == .ringing else { return }
        switch action {
        case "answer":
            controller?.showWindow(nil)
            answer()
        case "decline": end()
        case UNNotificationDefaultActionIdentifier: controller?.showWindow(nil)
        default: break
        }
    }
}

extension Call {
    var statusText: String {
        switch phase {
        case .ringing where direction == .incoming:
            hasVideo ? String(localized: "Incoming video call") : String(localized: "Incoming call")
        case .ringing: String(localized: "Ringing…")
        case .connecting: String(localized: "Connecting…")
        case .active: BubbleFormat.duration(seconds: Date.now.timeIntervalSince(connectedAt ?? .now))
        }
    }
}
