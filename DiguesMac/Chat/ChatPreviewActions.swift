import AppKit
import UniformTypeIdentifiers

@MainActor
extension ChatQuickLookView {
    func actionMenu() -> NSMenu? {
        guard current?.message.isViewerMedia == true else { return nil }
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, _ action: Selector) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            if #available(macOS 27, *) { item.preferredImageVisibility = .visible }
        }
        add(String(localized: "Save As…"), "square.and.arrow.down", #selector(saveMedia))
        add(String(localized: "Copy"), "doc.on.doc", #selector(copyMedia))
        add(String(localized: "Show in Chat"), "bubble.left", #selector(showInChat))
        add(String(localized: "Share"), "square.and.arrow.up", #selector(shareMedia))
        menu.addItem(.separator())
        add(String(localized: "Delete"), "trash", #selector(deleteMedia))
        return menu
    }

    @objc func openMenu() {
        guard let menu = actionMenu() else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: more.frame.maxX - menu.size.width, y: more.frame.maxY), in: self)
    }

    @objc private func saveMedia() {
        guard let item = current, let window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = ((item.message.fileName ?? item.url.lastPathComponent) as NSString).lastPathComponent
        panel.beginSheetModal(for: window) { [weak window] response in
            guard response == .OK, let destination = panel.url else { return }
            Task {
                do {
                    try await Self.export(item.url, to: destination)
                } catch {
                    if let window { await NSAlert(error: error).beginSheetModal(for: window) }
                }
            }
        }
    }

    @concurrent private static func export(_ source: URL, to destination: URL) async throws {
        let scoped = destination.startAccessingSecurityScopedResource()
        defer { if scoped { destination.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: source, options: .mappedIfSafe)
        try data.write(to: destination, options: .atomic)
    }

    @objc func copyMedia() {
        guard let item = current else { return }
        let url = item.url
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
        let version = pasteboard.changeCount
        guard !item.isVideo,
            let type = item.message.fileMime.flatMap({ UTType(mimeType: $0) }) ?? UTType(filenameExtension: url.pathExtension),
            type.conforms(to: .image)
        else { return }
        Task {
            guard let data = await Self.originalBytes(url), pasteboard.changeCount == version else { return }
            let format = NSPasteboard.PasteboardType(type.identifier)
            pasteboard.addTypes([format], owner: nil)
            pasteboard.setData(data, forType: format)
        }
    }

    @concurrent private static func originalBytes(_ url: URL) async -> Data? {
        try? Data(contentsOf: url, options: .mappedIfSafe)
    }

    @objc private func showInChat() {
        guard let item = current else { return }
        dismissViewer { [onShowInChat] in onShowInChat?(item.messageId) }
    }

    @objc private func shareMedia() {
        guard let item = current else { return }
        NSSharingServicePicker(items: [item.url]).show(relativeTo: more.bounds, of: more, preferredEdge: .minY)
    }

    @objc private func deleteMedia() {
        guard let item = current else { return }
        dismissViewer { [onDelete] in onDelete?(item.message) }
    }
}
