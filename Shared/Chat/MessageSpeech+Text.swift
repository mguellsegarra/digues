import Foundation
import NaturalLanguage

extension MessageSpeech {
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
