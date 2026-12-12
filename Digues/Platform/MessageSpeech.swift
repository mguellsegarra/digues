import AVFoundation
import Chatmail
import Observation

/// Reads a message aloud with the system voice or a configured OpenAI-compatible TTS server; the chat's playback bar drives it.
@MainActor @Observable
final class MessageSpeech {
    static let shared = MessageSpeech()

    /// The message being read; ids repeat across profiles, so it carries the profile.
    struct Item: Equatable {
        let accountId: Int
        let messageID: Int
        let sender: String
    }

    private(set) var item: Item?
    private(set) var playing = false
    private(set) var progress = 0.0
    /// One per utterance: a stopped synthesizer can stay paused, and its late callbacks carry an old generation.
    @ObservationIgnored private var synthesizer: AVSpeechSynthesizer?
    /// The synthesizer holds its delegate weakly.
    @ObservationIgnored private var delegate: Delegate?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var playerDelegate: PlayerDelegate?
    @ObservationIgnored private var fetchTask: Task<Void, Never>?
    @ObservationIgnored private var progressTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var text: NSString = ""
    @ObservationIgnored private var voice: AVSpeechSynthesisVoice?
    /// Where the current utterance starts in `text`, and the word it reached, both UTF-16 offsets.
    @ObservationIgnored private var offset = 0
    @ObservationIgnored private var reached = 0
    /// The speed changed while paused: resume starts over from the word reached.
    @ObservationIgnored private var restart = false

    func isReading(_ message: ChatMessage, accountId: Int) -> Bool {
        item?.accountId == accountId && item?.messageID == message.id
    }

    func speak(_ message: ChatMessage, accountId: Int) {
        let spoken = Self.spokenText(message.text)
        guard !spoken.isEmpty, !VoicePlayback.shared.recording else { return }
        VoicePlayback.shared.stop()
        progress = 0
        item = Item(accountId: accountId, messageID: message.id, sender: message.voiceSenderName)
        text = spoken as NSString
        voice = Self.language(of: spoken).flatMap { AVSpeechSynthesisVoice(language: $0.rawValue) }
        let snapshot = TranscriptionSettings.shared.snapshot()
        if snapshot.usesServerTTS {
            startServerSpeech(spoken, snapshot: snapshot)
        } else {
            start(at: 0)
        }
    }

    func toggle() {
        guard item != nil, !VoicePlayback.shared.recording else { return }
        if let player {
            if playing {
                player.pause()
                progressTask?.cancel()
                progressTask = nil
                playing = false
            } else {
                VoicePlayback.shared.stop()
                player.rate = Float(VoicePlayback.shared.speed)
                player.play()
                playing = true
                startProgressLoop(for: player, generation: generation)
            }
            return
        }
        guard fetchTask == nil else {
            stop()
            return
        }
        if playing {
            // Before the audio starts there is nothing to pause: silence it and resume from the word reached.
            if synthesizer?.pauseSpeaking(at: .word) != true {
                discard()
                restart = true
            }
            playing = false
            return
        }
        VoicePlayback.shared.stop()
        if restart || synthesizer?.continueSpeaking() != true {
            start(at: reached)
        } else {
            playing = true
        }
    }

    /// The utterance can't change speed while it plays, so the rest is read again from the current word.
    func speedChanged() {
        guard item != nil else { return }
        if let player {
            player.rate = Float(VoicePlayback.shared.speed)
            return
        }
        guard fetchTask == nil else { return }
        if playing { start(at: reached) } else { restart = true }
    }

    func stop() {
        discard()
        item = nil
        playing = false
        progress = 0
    }

    private func discard() {
        generation += 1
        fetchTask?.cancel()
        fetchTask = nil
        progressTask?.cancel()
        progressTask = nil
        player?.delegate = nil
        player?.stop()
        player = nil
        playerDelegate = nil
        synthesizer?.delegate = nil
        synthesizer?.stopSpeaking(at: .immediate)
        synthesizer = nil
        delegate = nil
    }

    private func startServerSpeech(_ spoken: String, snapshot: TranscriptionSettings.Snapshot) {
        discard()
        let token = generation
        playing = true
        fetchTask = Task {
            do {
                let audioData = try await OpenAISpeechClient.synthesize(
                    text: spoken, using: snapshot, speed: 1.0)
                guard !Task.isCancelled, token == generation else { return }
                fetchTask = nil
                try startAudioPlayer(with: audioData, generation: token)
            } catch {
                guard !Task.isCancelled, token == generation else { return }
                fetchTask = nil
                // Fall back to the system voice when the server is unreachable or fails.
                start(at: 0)
            }
        }
    }

    private func startAudioPlayer(with data: Data, generation token: Int) throws {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
        let audioPlayer = try AVAudioPlayer(data: data)
        audioPlayer.enableRate = true
        audioPlayer.rate = Float(VoicePlayback.shared.speed)
        let delegate = PlayerDelegate(generation: token)
        audioPlayer.delegate = delegate
        guard audioPlayer.prepareToPlay(), audioPlayer.play() else {
            throw OpenAISpeechClient.SpeechError.emptyAudio
        }
        self.player = audioPlayer
        self.playerDelegate = delegate
        playing = true
        startProgressLoop(for: audioPlayer, generation: token)
    }

    private func startProgressLoop(for audioPlayer: AVAudioPlayer, generation token: Int) {
        progressTask?.cancel()
        progressTask = Task {
            while !Task.isCancelled, token == generation {
                if audioPlayer.duration > 0 {
                    progress = min(1, max(0, audioPlayer.currentTime / audioPlayer.duration))
                }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    private func start(at position: Int) {
        discard()
        let synthesizer = AVSpeechSynthesizer()
        // Its own session: plays with the silent switch on and leaves voice playback's route alone.
        synthesizer.usesApplicationAudioSession = false
        let delegate = Delegate(generation: generation)
        synthesizer.delegate = delegate
        self.synthesizer = synthesizer
        self.delegate = delegate
        let utterance = AVSpeechUtterance(string: text.substring(from: position))
        utterance.voice = voice
        utterance.rate = Self.rate(VoicePlayback.shared.speed)
        offset = position
        reached = position
        restart = false
        synthesizer.speak(utterance)
        playing = true
    }

    fileprivate func spoke(_ range: NSRange, generation: Int) {
        guard generation == self.generation, text.length > 0, range.location != NSNotFound else { return }
        reached = min(text.length, offset + range.location)
        progress = Double(min(text.length, reached + range.length)) / Double(text.length)
    }

    /// The system can pause or cancel the speech too; the bar follows.
    fileprivate func paused(_ paused: Bool, generation: Int) {
        guard generation == self.generation else { return }
        playing = !paused
    }

    fileprivate func ended(generation: Int) {
        guard generation == self.generation else { return }
        stop()
    }

    /// Measured with the system voice: 0.5 (the default) reads at 1×, 0.59 at about 1.5×, 0.68 at about 2×.
    nonisolated static func rate(_ speed: Double) -> Float {
        Float(Double(AVSpeechUtteranceDefaultSpeechRate) + 0.18 * (speed - 1))
    }
}

/// Forwards one utterance's callbacks, tagged with the generation it was started in.
private final class Delegate: NSObject, AVSpeechSynthesizerDelegate {
    let generation: Int

    init(generation: Int) { self.generation = generation }

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        let generation = generation
        Task { @MainActor in MessageSpeech.shared.spoke(characterRange, generation: generation) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
        let generation = generation
        Task { @MainActor in MessageSpeech.shared.paused(true, generation: generation) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) {
        let generation = generation
        Task { @MainActor in MessageSpeech.shared.paused(false, generation: generation) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let generation = generation
        Task { @MainActor in MessageSpeech.shared.ended(generation: generation) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let generation = generation
        Task { @MainActor in MessageSpeech.shared.ended(generation: generation) }
    }
}

private final class PlayerDelegate: NSObject, AVAudioPlayerDelegate {
    let generation: Int

    init(generation: Int) { self.generation = generation }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let generation = generation
        Task { @MainActor in MessageSpeech.shared.ended(generation: generation) }
    }
}
