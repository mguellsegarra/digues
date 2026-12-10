import Foundation
import Observation

@MainActor @Observable
final class VoicePlaybackRate {
    static let shared = VoicePlaybackRate()
    nonisolated private static let speeds = [1.0, 1.5, 2.0]
    private(set) var value: Double

    private init() {
        let saved = UserDefaults.standard.double(forKey: "playbackSpeed")
        value = Self.speeds.contains(saved) ? saved : 1
    }

    nonisolated static func next(after speed: Double) -> Double { speeds.first { $0 > speed } ?? speeds[0] }

    func cycle() {
        value = Self.next(after: value)
        UserDefaults.standard.set(value, forKey: "playbackSpeed")
    }
}
