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
        if item.isDeviceTalk {
            show(colors: DiguesAvatarPalette.accentSystemGradient, symbol: "desktopcomputer")
        } else if item.isSelfTalk {
            show(colors: DiguesAvatarPalette.accentSystemGradient, symbol: "bookmark.fill")
        } else {
            show(colors: DiguesAvatarPalette.gradient(for: item.id, coreColor: item.avatarContactColor), symbol: nil)
            initials.stringValue = DiguesAvatarPalette.initials(for: item.name)
            picture.contents = item.avatarPath.flatMap { AvatarImages.image(atPath: $0, pixelSize: 100) }
            initials.isHidden = picture.contents != nil
        }
    }

    func showArchive(isActive: Bool) {
        let colors =
            isActive
            ? DiguesAvatarPalette.accentSystemGradient
            : effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? DiguesAvatarPalette.archivedInactiveDarkGradient : DiguesAvatarPalette.archivedInactiveLightGradient
        show(colors: colors, symbol: "archivebox.fill")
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
        layer?.cornerRadius = bounds.width / 2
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
