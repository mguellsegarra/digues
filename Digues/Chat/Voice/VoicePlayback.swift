import AVFAudio
import Chatmail
import Observation
import UIKit

/// One transport is shared by chat bubbles and the composer's unsent preview.
@MainActor @Observable
final class VoicePlayback {
    static let shared = VoicePlayback()
    private(set) var url: URL?
    private(set) var messageID: Int?
    private(set) var sender: String?
    private(set) var position = 0.0
    private(set) var duration = 0.0
    private(set) var playing = false
    private(set) var recording = false
    /// Voice messages and read-aloud share it, and it stays for the next launch.
    private(set) var speed =
        VoicePlayback.speeds.contains(UserDefaults.standard.double(forKey: "playbackSpeed"))
        ? UserDefaults.standard.double(forKey: "playbackSpeed") : 1
    private var player: AVAudioPlayer?
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var proximityObserver: NSObjectProtocol?

    nonisolated static let speeds = [1.0, 1.5, 2.0]

    nonisolated static func next(after speed: Double) -> Double {
        speeds.first { $0 > speed } ?? speeds[0]
    }

    func cycleSpeed() {
        speed = Self.next(after: speed)
        UserDefaults.standard.set(speed, forKey: "playbackSpeed")
        player?.rate = Float(speed)
        MessageSpeech.shared.speedChanged()
    }

    func beginRecording() {
        stop()
        MessageSpeech.shared.stop()
        recording = true
    }

    func endRecording() {
        recording = false
    }

    func stop() {
        clock?.cancel()
        player?.stop()
        setEarMode(false)
        if playing { deactivate() }
        player = nil
        url = nil
        messageID = nil
        sender = nil
        position = 0
        duration = 0
        playing = false
    }

    func toggle(_ file: URL, messageID: Int?, sender: String? = nil) throws {
        guard !recording else { return }
        try select(file, messageID: messageID, sender: sender)
        guard let player else { return }
        if playing {
            player.pause()
            position = player.currentTime
            playing = false
            clock?.cancel()
            setEarMode(false)
            deactivate()
            return
        }
        MessageSpeech.shared.stop()
        setEarMode(true)
        do {
            try applyRoute()
            try AVAudioSession.sharedInstance().setActive(true)
            guard player.play() else { throw CocoaError(.fileReadUnknown) }
        } catch {
            setEarMode(false)
            deactivate()
            throw error
        }
        playing = true
        clock = Task { [weak self] in
            while !Task.isCancelled, let self {
                position = player.currentTime
                if !player.isPlaying {
                    stop()
                    break
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    func seek(_ fraction: Double, in file: URL, messageID: Int?, sender: String? = nil) throws {
        guard !recording else { return }
        try select(file, messageID: messageID, sender: sender)
        position = min(1, max(0, fraction)) * duration
        player?.currentTime = position
    }

    private func select(_ file: URL, messageID: Int?, sender: String?) throws {
        guard url != file || self.messageID != messageID else { return }
        stop()
        MessageSpeech.shared.stop()
        let opened = try AVAudioPlayer(contentsOf: file)
        opened.enableRate = true
        opened.rate = Float(speed)
        player = opened
        duration = opened.duration
        url = file
        self.messageID = messageID
        self.sender = sender
    }

    /// Raise to listen (upstream deltachat-ios #3267): while playing, the proximity sensor blanks the
    /// screen at the ear and the audio moves to the receiver, like a phone call.
    private func setEarMode(_ on: Bool) {
        guard on != (proximityObserver != nil) else { return }
        UIDevice.current.isProximityMonitoringEnabled = on
        if on {
            proximityObserver = NotificationCenter.default.addObserver(
                forName: UIDevice.proximityStateDidChangeNotification, object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    let playback = VoicePlayback.shared
                    try? playback.applyRoute()
                    // Switching category can pause the player.
                    if playback.playing, let player = playback.player, !player.isPlaying { player.play() }
                }
            }
        } else if let proximityObserver {
            NotificationCenter.default.removeObserver(proximityObserver)
            self.proximityObserver = nil
        }
    }

    /// The receiver only when the phone is at the ear and nothing external (headphones, Bluetooth) is connected.
    private func applyRoute() throws {
        let session = AVAudioSession.sharedInstance()
        let builtIn = session.currentRoute.outputs.allSatisfy {
            $0.portType == .builtInSpeaker || $0.portType == .builtInReceiver
        }
        if proximityObserver != nil && UIDevice.current.proximityState && builtIn {
            // .playAndRecord defaults to the receiver; no mic is opened without an input node.
            try session.setCategory(.playAndRecord, mode: .default)
        } else {
            try session.setCategory(.playback, mode: .spokenAudio)
        }
    }

    private func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

extension ChatMessage {
    var voiceSenderName: String { isOutgoing ? String(localized: "You") : sender.displayName }
}
