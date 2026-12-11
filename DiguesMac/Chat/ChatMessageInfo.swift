import AppKit
import Chatmail
import NaturalLanguage
import Translation

/// The message details sheet: the readable fields first, then core's full report to select and copy.
enum ChatMessageInfo {
    static func summary(_ message: ChatMessage) -> [String] {
        func date(_ seconds: Int64) -> String {
            Date(timeIntervalSince1970: TimeInterval(seconds)).formatted(date: .abbreviated, time: .standard)
        }
        var lines = [String(localized: "Sent: \(date(message.timestamp))")]
        if !message.isOutgoing, message.receivedTimestamp > 0 {
            lines.append(String(localized: "Received: \(date(message.receivedTimestamp))"))
        }
        let name = message.overrideSenderName ?? message.sender.displayName
        let address = message.sender.address
        lines.append(address.isEmpty ? String(localized: "From: \(name)") : String(localized: "From: \(name) <\(address)>"))
        if message.isOutgoing, let status = MessageDeliveryStatus(coreState: message.state) {
            lines.append(String(localized: "Status: \(status.label)"))
        }
        if let bytes = message.fileBytes, bytes > 0 {
            lines.append(String(localized: "Size: \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"))
        }
        return lines
    }

    @MainActor static func present(_ message: ChatMessage, details: String, in window: NSWindow) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Message Info")
        alert.informativeText = summary(message).joined(separator: "\n")
        alert.accessoryView = detailsView(details)
        alert.beginSheetModal(for: window)
    }

    @MainActor private static func detailsView(_ text: String) -> NSView {
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = CGRect(x: 0, y: 0, width: 380, height: 160)
        scroll.borderType = .bezelBorder
        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            view.string = text
            view.setAccessibilityLabel(String(localized: "Details"))
        }
        return scroll
    }
}

/// Translates a message into the app language with the on-device models, without the system panel AppKit lacks.
enum ChatMessageTranslation {
    /// The detected language of `text` when it differs from the app language; nil hides Translate.
    static func foreignLanguage(of text: String) -> Locale.Language? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let code = recognizer.dominantLanguage?.rawValue else { return nil }
        let source = Locale.Language(identifier: code)
        return source.languageCode == target.languageCode ? nil : source
    }

    private static var target: Locale.Language {
        Locale.Language(identifier: Bundle.main.preferredLocalizations.first ?? "en")
    }

    @MainActor static func translate(_ text: String, from source: Locale.Language, in window: NSWindow) async {
        let target = target
        switch await LanguageAvailability().status(from: source, to: target) {
        case .installed:
            do {
                let response = try await TranslationSession(installedSource: source, target: target).translate(text)
                guard window.isVisible, window.attachedSheet == nil else { return }
                let alert = NSAlert()
                let code = source.languageCode?.identifier ?? ""
                let language = Locale.current.localizedString(forLanguageCode: code) ?? code
                alert.messageText = String(localized: "Translated from \(language)")
                alert.informativeText = response.targetText
                alert.addButton(withTitle: String(localized: "Done"))
                alert.addButton(withTitle: String(localized: "Copy"))
                alert.beginSheetModal(for: window) { choice in
                    if choice == .alertSecondButtonReturn { SystemActions.copy(response.targetText) }
                }
            } catch {
                show(error.localizedDescription, in: window)
            }
        case .supported:
            // shortcut: AppKit has no in-app download prompt; System Settings installs the languages.
            show(
                String(
                    localized: "Download this language in System Settings > General > Language & Region > Translation Languages."),
                in: window)
        default:
            show(String(localized: "This message can’t be translated."), in: window)
        }
    }

    @MainActor private static func show(_ text: String, in window: NSWindow) {
        guard window.isVisible, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = text
        alert.beginSheetModal(for: window)
    }
}
