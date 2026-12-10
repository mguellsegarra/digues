import AppKit

@MainActor
enum MacAppIcon {
    private static let key = "macAppIcon"

    static func selected(in defaults: UserDefaults = .standard) -> AppIconChoice {
        defaults.string(forKey: key).flatMap(AppIconChoice.init(rawValue:)) ?? .standard
    }

    static func image(for choice: AppIconChoice) -> NSImage? {
        guard let name = choice.alternateName else { return nil }
        guard let source = NSImage(named: name + "Dock") else { return nil }
        let size = NSSize(width: 1024, height: 1024)
        return NSImage(size: size, flipped: false) { bounds in
            let rect = bounds.insetBy(dx: 100, dy: 100)
            NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185).addClip()
            source.draw(in: rect)
            return true
        }
    }

    static func select(_ choice: AppIconChoice, in defaults: UserDefaults = .standard) {
        defaults.set(choice.rawValue, forKey: key)
        NSApp.applicationIconImage = image(for: choice)
    }
}
