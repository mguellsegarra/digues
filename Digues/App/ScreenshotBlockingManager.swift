import Observation
import SwiftUI
import UIKit

/// User-configurable preferences for Screenshot Blocking.
enum ScreenshotBlockingPreference: String, Equatable, CaseIterable, Hashable {
    /// Screenshot blocking is enabled.
    case blockScreenshots
    /// Screenshot blocking is disabled temporarily for ten minutes.
    case doNotBlockScreenshotsForTenMinutes
    /// Screenshot blocking is disabled permanently (the default).
    case doNotBlockScreenshots
}

/// Manages app-wide screenshot blocking, temporary 10-minute pauses, and the blocked-screenshot toast/sheet flow.
@Observable
@MainActor
final class ScreenshotBlockingManager {
    static let shared = ScreenshotBlockingManager()

    enum StoreKeys {
        static let isEnabled = "isScreenshotBlockingEnabled"
        static let pausedAtDate = "doNotBlockScreenshotsTemporarilyDate"
    }

    private struct WeakWindow {
        weak var value: UIWindow?
    }

    private enum ResolvedPreference {
        case blockScreenshots
        case doNotBlockScreenshots
        case doNotBlockScreenshotsTemporarily(remainingInterval: TimeInterval)

        var preference: ScreenshotBlockingPreference {
            switch self {
            case .blockScreenshots: .blockScreenshots
            case .doNotBlockScreenshots: .doNotBlockScreenshots
            case .doNotBlockScreenshotsTemporarily: .doNotBlockScreenshotsForTenMinutes
            }
        }
    }

    private let defaults: UserDefaults
    private let disabledTemporarilyInterval: TimeInterval
    private let dateProvider: () -> Date
    private let applyToWindow: (Bool, UIWindow) -> Void

    private(set) var preference: ScreenshotBlockingPreference = .doNotBlockScreenshots
    private(set) var isBlockingScreenshots = false

    @ObservationIgnored private var started = false
    @ObservationIgnored private var visibleWindows: [WeakWindow] = []
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var reenableTask: Task<Void, Never>?
    @ObservationIgnored private var toastHost: UIViewController?
    @ObservationIgnored private var toastDismissTask: Task<Void, Never>?

    init(
        defaults: UserDefaults = .standard,
        disabledTemporarilyInterval: TimeInterval = 10 * 60,
        dateProvider: @escaping () -> Date = Date.init,
        applyToWindow: @escaping (Bool, UIWindow) -> Void = { ScreenshotBlocking.setBlocksScreenshots($0, of: $1) }
    ) {
        self.defaults = defaults
        self.disabledTemporarilyInterval = disabledTemporarilyInterval
        self.dateProvider = dateProvider
        self.applyToWindow = applyToWindow
        let resolved = resolvePreference()
        preference = resolved.preference
        isBlockingScreenshots = resolved.preference == .blockScreenshots
    }

    isolated deinit {
        reenableTask?.cancel()
        toastDismissTask?.cancel()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Starts tracking windows and listening for app activation and screenshot events.
    func start() {
        guard !started else { return }
        started = true

        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                trackWindow(window)
            }
        }

        reconcileCurrentPreference()

        observers = [
            NotificationCenter.default.addObserver(
                forName: UIWindow.didBecomeVisibleNotification, object: nil, queue: .main
            ) { [weak self] notification in
                guard let window = notification.object as? UIWindow else { return }
                MainActor.assumeIsolated {
                    self?.windowDidBecomeVisible(window)
                }
            },
            NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reconcileCurrentPreference()
                }
            },
            NotificationCenter.default.addObserver(
                forName: UIApplication.userDidTakeScreenshotNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.didTakeScreenshot()
                }
            },
        ]
    }

    func setPreference(_ newPreference: ScreenshotBlockingPreference) {
        switch newPreference {
        case .blockScreenshots:
            defaults.set(true, forKey: StoreKeys.isEnabled)
            defaults.removeObject(forKey: StoreKeys.pausedAtDate)
        case .doNotBlockScreenshots:
            defaults.set(false, forKey: StoreKeys.isEnabled)
            defaults.removeObject(forKey: StoreKeys.pausedAtDate)
        case .doNotBlockScreenshotsForTenMinutes:
            defaults.set(true, forKey: StoreKeys.isEnabled)
            defaults.set(dateProvider(), forKey: StoreKeys.pausedAtDate)
        }
        reconcileCurrentPreference()
    }

    /// Re-evaluates stored preference, schedules or cancels the 10-minute re-enable timer, and updates windows.
    func reconcileCurrentPreference() {
        let resolved = resolvePreference()
        preference = resolved.preference

        let shouldBlock = resolved.preference == .blockScreenshots
        isBlockingScreenshots = shouldBlock
        applyToAllWindows(shouldBlock)

        reenableTask?.cancel()
        reenableTask = nil

        if case .doNotBlockScreenshotsTemporarily(let remainingInterval) = resolved {
            // Add a 1-second cushion so the timer wakeup doesn't race with the date comparison.
            let waitSeconds = remainingInterval + 1.0
            reenableTask = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(waitSeconds))
                } catch {
                    return
                }
                self?.reconcileCurrentPreference()
            }
        }
    }

    private func resolvePreference() -> ResolvedPreference {
        if let pausedAt = defaults.object(forKey: StoreKeys.pausedAtDate) as? Date {
            let remaining = pausedAt.addingTimeInterval(disabledTemporarilyInterval).timeIntervalSince(dateProvider())
            if remaining > 0 {
                return .doNotBlockScreenshotsTemporarily(remainingInterval: remaining)
            }
        }

        if defaults.bool(forKey: StoreKeys.isEnabled) {
            return .blockScreenshots
        }
        return .doNotBlockScreenshots
    }

    private func windowDidBecomeVisible(_ window: UIWindow) {
        trackWindow(window)
        applyToWindow(isBlockingScreenshots, window)
    }

    private func trackWindow(_ window: UIWindow) {
        visibleWindows.removeAll { $0.value == nil }
        if !visibleWindows.contains(where: { $0.value === window }) {
            visibleWindows.append(WeakWindow(value: window))
        }
    }

    private func applyToAllWindows(_ blocks: Bool) {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                trackWindow(window)
            }
        }
        visibleWindows.removeAll { $0.value == nil }
        for entry in visibleWindows {
            if let window = entry.value {
                applyToWindow(blocks, window)
            }
        }
    }

    // MARK: - Screenshot Blocked Toast & Action Sheets

    private func didTakeScreenshot() {
        guard isBlockingScreenshots else { return }
        showScreenshotBlockedToast()
    }

    func showScreenshotBlockedToast() {
        showToast(
            text: String(localized: "Screenshot prevented by “Block Screenshots” setting"),
            symbolName: "lock.fill",
            actionTitle: String(localized: "Options"),
            // Extra long duration, since it can be obscured by the system screenshot thumbnail.
            duration: .seconds(8)
        ) { [weak self] in
            self?.presentOptionsSheet()
        }
    }

    func presentOptionsSheet() {
        guard let presenter = UIApplication.shared.topViewController else { return }
        let sheet = UIAlertController(
            title: String(localized: "Block Screenshots is On"),
            message: String(localized: "Digues blocks you from taking screenshots in the app and App Switcher."),
            preferredStyle: .actionSheet
        )
        sheet.addAction(
            UIAlertAction(title: String(localized: "Turn Off for 10 Minutes"), style: .default) { [weak self] _ in
                self?.setPreference(.doNotBlockScreenshotsForTenMinutes)
                self?.showToast(
                    text: String(localized: "“Block Screenshots” turned off for 10 minutes"),
                    symbolName: "lock.open.fill",
                    duration: .seconds(4)
                )
            }
        )
        sheet.addAction(
            UIAlertAction(title: String(localized: "Turn Off “Block Screenshots”"), style: .destructive) { [weak self] _ in
                self?.presentDisableConfirmationSheet {
                    self?.setPreference(.doNotBlockScreenshots)
                    self?.showToast(
                        text: String(localized: "“Block Screenshots” turned off"),
                        symbolName: "lock.open.fill",
                        duration: .seconds(4)
                    )
                }
            }
        )
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        configurePopover(sheet, in: presenter)
        presenter.present(sheet, animated: true)
    }

    func presentDisableConfirmationSheet(onConfirm: @escaping () -> Void) {
        guard let presenter = UIApplication.shared.topViewController else { return }
        let sheet = UIAlertController(
            title: String(localized: "Allow Screenshots?"),
            message: String(
                localized:
                    "If allowed, screenshots can be taken in Digues and the app will appear in the App Switcher unless hidden separately."
            ),
            preferredStyle: .actionSheet
        )
        sheet.addAction(
            UIAlertAction(title: String(localized: "Allow Screenshots"), style: .destructive) { _ in
                onConfirm()
            }
        )
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        configurePopover(sheet, in: presenter)
        presenter.present(sheet, animated: true)
    }

    private func configurePopover(_ sheet: UIAlertController, in presenter: UIViewController) {
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY - 60, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
    }

    private func showToast(
        text: String,
        symbolName: String,
        actionTitle: String? = nil,
        duration: Duration,
        onAction: (() -> Void)? = nil
    ) {
        dismissToast(animated: false)
        guard let window = UIApplication.shared.activeWindow else { return }

        let view = ScreenshotBlockingToastView(
            text: text,
            symbolName: symbolName,
            actionTitle: actionTitle,
            onAction: { [weak self] in
                self?.dismissToast(animated: true)
                onAction?()
            },
            onDismiss: { [weak self] in
                self?.dismissToast(animated: true)
            }
        )

        let host = UIHostingController(rootView: view)
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.alpha = 0
        host.view.transform = CGAffineTransform(translationX: 0, y: 12)
        window.addSubview(host.view)

        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: window.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            host.view.trailingAnchor.constraint(equalTo: window.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            host.view.bottomAnchor.constraint(equalTo: window.safeAreaLayoutGuide.bottomAnchor, constant: -16),
        ])

        toastHost = host
        UIAccessibility.post(notification: .announcement, argument: text)

        UIView.animate(withDuration: 0.25, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0.5) {
            host.view.alpha = 1
            host.view.transform = .identity
        }

        toastDismissTask = Task { [weak self, weak host] in
            do {
                try await Task.sleep(for: duration)
            } catch {
                return
            }
            guard let self, self.toastHost === host else { return }
            self.dismissToast(animated: true)
        }
    }

    private func dismissToast(animated: Bool) {
        toastDismissTask?.cancel()
        toastDismissTask = nil
        guard let host = toastHost else { return }
        toastHost = nil

        guard animated else {
            host.view.removeFromSuperview()
            return
        }
        UIView.animate(withDuration: 0.2) {
            host.view.alpha = 0
            host.view.transform = CGAffineTransform(translationX: 0, y: 8)
        } completion: { _ in
            host.view.removeFromSuperview()
        }
    }
}

private struct ScreenshotBlockingToastView: View {
    let text: String
    let symbolName: String
    let actionTitle: String?
    let onAction: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbolName)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.primary)
                .accessibilityHidden(true)

            Text(verbatim: text)
                .font(DiguesFont(size: 14, weight: .medium))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            if let actionTitle {
                Button(actionTitle) {
                    DiguesHaptics.tap()
                    onAction()
                }
                .font(DiguesFont(size: 14, weight: .semibold))
                .foregroundStyle(.tint)
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .diguesGlassCard(.panel, cornerRadius: 22)
        .contentShape(Rectangle())
        .onTapGesture {
            onDismiss()
        }
    }
}
