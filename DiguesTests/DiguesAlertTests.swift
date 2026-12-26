import Testing

@testable import Digues

@Suite("DiguesAlert arrangement", .serialized)
struct DiguesAlertTests {
    @Test("Two short automatic actions sit side by side")
    func twoShortAutomaticActionsSitHorizontally() {
        let arrangement = DiguesAlertArrangement.resolve(layout: .automatic, actionCount: 2, fitsHalfWidth: true)
        #expect(arrangement == .horizontal)
    }

    @Test("Two overflowing automatic actions stack reversed so primary sits on top")
    func twoOverflowingAutomaticActionsStackReversed() {
        let arrangement = DiguesAlertArrangement.resolve(layout: .automatic, actionCount: 2, fitsHalfWidth: false)
        #expect(arrangement == .vertical(reversed: true))
    }

    @Test(
        "Explicit vertical layout or three actions stack in order",
        arguments: [(DiguesAlertLayout.vertical, 2, true), (.automatic, 3, true), (.automatic, 1, true)])
    func verticalOrNonPairActionsStackInOrder(layout: DiguesAlertLayout, count: Int, fits: Bool) {
        let arrangement = DiguesAlertArrangement.resolve(layout: layout, actionCount: count, fitsHalfWidth: fits)
        #expect(arrangement == .vertical(reversed: false))
    }

    @MainActor
    @Test("Action tap dismisses then runs action without firing onCancel")
    func actionTapRunsDismissThenActionWithoutCancel() async throws {
        let presenter = DiguesAlertPresenter()
        let prompt = SpoilerPromptState()
        let confirmTask = Task { await prompt.confirmSendWarning() }
        await Task.yield()
        #expect(prompt.showsSendWarning)

        var events: [String] = []
        let sendAction = DiguesAlertAction("Send", style: .default) {
            events.append("action")
            prompt.resolveSendWarning(true)
        }
        let model = DiguesAlertModel(title: "Test", message: "Body", layout: .automatic, actions: [sendAction])
        await KeyWindowTestLock.withLock {
            presenter.present(
                model, theme: .classic, colorScheme: .light,
                onDismiss: {
                    events.append("dismiss")
                    prompt.showsSendWarning = false
                },
                onCancel: {
                    events.append("cancel")
                    prompt.resolveSendWarning(false)
                })
        }

        presenter.finish(action: sendAction.handler)
        let confirmed = await confirmTask.value
        #expect(confirmed)
        #expect(!prompt.showsSendWarning)
        #expect(events == ["dismiss", "action"])
    }

    @MainActor
    @Test("Backdrop or Escape dismissal runs dismiss then onCancel")
    func backdropDismissRunsDismissThenCancel() async throws {
        let presenter = DiguesAlertPresenter()
        let prompt = SpoilerPromptState()
        let confirmTask = Task { await prompt.confirmSendWarning() }
        await Task.yield()

        var events: [String] = []
        let model = DiguesAlertModel(title: "Test", message: "Body", layout: .automatic, actions: [.cancel()])
        await KeyWindowTestLock.withLock {
            presenter.present(
                model, theme: .classic, colorScheme: .light,
                onDismiss: {
                    events.append("dismiss")
                    prompt.showsSendWarning = false
                },
                onCancel: {
                    events.append("cancel")
                    prompt.resolveSendWarning(false)
                })
        }

        presenter.finish(action: nil)
        let confirmed = await confirmTask.value
        #expect(!confirmed)
        #expect(!prompt.showsSendWarning)
        #expect(events == ["dismiss", "cancel"])
    }

    @MainActor
    @Test("Immediate dismissal cancels pending confirmation")
    func immediateDismissCancelsConfirmation() async throws {
        let presenter = DiguesAlertPresenter()
        let prompt = SpoilerPromptState()
        let confirmTask = Task { await prompt.confirmSendWarning() }
        await Task.yield()

        var events: [String] = []
        let model = DiguesAlertModel(title: "Test", message: "Body", layout: .automatic, actions: [.cancel()])
        await KeyWindowTestLock.withLock {
            presenter.present(
                model, theme: .classic, colorScheme: .light,
                onDismiss: {
                    events.append("dismiss")
                    prompt.showsSendWarning = false
                },
                onCancel: {
                    events.append("cancel")
                    prompt.resolveSendWarning(false)
                })
        }

        presenter.dismissImmediately()
        let confirmed = await confirmTask.value
        #expect(!confirmed)
        #expect(!prompt.showsSendWarning)
        #expect(events == ["dismiss", "cancel"])
    }
}
