// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE

import Chatmail
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Renders a circular gradient-and-initials avatar PNG with CoreGraphics and CoreText, safe inside the
/// notification service extension's memory limit and shared with both the iOS and macOS apps.
enum NotificationAvatarRenderer {
    static func initialsPNG(for chat: ChatInfo, pixelSize: Int = 240) -> Data? {
        let colors = gradient(for: chat)
        let letters = DiguesAvatarPalette.initials(for: chat.name)
        return render(
            initials: letters,
            topColor: PlatformColor(colors.top).cgColor,
            bottomColor: PlatformColor(colors.bottom).cgColor,
            pixelSize: pixelSize
        )
    }

    static func initialsPNG(id: Int, name: String, coreColor: String?, pixelSize: Int = 240) -> Data? {
        let colors = DiguesAvatarPalette.gradient(for: id, coreColor: coreColor)
        let letters = DiguesAvatarPalette.initials(for: name)
        return render(
            initials: letters,
            topColor: PlatformColor(colors.top).cgColor,
            bottomColor: PlatformColor(colors.bottom).cgColor,
            pixelSize: pixelSize
        )
    }

    private static func gradient(for chat: ChatInfo) -> (top: Color, bottom: Color) {
        if chat.isDeviceChat { return DiguesAvatarPalette.accentSystemGradient }
        if chat.isSelfTalk { return DiguesAvatarPalette.blueGradient }
        return DiguesAvatarPalette.gradient(for: chat.id, coreColor: chat.avatarContactColor)
    }

    private static func render(
        initials: String, topColor: CGColor, bottomColor: CGColor, pixelSize: Int
    ) -> Data? {
        guard pixelSize > 0 else { return nil }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil,
                width: pixelSize,
                height: pixelSize,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return nil }

        let size = CGFloat(pixelSize)
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        context.addEllipse(in: rect)
        context.clip()

        let locations: [CGFloat] = [0.0, 1.0]
        if let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [topColor, bottomColor] as CFArray,
            locations: locations
        ) {
            // CoreGraphics origin is bottom-left, so top is at y = size and bottom at y = 0.
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: size),
                end: CGPoint(x: 0, y: 0),
                options: []
            )
        }

        if !initials.isEmpty {
            let baseSize = (size * 26.0 / 60.0).rounded(.down)
            let line = fittedLine(for: initials, baseFontSize: baseSize, maxWidth: size * 0.78)
            let bounds = lineBounds(of: line)
            let opticalOffset = initials == "B" ? (size * 0.01).rounded() : 0
            let origin = CGPoint(
                x: floor(-bounds.origin.x + (size - bounds.size.width) / 2.0) + opticalOffset,
                y: floor(-bounds.origin.y + (size - bounds.size.height) / 2.0)
            )
            context.textMatrix = .identity
            context.textPosition = origin
            CTLineDraw(line, context)
        }

        guard let cgImage = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private static func fittedLine(for text: String, baseFontSize: CGFloat, maxWidth: CGFloat) -> CTLine {
        let initial = makeLine(for: text, fontSize: baseFontSize)
        let width = lineBounds(of: initial).width
        guard width > maxWidth, width > 0 else { return initial }
        let scaledSize = max(12, (baseFontSize * (maxWidth / width)).rounded(.down))
        return makeLine(for: text, fontSize: scaledSize)
    }

    /// Bitmap emoji glyphs have no vector path, so `.useGlyphPathBounds` returns `.zero` for them.
    private static func lineBounds(of line: CTLine) -> CGRect {
        let glyphBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        return glyphBounds.isEmpty ? CTLineGetBoundsWithOptions(line, []) : glyphBounds
    }

    private static func makeLine(for text: String, fontSize: CGFloat) -> CTLine {
        let base = PlatformFont.systemFont(ofSize: fontSize, weight: .bold)
        let font: PlatformFont
        if let descriptor = base.fontDescriptor.withDesign(.rounded) {
            #if canImport(UIKit)
                font = PlatformFont(descriptor: descriptor, size: fontSize)
            #else
                font = PlatformFont(descriptor: descriptor, size: fontSize) ?? base
            #endif
        } else {
            font = base
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: PlatformColor.white,
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }
}
