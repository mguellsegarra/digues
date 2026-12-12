import AVFoundation

@MainActor
final class MessageSpeech {
    static let shared = MessageSpeech()
    private var synthesizer: AVSpeechSynthesizer?
    private var player: AVAudioPlayer?
    private var playerDelegate: MacSpeechPlayerDelegate?
    private var fetchTask: Task<Void, Never>?
    private var generation = 0

    func read(_ text: String) {
        stop()
        let token = generation
        let snapshot = TranscriptionSettings.shared.snapshot()
        if snapshot.usesServerTTS {
            fetchTask = Task {
                do {
                    let data = try await OpenAISpeechClient.synthesize(text: text, using: snapshot)
                    guard !Task.isCancelled, token == generation else { return }
                    fetchTask = nil
                    let audioPlayer = try AVAudioPlayer(data: data)
                    let delegate = MacSpeechPlayerDelegate(generation: token)
                    audioPlayer.delegate = delegate
                    guard audioPlayer.prepareToPlay(), audioPlayer.play() else {
                        speakLocally(text)
                        return
                    }
                    self.player = audioPlayer
                    self.playerDelegate = delegate
                } catch {
                    guard !Task.isCancelled, token == generation else { return }
                    fetchTask = nil
                    // Fall back to system speech when the server is unreachable.
                    speakLocally(text)
                }
            }
        } else {
            speakLocally(text)
        }
    }

    private func speakLocally(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.language(of: text).flatMap { AVSpeechSynthesisVoice(language: $0.rawValue) }
        let synthesizer = AVSpeechSynthesizer()
        self.synthesizer = synthesizer
        synthesizer.speak(utterance)
    }

    func stop() {
        generation += 1
        fetchTask?.cancel()
        fetchTask = nil
        player?.delegate = nil
        player?.stop()
        player = nil
        playerDelegate = nil
        synthesizer?.stopSpeaking(at: .immediate)
        synthesizer = nil
    }

    fileprivate func finished(generation token: Int) {
        guard token == generation else { return }
        stop()
    }
}

private final class MacSpeechPlayerDelegate: NSObject, AVAudioPlayerDelegate {
    let generation: Int

    init(generation: Int) { self.generation = generation }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let generation = generation
        Task { @MainActor in MessageSpeech.shared.finished(generation: generation) }
    }
}
