import Testing

@testable import Digues

struct MessageSpeechTests {
    @Test func spokenTextDropsMarkersAndSpoilers() {
        #expect(MessageSpeech.spokenText("the killer is **really** ||Bob||") == "the killer is really")
    }

    @Test(arguments: [("Bon dia, com va?", "ca"), ("Vale, nos vemos mañana a las cinco", "es"), ("ok", nil)])
    func languageNeedsAConfidentGuess(text: String, language: String?) {
        #expect(MessageSpeech.language(of: text)?.rawValue == language)
    }

    @Test(arguments: [(1.0, 1.5), (1.5, 2.0), (2.0, 1.0), (1.25, 1.5)])
    func speedCyclesBackToNormal(speed: Double, next: Double) {
        #expect(VoicePlaybackRate.next(after: speed) == next)
    }
}
