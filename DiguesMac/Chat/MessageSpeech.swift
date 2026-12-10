import AVFoundation

@MainActor
final class MessageSpeech {
    static let shared = MessageSpeech()
    private var synthesizer: AVSpeechSynthesizer?

    func read(_ text: String) {
        stop()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.language(of: text).flatMap { AVSpeechSynthesisVoice(language: $0.rawValue) }
        let synthesizer = AVSpeechSynthesizer()
        self.synthesizer = synthesizer
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer?.stopSpeaking(at: .immediate)
        synthesizer = nil
    }
}
