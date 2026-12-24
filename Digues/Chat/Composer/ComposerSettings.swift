import CoreGraphics
import Foundation
import Observation

/// Persists which optional buttons appear in the chat message bar.
/// Dictation shares `TranscriptionSettings.dictationEnabled` as its single source of truth.
@MainActor @Observable
final class ComposerSettings {
    static let shared = ComposerSettings()

    static let showStickersKey = "composerShowStickers"
    static let showVoiceMessageKey = "composerShowVoiceMessage"
    static let showCameraKey = "composerShowCamera"

    @ObservationIgnored private let defaults: UserDefaults
    let transcription: TranscriptionSettings

    var showStickers: Bool {
        didSet { defaults.set(showStickers, forKey: Self.showStickersKey) }
    }

    var showVoiceMessage: Bool {
        didSet { defaults.set(showVoiceMessage, forKey: Self.showVoiceMessageKey) }
    }

    var showCamera: Bool {
        didSet { defaults.set(showCamera, forKey: Self.showCameraKey) }
    }

    var showDictation: Bool {
        get { transcription.dictationEnabled }
        set { transcription.dictationEnabled = newValue }
    }

    init(defaults: UserDefaults = .standard, transcription: TranscriptionSettings = .shared) {
        self.defaults = defaults
        self.transcription = transcription
        self.showStickers = defaults.object(forKey: Self.showStickersKey) as? Bool ?? true
        self.showVoiceMessage = defaults.object(forKey: Self.showVoiceMessageKey) as? Bool ?? true
        self.showCamera = defaults.object(forKey: Self.showCameraKey) as? Bool ?? false
    }

    var isDefault: Bool {
        showStickers && showVoiceMessage && !showCamera && !transcription.dictationEnabled
    }

    func reset() {
        showStickers = true
        showVoiceMessage = true
        showCamera = false
        transcription.dictationEnabled = false
    }

    /// Trailing inset inside the composer pill so the rightmost icon centres 20pt from the edge, or text keeps a 12pt margin.
    nonisolated static func innerTrailingPadding(
        showVoiceMessage: Bool,
        showDictation: Bool,
        showCamera: Bool,
        showStickers: Bool
    ) -> CGFloat {
        if showVoiceMessage { return 40 }
        if showDictation { return 4 }
        if showCamera { return 2 }
        if showStickers { return 0 }
        return 8
    }
}
