/// Shared code asks for feedback after a link action; a Mac has no haptics for it.
@MainActor
enum DiguesHaptics {
    static func success() {}
    static func error() {}
}
