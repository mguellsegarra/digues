import Testing

@testable import Digues

struct LaunchSplashTests {
    @Test(arguments: [false, true])
    func waitsUntilEntranceCompletes(isReady: Bool) {
        let action = LaunchSplashView.nextAction(
            isReady: isReady,
            entranceComplete: false,
            shouldExit: false,
            reduceMotion: false,
            breathing: false
        )
        #expect(action == .wait)
    }

    @Test func exitsWithoutBreathingWhenReadyAtEntranceEnd() {
        let action = LaunchSplashView.nextAction(
            isReady: true,
            entranceComplete: true,
            shouldExit: false,
            reduceMotion: false,
            breathing: false
        )
        #expect(action == .exit)
    }

    @Test func startsBreathingWhenStillLoadingAfterEntrance() {
        let action = LaunchSplashView.nextAction(
            isReady: false,
            entranceComplete: true,
            shouldExit: false,
            reduceMotion: false,
            breathing: false
        )
        #expect(action == .startBreathing)
    }

    @Test func skipsBreathingWhenReduceMotionOrAlreadyBreathing() {
        #expect(
            LaunchSplashView.nextAction(
                isReady: false,
                entranceComplete: true,
                shouldExit: false,
                reduceMotion: true,
                breathing: false
            ) == .wait
        )
        #expect(
            LaunchSplashView.nextAction(
                isReady: false,
                entranceComplete: true,
                shouldExit: false,
                reduceMotion: false,
                breathing: true
            ) == .wait
        )
    }

    @Test(arguments: [false, true])
    func doesNotRestartAfterExitBegins(isReady: Bool) {
        let action = LaunchSplashView.nextAction(
            isReady: isReady,
            entranceComplete: true,
            shouldExit: true,
            reduceMotion: false,
            breathing: false
        )
        #expect(action == .wait)
    }
}
