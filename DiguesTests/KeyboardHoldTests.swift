import Testing
import UIKit

@testable import Digues

@MainActor
struct KeyboardHoldTests {
    private static let screenBounds = CGRect(x: 0, y: 0, width: 393, height: 852)
    private static let shownFrame = CGRect(x: 0, y: 516, width: 393, height: 336)
    private static let tallerFrame = CGRect(x: 0, y: 471, width: 393, height: 381)
    private static let hiddenFrame = CGRect(x: 0, y: 852, width: 393, height: 336)

    @MainActor private final class TestEnv {
        var active = true
        var window: UIWindow?

        init(active: Bool = true, window: UIWindow? = nil) {
            self.active = active
            self.window = window
        }
    }

    private func makeWindow() throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = Self.screenBounds
        return window
    }

    private func post(_ name: Notification.Name, frame: CGRect? = nil, on center: NotificationCenter) {
        let info: [AnyHashable: Any]? = frame.map { [UIResponder.keyboardFrameEndUserInfoKey: $0] }
        center.post(name: name, object: nil, userInfo: info)
    }

    @Test func keyboardShowWhileInactiveUpdatesPresented() throws {
        let center = NotificationCenter()
        let env = TestEnv(active: true, window: try makeWindow())
        let hold = KeyboardHold(center: center, isActive: { env.active }, window: { env.window })

        post(UIResponder.keyboardWillChangeFrameNotification, frame: Self.hiddenFrame, on: center)
        #expect(!hold.isPresented)

        env.active = false
        post(UIResponder.keyboardWillChangeFrameNotification, frame: Self.shownFrame, on: center)
        #expect(hold.isPresented)
    }

    @Test func keyboardShowDroppedWhileWindowNilReconcilesOnActivation() throws {
        let center = NotificationCenter()
        let window = try makeWindow()
        let env = TestEnv(active: false, window: nil)
        let hold = KeyboardHold(center: center, isActive: { env.active }, window: { env.window })

        post(UIResponder.keyboardWillChangeFrameNotification, frame: Self.shownFrame, on: center)
        #expect(!hold.isPresented)

        env.window = window
        env.active = true
        post(UIApplication.didBecomeActiveNotification, on: center)
        #expect(hold.isPresented)
    }

    @Test func keyboardHideWhileInactivePreservesHoldAndTallerReturnUpdatesHeldRoom() throws {
        let center = NotificationCenter()
        let window = try makeWindow()
        let env = TestEnv(active: true, window: window)
        let hold = KeyboardHold(center: center, isActive: { env.active }, window: { env.window })

        post(UIResponder.keyboardWillChangeFrameNotification, frame: Self.shownFrame, on: center)
        #expect(hold.isPresented)

        post(UIApplication.willResignActiveNotification, on: center)
        let savedHeld = hold.held
        #expect(savedHeld == Self.shownFrame.height - window.safeAreaInsets.bottom)

        env.active = false
        post(UIResponder.keyboardWillChangeFrameNotification, frame: Self.hiddenFrame, on: center)
        #expect(hold.held == savedHeld)
        #expect(hold.isPresented)

        post(UIResponder.keyboardWillChangeFrameNotification, frame: Self.tallerFrame, on: center)
        #expect(hold.held == Self.tallerFrame.height - window.safeAreaInsets.bottom)
        #expect(hold.isPresented)

        env.active = true
        post(UIResponder.keyboardDidShowNotification, frame: Self.tallerFrame, on: center)
        #expect(hold.held == nil)
        #expect(hold.isPresented)
    }

    @Test func mirrorHideWhileInactiveWithoutHoldReconcilesOnActivation() throws {
        let center = NotificationCenter()
        let env = TestEnv(active: true, window: try makeWindow())
        let hold = KeyboardHold(center: center, isActive: { env.active }, window: { env.window })

        post(UIResponder.keyboardWillChangeFrameNotification, frame: Self.shownFrame, on: center)
        #expect(hold.isPresented)

        env.active = false
        post(UIResponder.keyboardWillChangeFrameNotification, frame: Self.hiddenFrame, on: center)
        #expect(hold.isPresented)

        env.active = true
        post(UIApplication.didBecomeActiveNotification, on: center)
        #expect(!hold.isPresented)
    }

    @Test func holdReleasesAndClearsPresentedWhenKeyboardDoesNotReturn() async throws {
        let center = NotificationCenter()
        let env = TestEnv(active: true, window: try makeWindow())
        let (sleepStarted, markSleepStarted) = AsyncStream.makeStream(of: Void.self)
        let (releaseSleep, triggerReleaseSleep) = AsyncStream.makeStream(of: Void.self)
        let hold = KeyboardHold(
            center: center, isActive: { env.active }, window: { env.window },
            sleep: { _ in
                markSleepStarted.yield()
                for await _ in releaseSleep { break }
            })

        post(UIResponder.keyboardWillChangeFrameNotification, frame: Self.shownFrame, on: center)
        post(UIApplication.willResignActiveNotification, on: center)
        env.active = false
        post(UIResponder.keyboardWillChangeFrameNotification, frame: Self.hiddenFrame, on: center)
        env.active = true
        post(UIApplication.didBecomeActiveNotification, on: center)
        #expect(hold.held != nil)

        for await _ in sleepStarted { break }
        triggerReleaseSleep.yield()
        triggerReleaseSleep.finish()
        await Task.yield()
        await Task.yield()
        #expect(hold.held == nil)
        #expect(!hold.isPresented)
    }

    @Test func emptyFrameDoesNotMarkKeyboardPresented() throws {
        let center = NotificationCenter()
        let window = try makeWindow()
        let hold = KeyboardHold(center: center, isActive: { true }, window: { window })

        post(UIResponder.keyboardWillChangeFrameNotification, frame: .zero, on: center)
        #expect(!hold.isPresented)
    }

    @Test(arguments: [
        (true, CGFloat(0), CGFloat(12), CGFloat(8)),
        (true, CGFloat(21), CGFloat(12), CGFloat(8)),
        (true, CGFloat(34), CGFloat(12), CGFloat(8)),
        (false, CGFloat(0), CGFloat(12), CGFloat(8)),
        (false, CGFloat(21), CGFloat(12), CGFloat(-10)),
        (false, CGFloat(34), CGFloat(12), CGFloat(-10)),
    ])
    func composerInsetsMatchKeyboardState(
        keyboardPresented: Bool, safeBottom: CGFloat, expectedHorizontal: CGFloat, expectedBottom: CGFloat
    ) {
        let insets = DiguesMetrics.Composer.insets(keyboardPresented: keyboardPresented, safeBottom: safeBottom)
        #expect(insets.horizontal == expectedHorizontal)
        #expect(insets.bottom == expectedBottom)
    }

    @Test func composerSendSlotMatchesOuterMicRoom() {
        #expect(ComposerBar.sendSlotWidth == DiguesMetrics.Composer.buttonSize + DiguesMetrics.Composer.elementGap)
    }
}
