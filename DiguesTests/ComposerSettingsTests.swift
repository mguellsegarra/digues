import Foundation
import Testing

@testable import Digues

@MainActor
struct ComposerSettingsTests {
    private func makeIsolated() throws -> (ComposerSettings, UserDefaults, String, TranscriptionSettings) {
        let suite = "dev.ondori.Digues.ComposerSettingsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let transcription = TranscriptionSettings(defaults: defaults, keychainService: "\(suite).keys")
        let settings = ComposerSettings(defaults: defaults, transcription: transcription)
        return (settings, defaults, suite, transcription)
    }

    @Test func defaultsShowStickersAndVoiceOnly() throws {
        let (settings, defaults, suite, _) = try makeIsolated()
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(settings.showStickers == true)
        #expect(settings.showVoiceMessage == true)
        #expect(settings.showCamera == false)
        #expect(settings.showDictation == false)
        #expect(settings.isDefault == true)
    }

    @Test func changesPersistAcrossReloads() throws {
        let (settings, defaults, suite, transcription) = try makeIsolated()
        defer { defaults.removePersistentDomain(forName: suite) }

        settings.showStickers = false
        settings.showVoiceMessage = false
        settings.showCamera = true
        settings.showDictation = true

        #expect(settings.isDefault == false)
        #expect(transcription.dictationEnabled == true)

        let reloadedTranscription = TranscriptionSettings(defaults: defaults, keychainService: "\(suite).keys")
        let reloaded = ComposerSettings(defaults: defaults, transcription: reloadedTranscription)
        #expect(reloaded.showStickers == false)
        #expect(reloaded.showVoiceMessage == false)
        #expect(reloaded.showCamera == true)
        #expect(reloaded.showDictation == true)
        #expect(reloaded.isDefault == false)
    }

    @Test func resetRestoresDefaultsWithoutTouchingOtherTranscriptionSettings() throws {
        let (settings, defaults, suite, transcription) = try makeIsolated()
        defer { defaults.removePersistentDomain(forName: suite) }

        transcription.engine = .customServer
        transcription.serverURL = "https://example.org/v1"
        transcription.dictationStyle = .casual
        settings.showStickers = false
        settings.showVoiceMessage = false
        settings.showCamera = true
        settings.showDictation = true

        settings.reset()

        #expect(settings.showStickers == true)
        #expect(settings.showVoiceMessage == true)
        #expect(settings.showCamera == false)
        #expect(settings.showDictation == false)
        #expect(settings.isDefault == true)
        #expect(transcription.engine == .customServer)
        #expect(transcription.serverURL == "https://example.org/v1")
        #expect(transcription.dictationStyle == .casual)
    }

    @Test func innerTrailingPaddingMatchesRightmostVisibleButton() {
        #expect(
            ComposerSettings.innerTrailingPadding(
                showVoiceMessage: true, showDictation: true, showCamera: true, showStickers: true) == 40)
        #expect(
            ComposerSettings.innerTrailingPadding(
                showVoiceMessage: true, showDictation: false, showCamera: false, showStickers: false) == 40)
        #expect(
            ComposerSettings.innerTrailingPadding(
                showVoiceMessage: false, showDictation: true, showCamera: true, showStickers: true) == 2)
        #expect(
            ComposerSettings.innerTrailingPadding(
                showVoiceMessage: false, showDictation: false, showCamera: true, showStickers: true) == 2)
        #expect(
            ComposerSettings.innerTrailingPadding(
                showVoiceMessage: false, showDictation: false, showCamera: false, showStickers: true) == 0)
        #expect(
            ComposerSettings.innerTrailingPadding(
                showVoiceMessage: false, showDictation: false, showCamera: false, showStickers: false) == 8)
    }
}
