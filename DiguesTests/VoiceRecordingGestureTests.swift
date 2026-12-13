import CoreGraphics
import Testing

@testable import Digues

@MainActor
struct VoiceRecordingGestureTests {
    @Test(
        arguments: [
            (CGSize(width: -158, height: -175), nil, .lock),
            (CGSize(width: -175, height: -158), nil, .cancel),
            (CGSize(width: -140, height: -120), nil, nil),
            (CGSize(width: -140, height: -120), .zero, .cancel),
            (CGSize(width: -150, height: -110), nil, nil),
            (CGSize(width: -100, height: -80), nil, nil),
            (CGSize(width: -101, height: -80), CGPoint.zero, .cancel),
            (CGSize(width: -30, height: -60), nil, nil),
            (CGSize(width: -30, height: -61), .zero, .lock),
            (CGSize(width: -95, height: -64), .zero, nil),
            (CGSize(width: -22, height: -36), CGPoint(x: -50, y: -640), .lock),
            (CGSize(width: -22, height: -36), CGPoint(x: -450, y: -640), .lock),
            (CGSize(width: -36, height: -22), CGPoint(x: -640, y: -450), .cancel),
            (CGSize(width: -151, height: 0), nil, .cancel),
            (CGSize(width: 0, height: -111), nil, .lock),
            (CGSize(width: -75, height: -75), .zero, .lock),
            (CGSize(width: -100, height: -60), .zero, nil),
            (.zero, .zero, nil),
        ] as [(CGSize, CGPoint?, VoiceRecording.Gesture?)])
    func recordingResolvesTravelAndReleaseSeparately(
        distance: CGSize, releaseVelocity: CGPoint?, expected: VoiceRecording.Gesture?
    ) {
        #expect(VoiceRecording.Gesture.action(distance: distance, releaseVelocity: releaseVelocity) == expected)
    }

    @Test(arguments: [VoiceRecording.Purpose.voiceNote, .dictation])
    func upwardSwipeWhileTheMicrophoneOpensSurvivesLiftAndTouchCancellation(purpose: VoiceRecording.Purpose) {
        let recording = VoiceRecording()
        defer { recording.discard() }
        recording.press(purpose: purpose)
        recording.move(CGSize(width: -10, height: -111))
        #expect(!recording.lift(distance: .zero, velocity: .zero))
        recording.cancelTouch()
        #expect(recording.phase == .arming)
        #expect(recording.purpose == purpose)
    }

    @Test(arguments: [
        (VoiceRecording.Purpose.voiceNote, CGSize.zero),
        (VoiceRecording.Purpose.voiceNote, CGSize(width: -120, height: -20)),
        (VoiceRecording.Purpose.dictation, CGSize.zero),
        (VoiceRecording.Purpose.dictation, CGSize(width: -120, height: -20)),
    ])
    func earlyTapOrCancelReturnsToIdle(purpose: VoiceRecording.Purpose, distance: CGSize) {
        let recording = VoiceRecording()
        recording.press(purpose: purpose)
        recording.move(distance)
        #expect(!recording.lift(distance: distance, velocity: .zero))
        #expect(recording.phase == .idle)
        #expect(recording.slide == .zero)
    }
}
