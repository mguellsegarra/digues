import AppKit
import Chatmail
import ImageIO
import SwiftUI

/// Round avatar: the chat's picture, or initials or a symbol on its colour gradient. Same frame either way.
@MainActor
final class AvatarView: NSView {
    private let gradient = CAGradientLayer()
    private let picture = CALayer()
    private let initials = NSTextField(labelWithString: "")
    private let symbol = NSImageView()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        gradient.startPoint = CGPoint(x: 0.5, y: 1)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        picture.contentsGravity = .resizeAspectFill
        layer?.addSublayer(gradient)
        layer?.addSublayer(picture)
        initials.font = MacTypography.avatarInitials
        initials.textColor = .white
        initials.alignment = .center
        symbol.contentTintColor = .white
        symbol.symbolConfiguration = .init(pointSize: 22, weight: .medium)
        addSubview(initials)
        addSubview(symbol)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ item: ChatListItem) {
        show(
            id: item.id, name: item.name, coreColor: item.avatarContactColor, picture: item.avatarPath,
            isDevice: item.isDeviceTalk, isSelf: item.isSelfTalk)
    }

    func show(_ chat: ChatInfo) {
        show(
            id: chat.id, name: chat.name, coreColor: chat.chatType == "Single" ? chat.color : nil,
            picture: chat.profileImage, isDevice: chat.isDeviceChat, isSelf: chat.isSelfTalk)
    }

    func show(_ sender: ContactInfo) {
        show(
            id: sender.id, name: sender.displayName, coreColor: sender.color, picture: sender.profileImage,
            isDevice: false, isSelf: false)
    }

    func show(_ contact: PeerContact) {
        show(
            id: contact.id, name: contact.displayName, coreColor: contact.color, picture: contact.profileImage,
            isDevice: false, isSelf: false)
    }

    func showProfile(id: Int, name: String, coreColor: String?, picture path: String?) {
        show(id: id, name: name, coreColor: coreColor, picture: path, isDevice: false, isSelf: false)
    }

    /// Replaces the picture shown after `show`, nil for the initials; a group photo change shows before core has it.
    func showPicture(_ image: CGImage?) {
        picture.contents = image
        initials.isHidden = image != nil
    }

    private func show(id: Int, name: String, coreColor: String?, picture path: String?, isDevice: Bool, isSelf: Bool) {
        if isDevice {
            show(colors: DiguesAvatarPalette.accentSystemGradient, symbol: "desktopcomputer")
        } else if isSelf {
            show(colors: DiguesAvatarPalette.accentSystemGradient, symbol: "bookmark.fill")
        } else {
            show(colors: DiguesAvatarPalette.gradient(for: id, coreColor: coreColor), symbol: nil)
            initials.stringValue = DiguesAvatarPalette.initials(for: name)
            picture.contents = path.flatMap { AvatarImages.image(atPath: $0, pixelSize: 200) }
            initials.isHidden = picture.contents != nil
        }
    }

    private func show(colors: (top: Color, bottom: Color), symbol name: String?) {
        gradient.colors = [NSColor(colors.top).cgColor, NSColor(colors.bottom).cgColor]
        picture.contents = nil
        initials.isHidden = name != nil
        symbol.isHidden = name == nil
        symbol.image = name.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
    }

    override func layout() {
        super.layout()
        let diameter = min(bounds.width, bounds.height)
        layer?.cornerRadius = diameter / 2
        if diameter > 0 {
            let initialsSize = max(12, round(diameter * 0.38))
            if initials.font?.pointSize != initialsSize {
                initials.font = .systemFont(ofSize: initialsSize, weight: .semibold)
            }
            let symbolSize = max(13, round(diameter * 0.44))
            symbol.symbolConfiguration = .init(pointSize: symbolSize, weight: .medium)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        picture.frame = bounds
        CATransaction.commit()
        let height = ceil(initials.intrinsicContentSize.height)
        initials.frame = CGRect(x: 0, y: (bounds.height - height) / 2, width: bounds.width, height: height)
        symbol.frame = bounds
    }
}

/// Decoded avatar pictures. Read synchronously and kept, so a row shows its final picture in its first frame.
// shortcut: keyed by path only; core writes a changed avatar to a new blob file, so a stale hit needs a reused name.
@MainActor
enum AvatarImages {
    private static let cache = NSCache<NSString, CGImage>()

    static func image(atPath path: String, pixelSize: Int) -> CGImage? {
        let key = "\(path)#\(pixelSize)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelSize,
        ]
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}
