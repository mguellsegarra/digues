import AppKit
import Chatmail
import SwiftUI

extension AppModel {
    /// Same initials and colours as the chat list, for chats without a photo.
    func initialsAvatar(_ chat: ChatInfo) -> Data? {
        let colors = DiguesAvatarPalette.gradient(for: chat.id, coreColor: chat.chatType == "Single" ? chat.color : nil)
        let image = NSImage(size: NSSize(width: 120, height: 120), flipped: false) { rect in
            NSBezierPath(ovalIn: rect).addClip()
            NSGradient(starting: NSColor(colors.top), ending: NSColor(colors.bottom))?.draw(in: rect, angle: -90)
            let text = NSAttributedString(
                string: DiguesAvatarPalette.initials(for: chat.name),
                attributes: [.font: NSFont.systemFont(ofSize: 46, weight: .semibold), .foregroundColor: NSColor.white])
            let size = text.size()
            text.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
            return true
        }
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }
}
