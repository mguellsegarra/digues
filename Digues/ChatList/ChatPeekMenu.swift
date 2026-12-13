// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE

import UIKit

/// Pure geometry matching upstream `ContextControllerExtractedPresentationNode.swift`:
/// preview width = `min(W - 24, 400)`, height <= 460, centered horizontally, corner radius 30;
/// action card right-aligned 6 pt inside the preview's trailing edge, 7 pt below.
enum ChatPeekLayout {
    struct Result: Equatable {
        let previewFrame: CGRect
        let menuFrame: CGRect
    }

    nonisolated static let horizontalInset: CGFloat = 12
    nonisolated static let maxPreviewWidth: CGFloat = 400
    nonisolated static let maxPreviewHeight: CGFloat = 460
    nonisolated static let previewCornerRadius: CGFloat = 30
    nonisolated static let contentActionsSpacing: CGFloat = 7
    nonisolated static let actionsEdgeInset: CGFloat = 12
    nonisolated static let actionsSideInset: CGFloat = 6

    nonisolated static func compute(
        containerSize: CGSize,
        safeArea: UIEdgeInsets,
        menuSize: CGSize,
        preferredPreviewHeight: CGFloat? = nil
    ) -> Result {
        let topInset = safeArea.top + 8
        let bottomInset = max(safeArea.bottom, 12) + 8
        let availableHeight = max(120, containerSize.height - topInset - bottomInset)
        let previewWidth = min(max(120, containerSize.width - horizontalInset * 2), maxPreviewWidth)
        let maxHeightForMenu = max(120, availableHeight - contentActionsSpacing - menuSize.height)
        let targetPreviewHeight = min(preferredPreviewHeight ?? maxPreviewHeight, maxPreviewHeight, maxHeightForMenu)

        let previewX = floor((containerSize.width - previewWidth) / 2)
        // Center the preview + menu stack vertically while keeping both inside safe bounds.
        let totalHeight = targetPreviewHeight + contentActionsSpacing + menuSize.height
        let centeredTop = floor(topInset + (availableHeight - totalHeight) / 2)
        let previewY = max(topInset, min(centeredTop, containerSize.height - bottomInset - totalHeight))
        let previewFrame = CGRect(x: previewX, y: previewY, width: previewWidth, height: targetPreviewHeight)

        let rawMenuX = previewFrame.maxX - actionsSideInset - menuSize.width - 1
        let menuX = max(actionsEdgeInset, min(rawMenuX, containerSize.width - actionsEdgeInset - menuSize.width))
        let menuY = previewFrame.maxY + contentActionsSpacing
        let menuFrame = CGRect(x: menuX, y: menuY, width: menuSize.width, height: menuSize.height)

        return Result(previewFrame: previewFrame, menuFrame: menuFrame)
    }
}

/// Full-screen context preview + action menu for chat list rows, contained in the root view controller so the
/// blur backdrop covers status bar, navigation bar and tab bar.
final class ChatPeekMenu: UIViewController {
    private let previewController: UIViewController
    private let preferredPreviewHeight: CGFloat?
    private let sourceFrame: () -> CGRect
    private let onWillAnimateIn: () -> Void
    private let onCommit: () -> Void
    private let onDismiss: () -> Void

    private let backdrop = ContextBackdropView()
    private let previewContainer = UIView()
    private let actionCard = ContextActionCard()

    private(set) weak var host: UIViewController?
    private var didAnimateIn = false
    private var readyFallbackTask: Task<Void, Never>?
    private var closing = false
    private var pressOrigin: CGPoint = .zero
    private var scrubbing = false

    var isShown: Bool { host != nil }

    init(
        preview: UIViewController,
        menu: UIMenu,
        preferredPreviewHeight: CGFloat? = nil,
        sourceFrame: @escaping () -> CGRect,
        onWillAnimateIn: @escaping () -> Void = {},
        onCommit: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.previewController = preview
        self.preferredPreviewHeight = preferredPreviewHeight
        self.sourceFrame = sourceFrame
        self.onWillAnimateIn = onWillAnimateIn
        self.onCommit = onCommit
        self.onDismiss = onDismiss
        super.init(nibName: nil, bundle: nil)
        actionCard.configure(with: menu)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.accessibilityViewIsModal = true

        backdrop.onTap = { [weak self] in self?.close() }
        view.addSubview(backdrop)

        previewContainer.layer.cornerRadius = ChatPeekLayout.previewCornerRadius
        previewContainer.layer.cornerCurve = .continuous
        previewContainer.clipsToBounds = true
        previewContainer.alpha = 0
        let tapPreview = UITapGestureRecognizer(target: self, action: #selector(handlePreviewTap))
        previewContainer.addGestureRecognizer(tapPreview)
        view.addSubview(previewContainer)

        addChild(previewController)
        previewController.view.isUserInteractionEnabled = false
        previewContainer.addSubview(previewController.view)
        previewController.view.frame = previewContainer.bounds
        previewController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        previewController.didMove(toParent: self)

        actionCard.alpha = 0
        actionCard.onAction = { [weak self] handler in
            self?.close(then: handler)
        }
        actionCard.onLayoutChange = { [weak self] in
            self?.view.setNeedsLayout()
            self?.view.layoutIfNeeded()
        }
        view.addSubview(actionCard)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        backdrop.frame = view.bounds
        guard !closing, view.bounds.width > 0, view.bounds.height > 0 else { return }
        let safe = view.safeAreaInsets
        let maxMenuHeight = max(120, view.bounds.height - safe.top - safe.bottom - 240)
        let menuSize = actionCard.preferredSize(maxWidth: view.bounds.width - 24, maxHeight: maxMenuHeight)
        let layout = ChatPeekLayout.compute(
            containerSize: view.bounds.size,
            safeArea: safe,
            menuSize: menuSize,
            preferredPreviewHeight: preferredPreviewHeight
        )
        place(previewContainer, layout.previewFrame)
        place(actionCard, layout.menuFrame)
    }

    private func place(_ target: UIView, _ rect: CGRect) {
        target.bounds = CGRect(origin: .zero, size: rect.size)
        target.center = CGPoint(x: rect.midX, y: rect.midY)
    }

    private static var reducesMotion: Bool {
        UIAccessibility.isReduceMotionEnabled || !PowerSaving.shared.allows(.interfaceEffects)
    }

    /// Presents contained in the root view controller, waiting briefly for `markPreviewReady()` so frame 1 is never empty.
    func show(over presenter: UIViewController, pressOrigin: CGPoint, waitForReady: Bool) {
        var root = presenter
        while let parent = root.parent { root = parent }
        host = root
        self.pressOrigin = pressOrigin
        scrubbing = false

        root.addChild(self)
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.frame = root.view.bounds
        root.view.addSubview(view)
        didMove(toParent: root)
        view.layoutIfNeeded()

        if waitForReady {
            readyFallbackTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                self?.animateInIfNeeded()
            }
        } else {
            animateInIfNeeded()
        }
    }

    func markPreviewReady() {
        readyFallbackTask?.cancel()
        readyFallbackTask = nil
        animateInIfNeeded()
    }

    private func animateInIfNeeded() {
        guard !didAnimateIn, !closing, isShown else { return }
        didAnimateIn = true
        readyFallbackTask?.cancel()
        readyFallbackTask = nil
        onWillAnimateIn()
        view.layoutIfNeeded()

        backdrop.setVisible(true, animated: true, duration: 0.2)

        if Self.reducesMotion {
            UIView.animate(withDuration: 0.15) {
                self.previewContainer.alpha = 1
                self.actionCard.alpha = 1
            }
        } else {
            let source = view.convert(sourceFrame(), from: view.window)
            let yOffset = source.midY - previewContainer.center.y

            previewContainer.alpha = 1
            previewContainer.layer.animateContextSpring(
                from: 0.01 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.42, damping: 104)
            previewContainer.layer.animateContextSpring(
                from: yOffset as NSNumber, to: 0.0 as NSNumber, keyPath: "position.y", duration: 0.42, damping: 104,
                additive: true)
            let previewAlpha = CABasicAnimation(keyPath: "opacity")
            previewAlpha.fromValue = 0
            previewAlpha.toValue = 1
            previewAlpha.duration = 0.15
            previewContainer.layer.add(previewAlpha, forKey: "opacity")

            let menuYOffset = source.midY - actionCard.center.y
            actionCard.alpha = 1
            actionCard.layer.animateContextSpring(
                from: 0.01 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.42, damping: 104)
            actionCard.layer.animateContextSpring(
                from: menuYOffset as NSNumber, to: 0.0 as NSNumber, keyPath: "position.y", duration: 0.42, damping: 104,
                additive: true)
            let menuAlpha = CABasicAnimation(keyPath: "opacity")
            menuAlpha.fromValue = 0
            menuAlpha.toValue = 1
            menuAlpha.duration = 0.05
            actionCard.layer.add(menuAlpha, forKey: "opacity")
        }

        UIAccessibility.post(notification: .screenChanged, argument: previewContainer)
    }

    func track(_ pointInWindow: CGPoint, state: UIGestureRecognizer.State) {
        guard isViewLoaded, !closing else { return }
        if hypot(pointInWindow.x - pressOrigin.x, pointInWindow.y - pressOrigin.y) > 8 {
            scrubbing = true
        }
        guard scrubbing else { return }
        let pointInCard = actionCard.convert(pointInWindow, from: view.window)
        actionCard.track(pointInCard, state: state)
    }

    @objc private func handlePreviewTap() {
        close(then: onCommit)
    }

    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }

    func close(then action: (() -> Void)? = nil) {
        guard !closing else { return }
        closing = true
        readyFallbackTask?.cancel()
        readyFallbackTask = nil
        view.isUserInteractionEnabled = false

        let duration: TimeInterval = 0.2
        backdrop.setVisible(false, animated: true, duration: duration)

        if Self.reducesMotion {
            UIView.animate(withDuration: duration, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
                self.previewContainer.alpha = 0
                self.actionCard.alpha = 0
            } completion: { _ in
                self.finishDismissal(then: action)
            }
        } else {
            let source = view.convert(sourceFrame(), from: view.window)
            let previewShift = CGAffineTransform(translationX: 0, y: source.midY - previewContainer.center.y)
                .scaledBy(x: 0.01, y: 0.01)
            let menuShift = CGAffineTransform(translationX: 0, y: source.midY - actionCard.center.y)
                .scaledBy(x: 0.01, y: 0.01)
            UIView.animate(withDuration: duration, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
                self.previewContainer.transform = previewShift
                self.actionCard.transform = menuShift
            } completion: { _ in
                self.finishDismissal(then: action)
            }
            UIView.animate(withDuration: duration * 0.8, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
                self.previewContainer.alpha = 0
                self.actionCard.alpha = 0
            }
        }
    }

    private func finishDismissal(then action: (() -> Void)?) {
        guard isShown else { return }
        host = nil
        let contained = parent != nil
        if contained { willMove(toParent: nil) }
        view.removeFromSuperview()
        if contained { removeFromParent() }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
        onDismiss()
        action?()
    }
}
