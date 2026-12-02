import AppKit

extension NSGlassEffectView {
    /// The chat's floating header, buttons and composer: in dark the reference draws them darker than the history.
    static func chatChrome() -> NSGlassEffectView {
        let glass = NSGlassEffectView()
        glass.tintColor = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .black.withAlphaComponent(0.4) : .clear
        }
        return glass
    }
}
