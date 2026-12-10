import AppKit
import Chatmail
import ImageIO

struct WebxdcBubble: Equatable {
    let key: WebxdcStore.Key
    let info: WebxdcInfo?
    let icon: CGImage?

    @MainActor init(accountId: Int, messageId: Int) {
        key = WebxdcStore.Key(accountId: accountId, messageId: messageId)
        info = WebxdcStore.shared.info(accountId: accountId, messageId: messageId)
        icon = WebxdcStore.shared.icon(accountId: accountId, messageId: messageId)
    }

    static func fallbackTitle(_ message: ChatMessage) -> String {
        let title = ((message.fileName ?? "") as NSString).deletingPathExtension
        return title.isEmpty ? String(localized: "App") : title
    }
}

extension ChatRowLayout {
    mutating func addWebxdc(
        _ app: WebxdcBubble?, message: ChatMessage, at origin: CGPoint, width: CGFloat,
        style: ChatRowStyle, ready: Bool
    ) -> CGRect {
        let width = min(width, 232)
        let side = min(44, width)
        let icon = CGRect(origin: origin, size: CGSize(width: side, height: side))
        webxdcKey = ready ? app?.key : nil
        webxdcIcon = (icon, app?.icon)
        let ink = isOutgoing ? style.outgoingText : style.incomingText
        let detail = isOutgoing ? style.outgoingMeta : style.incomingMeta
        let accent = isOutgoing ? style.outgoingAccent : style.accent
        let name = app?.info?.name ?? WebxdcBubble.fallbackTitle(message)
        if app?.icon == nil {
            panels.append((icon, accent.withAlphaComponent(0.14), 10))
            let initial = line(String(name.prefix(1)).uppercased(), MacTypography.avatarInitials, accent, side)
            parts.append(.init(layout: initial, origin: centered(initial, in: icon)))
        }
        let left = icon.maxX + 10
        let labelWidth = max(1, width - side - 10)
        let title = line(name, MacTypography.header, ink, labelWidth)
        let summary = line(
            app?.info?.summary.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "App"), MacTypography.body, detail,
            labelWidth)
        let top = floor(icon.midY - (title.size.height + 2 + summary.size.height) / 2)
        parts.append(.init(layout: title, origin: CGPoint(x: left, y: top)))
        parts.append(.init(layout: summary, origin: CGPoint(x: left, y: top + title.size.height + 2)))
        let button = CGRect(x: origin.x, y: icon.maxY + 8, width: width, height: 28)
        let downloading = message.downloadState == "InProgress"
        let label =
            ready ? String(localized: "Start") : downloading ? String(localized: "Downloading…") : String(localized: "Download")
        let action = line(label, MacTypography.chatHeaderTitle, accent, width)
        panels.append((button, accent.withAlphaComponent(0.15), button.height / 2))
        parts.append(.init(layout: action, origin: centered(action, in: button)))
        let box = icon.union(button)
        if !downloading { targets.append(Target(rect: box, action: ready ? .webxdc : .download)) }
        return box
    }

    private func line(_ value: String, _ font: NSFont, _ color: NSColor, _ width: CGFloat) -> ChatTextLayout {
        ChatTextLayout(
            NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: color]),
            width: width, truncated: true)
    }

    private func centered(_ line: ChatTextLayout, in box: CGRect) -> CGPoint {
        CGPoint(x: floor(box.midX - line.size.width / 2), y: floor(box.midY - line.size.height / 2))
    }
}

extension WebxdcStore {
    @concurrent static func decodeIcon(_ data: Data) async -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 240,
            ] as CFDictionary)
    }
}
