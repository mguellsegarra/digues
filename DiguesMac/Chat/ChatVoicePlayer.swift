import AVFAudio
import Observation

private actor MacVoicePlayback {
    private let file: String
    private var player: AVAudioPlayer?

    init(file: String) { self.file = file }

    func setPlaying(_ playing: Bool, rate: Float) throws {
        try Task.checkCancellation()
        if player == nil {
            let opened = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: file))
            opened.enableRate = true
            player = opened
        }
        try Task.checkCancellation()
        guard let player else { return }
        player.rate = rate
        if playing {
            guard player.isPlaying || player.play() else { throw CocoaError(.fileReadUnknown) }
        } else {
            player.pause()
        }
    }

    func status() -> (playing: Bool, position: Double, duration: Double) {
        (player?.isPlaying == true, player?.currentTime ?? 0, player?.duration ?? 0)
    }

    func stop() { player?.stop() }
}

@MainActor @Observable
final class ChatVoicePlayer {
    private var transport: MacVoicePlayback?
    @ObservationIgnored private var load: Task<Void, Never>?
    private(set) var path: String?
    private(set) var messageID: Int?
    private var playing = false
    private(set) var position = 0.0
    private var duration = 0.0
    var speed: Double { VoicePlaybackRate.shared.value }
    var onChange: (() -> Void)?
    var onError: ((String) -> Void)?

    func cycleSpeed() {
        VoicePlaybackRate.shared.cycle()
        if transport != nil { update() }
    }

    func toggle(_ file: String, messageID: Int? = nil) {
        if path != file || self.messageID != messageID {
            stop()
            self.messageID = messageID
            path = file
            transport = MacVoicePlayback(file: file)
        }
        playing.toggle()
        update()
    }

    private func update() {
        load?.cancel()
        guard let transport else { return }
        load = Task { [weak self, speed, playing] in
            do {
                try await transport.setPlaying(playing, rate: Float(speed))
                repeat {
                    let status = await transport.status()
                    guard !Task.isCancelled, let self, self.transport === transport else { return }
                    position = status.position
                    duration = status.duration
                    onChange?()
                    guard playing else { return }
                    guard status.playing else { stop(); return }
                    try await Task.sleep(for: .milliseconds(50))
                } while !Task.isCancelled
            } catch {
                guard !Task.isCancelled, let self, self.transport === transport else { return }
                stop()
                onError?(error.localizedDescription)
            }
        }
    }

    func status(for file: String?, messageID: Int? = nil) -> (playing: Bool, fraction: CGFloat) {
        guard let file, file == path, self.messageID == messageID else { return (false, 0) }
        return (playing, duration > 0 ? position / duration : 0)
    }

    func stop() {
        load?.cancel()
        if let transport { Task { await transport.stop() } }
        transport = nil
        path = nil
        messageID = nil
        playing = false
        duration = 0
        position = 0
        onChange?()
    }

    isolated deinit { load?.cancel() }
}
