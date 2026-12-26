import Chatmail
import Foundation
import Testing

@testable import Digues

@MainActor
struct HapticsTests {
    @Test func enabledDefaultsToTrueAndRespectsStoredPreference() throws {
        let suiteName = "HapticsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(DiguesHaptics.isEnabled(in: defaults))

        defaults.set(false, forKey: DiguesHaptics.enabledKey)
        #expect(!DiguesHaptics.isEnabled(in: defaults))

        defaults.set(true, forKey: DiguesHaptics.enabledKey)
        #expect(DiguesHaptics.isEnabled(in: defaults))
    }

    @Test func throttleGateLimitsBurstsForIncomingAndErrors() {
        var gate = DiguesHaptics.ThrottleGate(minimumInterval: .seconds(1))
        let t0 = ContinuousClock.now

        let first = gate.shouldFire(now: t0)
        #expect(first)
        let burst = gate.shouldFire(now: t0.advanced(by: .milliseconds(500)))
        #expect(!burst)
        let afterWindow = gate.shouldFire(now: t0.advanced(by: .milliseconds(1000)))
        #expect(afterWindow)
    }

    @Test func scrubberEdgeDetentFiresOnceWhenReachingEndpoints() {
        var detent = DiguesHaptics.ScrubberEdgeDetent()

        detent.reset(progress: 0)
        let stayAtStart = detent.shouldFire(progress: 0)
        #expect(!stayAtStart)
        let middle = detent.shouldFire(progress: 0.5)
        #expect(!middle)
        let hitEnd = detent.shouldFire(progress: 1)
        #expect(hitEnd)
        let stayAtEnd = detent.shouldFire(progress: 1)
        #expect(!stayAtEnd)
        let leaveEnd = detent.shouldFire(progress: 0.8)
        #expect(!leaveEnd)
        let hitStart = detent.shouldFire(progress: 0)
        #expect(hitStart)
    }

    struct ChatEventCase: Sendable {
        let kind: CoreEvent.Kind
        let isCurrentChat: Bool
        let isVisible: Bool
        let isChatLoaded: Bool
        let isMuted: Bool
        let isRecording: Bool
        let expected: DiguesHaptics.ChatEventFeedback?
    }

    @Test(arguments: [
        ChatEventCase(
            kind: .incomingMsg, isCurrentChat: true, isVisible: true, isChatLoaded: true, isMuted: false,
            isRecording: false, expected: .incoming),
        ChatEventCase(
            kind: .incomingMsg, isCurrentChat: false, isVisible: true, isChatLoaded: true, isMuted: false,
            isRecording: false, expected: nil),
        ChatEventCase(
            kind: .incomingMsg, isCurrentChat: true, isVisible: false, isChatLoaded: true, isMuted: false,
            isRecording: false, expected: nil),
        ChatEventCase(
            kind: .incomingMsg, isCurrentChat: true, isVisible: true, isChatLoaded: false, isMuted: false,
            isRecording: false, expected: nil),
        ChatEventCase(
            kind: .incomingMsg, isCurrentChat: true, isVisible: true, isChatLoaded: true, isMuted: true,
            isRecording: false, expected: nil),
        ChatEventCase(
            kind: .incomingMsg, isCurrentChat: true, isVisible: true, isChatLoaded: true, isMuted: false,
            isRecording: true, expected: nil),
        ChatEventCase(
            kind: .msgFailed, isCurrentChat: true, isVisible: true, isChatLoaded: true, isMuted: true,
            isRecording: false, expected: .error),
        ChatEventCase(
            kind: .msgFailed, isCurrentChat: false, isVisible: true, isChatLoaded: true, isMuted: false,
            isRecording: false, expected: nil),
        ChatEventCase(
            kind: .msgsChanged, isCurrentChat: true, isVisible: true, isChatLoaded: true, isMuted: false,
            isRecording: false, expected: nil),
    ])
    func chatEventFeedbackResolvesExpectedHaptic(_ c: ChatEventCase) {
        let actual = DiguesHaptics.chatEventFeedback(
            kind: c.kind, isCurrentChat: c.isCurrentChat, isVisible: c.isVisible,
            isChatLoaded: c.isChatLoaded, isMuted: c.isMuted, isRecording: c.isRecording)
        #expect(actual == c.expected)
    }
}
