import AVFAudio

@MainActor
final class ChatVoicePlayer {
    private var player: AVAudioPlayer?
    private var load: Task<Void, Never>?
    private(set) var path: String?
    var onChange: (() -> Void)?

    func toggle(_ file: String) {
        if path == file, let player {
            if player.isPlaying { player.pause(); load?.cancel() } else if player.play() { track() }
            onChange?()
            return
        }
        stop()
        path = file
        load = Task { [weak self] in
            let player = try? await Self.open(file)
            guard !Task.isCancelled, let self, self.path == file else { return }
            self.player = player
            if player?.play() == true { self.track() } else { self.stop() }
        }
    }

    @concurrent private static func open(_ file: String) async throws -> sending AVAudioPlayer {
        try AVAudioPlayer(contentsOf: URL(fileURLWithPath: file))
    }

    private func track() {
        load?.cancel()
        load = Task { [weak self] in
            while !Task.isCancelled, let self, let player, player.isPlaying {
                onChange?()
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            }
            if !Task.isCancelled { self?.stop() }
        }
    }

    func status(for file: String?) -> (playing: Bool, fraction: CGFloat) {
        guard let file, file == path, let player, player.duration > 0 else { return (false, 0) }
        return (player.isPlaying, player.currentTime / player.duration)
    }

    func stop() {
        load?.cancel()
        player?.stop()
        player = nil
        path = nil
        onChange?()
    }

    isolated deinit { load?.cancel(); player?.stop() }
}
