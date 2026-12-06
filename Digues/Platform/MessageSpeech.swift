import AVFoundation
import NaturalLanguage

/// Reads a message aloud with the system voice for the language it is written in.
@MainActor
enum MessageSpeech {
    /// Created on the first Speak, so opening the message menu stays cheap.
    private static var synthesizer: AVSpeechSynthesizer?

    static var isSpeaking: Bool { synthesizer?.isSpeaking == true }

    static func speak(_ text: String) {
        VoicePlayback.shared.stop()
        let synthesizer = synthesizer ?? AVSpeechSynthesizer()
        // Its own session: plays with the silent switch on and leaves voice playback's route alone.
        synthesizer.usesApplicationAudioSession = false
        Self.synthesizer = synthesizer
        synthesizer.stopSpeaking(at: .immediate)
        let spoken = spokenText(text)
        let utterance = AVSpeechUtterance(string: spoken)
        if let language = language(of: spoken) {
            utterance.voice = AVSpeechSynthesisVoice(language: language.rawValue)
        }
        synthesizer.speak(utterance)
    }

    static func stop() { synthesizer?.stopSpeaking(at: .immediate) }

    /// Markers removed and spoilers left out, as the bubble shows them; empty when nothing is left to read.
    /// shortcut: also drops "⠿" the sender typed, accepted since nobody writes it.
    nonisolated static func spokenText(_ text: String) -> String {
        MessageMarkup.preview(text).replacing(#/⠿+/#, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// nil (the system voice) when the guess is weak: short replies like "ok" read as Polish.
    nonisolated static func language(of text: String) -> NLLanguage? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(500)))
        return recognizer.languageHypotheses(withMaximum: 1).first { $0.value >= 0.6 }?.key
    }
}
