import SwiftUI
import UIKit

/// Button role inside a `DiguesAlert` card.
enum DiguesAlertActionStyle: Sendable {
    case generic
    case `default`
    case destructive
    case defaultDestructive
}

/// Action layout inside a `DiguesAlert` card.
enum DiguesAlertLayout: Sendable {
    /// Two short actions sit side by side; longer labels or 3+ actions stack vertically.
    case automatic
    /// Always stack actions vertically.
    case vertical
}

/// Resolved button arrangement inside a `DiguesAlert` card.
enum DiguesAlertArrangement: Equatable {
    case horizontal
    case vertical(reversed: Bool)

    static func resolve(
        layout: DiguesAlertLayout,
        actionCount: Int,
        fitsHalfWidth: Bool
    ) -> DiguesAlertArrangement {
        guard layout == .automatic, actionCount == 2 else {
            return .vertical(reversed: false)
        }
        return fitsHalfWidth ? .horizontal : .vertical(reversed: true)
    }
}

/// One pill button in a `DiguesAlert` card.
@MainActor
struct DiguesAlertAction: Identifiable {
    let id: String
    let title: String
    let style: DiguesAlertActionStyle
    let handler: () -> Void

    init(
        _ title: LocalizedStringResource,
        style: DiguesAlertActionStyle = .generic,
        id: String? = nil,
        action: @escaping () -> Void = {}
    ) {
        let resolved = String(localized: title)
        self.id = id ?? "\(resolved)-\(style)"
        self.title = resolved
        self.style = style
        self.handler = action
    }

    init(
        verbatim title: String,
        style: DiguesAlertActionStyle = .generic,
        action: @escaping () -> Void = {}
    ) {
        self.id = "\(title)-\(style)"
        self.title = title
        self.style = style
        self.handler = action
    }

    static func cancel() -> DiguesAlertAction {
        DiguesAlertAction("Cancel", style: .generic, id: "cancel")
    }
}

/// Snapshot of an alert's content so dismissal fades out cleanly even after the binding clears.
@MainActor
struct DiguesAlertModel {
    let title: String?
    let message: String?
    let layout: DiguesAlertLayout
    let actions: [DiguesAlertAction]
    /// Extra content under the message, laid out across the full content width.
    var accessory: AnyView? = nil
}

extension View {
    func diguesAlert(
        _ title: LocalizedStringResource? = nil,
        message: LocalizedStringResource? = nil,
        isPresented: Binding<Bool>,
        layout: DiguesAlertLayout = .automatic,
        onCancel: (() -> Void)? = nil,
        actions: @escaping () -> [DiguesAlertAction]
    ) -> some View {
        modifier(
            DiguesAlertModifier(isPresented: isPresented, onCancel: onCancel) {
                DiguesAlertModel(
                    title: title.map { String(localized: $0) },
                    message: message.map { String(localized: $0) },
                    layout: layout,
                    actions: actions()
                )
            }
        )
    }

    func diguesAlert(
        verbatimTitle title: String?,
        message: LocalizedStringResource? = nil,
        isPresented: Binding<Bool>,
        layout: DiguesAlertLayout = .automatic,
        actions: @escaping () -> [DiguesAlertAction]
    ) -> some View {
        modifier(
            DiguesAlertModifier(isPresented: isPresented) {
                DiguesAlertModel(
                    title: title,
                    message: message.map { String(localized: $0) },
                    layout: layout,
                    actions: actions()
                )
            }
        )
    }

    func diguesAlert<Item>(
        item: Binding<Item?>,
        content: @escaping (Item) -> DiguesAlertModel
    ) -> some View {
        let presented = Binding(
            get: { item.wrappedValue != nil },
            set: { if !$0 { item.wrappedValue = nil } }
        )
        return modifier(
            DiguesAlertModifier(isPresented: presented) {
                item.wrappedValue.map(content)
            }
        )
    }
}

// MARK: - Presentation

private struct DiguesAlertModifier: ViewModifier {
    @Binding var isPresented: Bool
    var onCancel: (() -> Void)? = nil
    let makeModel: () -> DiguesAlertModel?
    @Environment(\.diguesTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @State private var presenter = DiguesAlertPresenter()

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented, initial: true) { _, show in
                if show {
                    guard let model = makeModel() else {
                        isPresented = false
                        onCancel?()
                        return
                    }
                    presenter.present(
                        model, theme: theme, colorScheme: colorScheme,
                        onDismiss: { isPresented = false },
                        onCancel: onCancel)
                } else {
                    presenter.dismissAnimated()
                }
            }
            .onChange(of: theme) { _, newTheme in
                presenter.updateAppearance(theme: newTheme, colorScheme: colorScheme)
            }
            .onChange(of: colorScheme) { _, newScheme in
                presenter.updateAppearance(theme: theme, colorScheme: newScheme)
            }
            .onDisappear {
                presenter.dismissImmediately()
            }
    }
}

@MainActor
@Observable
private final class DiguesAlertState {
    var visible = false
    var theme: DiguesTheme
    var colorScheme: ColorScheme

    init(theme: DiguesTheme, colorScheme: ColorScheme) {
        self.theme = theme
        self.colorScheme = colorScheme
    }
}

private final class DiguesAlertHostingController: UIHostingController<AnyView> {
    var onEscape: (() -> Void)?

    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(handleEscape))]
    }

    @objc private func handleEscape() {
        onEscape?()
    }
}

/// Hosts the centered Liquid Glass alert in an `.overFullScreen` UIKit controller so it sits above nav bars,
/// tab bars and sheets without SwiftUI's `fullScreenCover` touch-loss issue.
@MainActor
final class DiguesAlertPresenter {
    private var host: DiguesAlertHostingController?
    private var state: DiguesAlertState?
    private var dismissTask: Task<Void, Never>?
    private var onDismiss: (() -> Void)?
    private var onCancel: (() -> Void)?
    private var isDismissing = false

    func present(
        _ model: DiguesAlertModel,
        theme: DiguesTheme,
        colorScheme: ColorScheme,
        onDismiss: @escaping () -> Void,
        onCancel: (() -> Void)? = nil
    ) {
        if let existing = host {
            if existing.presentingViewController != nil, !isDismissing { return }
            dismissTask?.cancel()
            dismissTask = nil
            host = nil
            state = nil
            self.onDismiss = nil
            self.onCancel = nil
            isDismissing = false
            if existing.presentingViewController != nil {
                existing.dismiss(animated: false)
            }
        }

        guard let top = UIApplication.shared.topViewController, !top.isBeingDismissed else {
            onDismiss()
            onCancel?()
            return
        }
        self.onDismiss = onDismiss
        self.onCancel = onCancel
        self.isDismissing = false

        let alertState = DiguesAlertState(theme: theme, colorScheme: colorScheme)
        self.state = alertState

        let controller = DiguesAlertHostingController(rootView: AnyView(EmptyView()))
        controller.modalPresentationStyle = .overFullScreen
        controller.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        controller.view.backgroundColor = .clear
        controller.view.accessibilityViewIsModal = true
        controller.onEscape = { [weak self] in self?.finish(action: nil) }

        controller.rootView = AnyView(
            DiguesAlertOverlay(
                model: model,
                state: alertState,
                onCancel: { [weak self] in self?.finish(action: nil) },
                onAction: { [weak self] action in self?.finish(action: action.handler) }
            )
        )

        self.host = controller
        UIApplication.shared.dismissKeyboard()
        top.present(controller, animated: false) {
            alertState.visible = true
        }
        // If UIKit rejected presentation (e.g. another transition in flight), reset so the binding is not stuck.
        if controller.presentingViewController == nil {
            self.host = nil
            self.state = nil
            self.onDismiss = nil
            self.onCancel = nil
            onDismiss()
            onCancel?()
        }
    }

    func updateAppearance(theme: DiguesTheme, colorScheme: ColorScheme) {
        state?.theme = theme
        state?.colorScheme = colorScheme
        host?.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
    }

    func dismissAnimated() {
        guard host != nil, !isDismissing else { return }
        finish(action: nil)
    }

    func dismissImmediately() {
        dismissTask?.cancel()
        dismissTask = nil
        let currentHost = host
        let notifyDismiss = onDismiss
        let notifyCancel = onCancel
        host = nil
        state = nil
        onDismiss = nil
        onCancel = nil
        isDismissing = false
        if currentHost?.presentingViewController != nil {
            currentHost?.dismiss(animated: false)
        }
        notifyDismiss?()
        notifyCancel?()
    }

    func finish(action: (() -> Void)?) {
        guard !isDismissing, let currentHost = host else { return }
        isDismissing = true
        state?.visible = false

        let notifyDismiss = onDismiss
        let notifyCancel = onCancel
        dismissTask?.cancel()
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let complete = { @MainActor in
                if self?.host === currentHost {
                    self?.host = nil
                    self?.state = nil
                    self?.onDismiss = nil
                    self?.onCancel = nil
                    self?.isDismissing = false
                    self?.dismissTask = nil
                }
                notifyDismiss?()
                if let action {
                    action()
                } else {
                    notifyCancel?()
                }
            }
            if currentHost.presentingViewController != nil {
                currentHost.dismiss(animated: false) {
                    Task { @MainActor in complete() }
                }
            } else {
                complete()
            }
        }
    }
}

// MARK: - Card Layout

private struct DiguesAlertOverlay: View {
    let model: DiguesAlertModel
    let state: DiguesAlertState
    let onCancel: () -> Void
    let onAction: (DiguesAlertAction) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var theme: DiguesTheme { state.theme }

    private static let cardWidth: CGFloat = 300
    private static let cornerRadius: CGFloat = 35
    private static let contentTopInset: CGFloat = 22
    private static let contentBottomInset: CGFloat = 21
    private static let contentSideInset: CGFloat = 24
    private static let contentSpacing: CGFloat = 8
    private static let actionSideInset: CGFloat = 16
    private static let actionSpacing: CGFloat = 8
    private static let actionHeight: CGFloat = 48

    private static let titleFont = DiguesFont(size: 17, weight: .bold)
    private static let messageFont = DiguesFont(size: 15, weight: .regular)
    private static let buttonFont = DiguesFont(size: 17, weight: .medium)
    private static let boldButtonFont = DiguesFont(size: 17, weight: .semibold)

    var body: some View {
        GeometryReader { proxy in
            let width = min(Self.cardWidth, max(260, proxy.size.width - 32))
            ZStack {
                Color.black.opacity(0.20)
                    .ignoresSafeArea()
                    .opacity(state.visible ? 1 : 0)
                    .animation(.linear(duration: 0.2), value: state.visible)
                    .contentShape(Rectangle())
                    .onTapGesture { onCancel() }
                    .accessibilityHidden(true)

                card(width: width, maxActionsHeight: proxy.size.height * 0.55)
                    .opacity(state.visible ? 1 : 0)
                    .animation(.linear(duration: 0.2), value: state.visible)
                    .scaleEffect(state.visible ? 1 : 1.15)
                    .animation(
                        state.visible ? .spring(duration: 0.4, bounce: 0.12) : .easeOut(duration: 0.2),
                        value: state.visible
                    )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityAction(.escape) { onCancel() }
        }
        .environment(\.diguesTheme, theme)
        .environment(\.colorScheme, state.colorScheme)
    }

    private var hasHeader: Bool {
        let hasTitle = model.title.map { !$0.isEmpty } ?? false
        let hasMessage = model.message.map { !$0.isEmpty } ?? false
        return hasTitle || hasMessage || model.accessory != nil
    }

    private func card(width: CGFloat, maxActionsHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if hasHeader {
                VStack(alignment: .leading, spacing: Self.contentSpacing) {
                    if let title = model.title, !title.isEmpty {
                        Text(verbatim: title)
                            .font(Self.titleFont)
                            .foregroundStyle(theme.list.primaryText)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                    }
                    if let message = model.message, !message.isEmpty {
                        Text(verbatim: message)
                            .font(Self.messageFont)
                            .foregroundStyle(theme.list.primaryText)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let accessory = model.accessory {
                        accessory
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, Self.contentSpacing)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, Self.contentTopInset)
                .padding(.bottom, Self.contentBottomInset)
                .padding(.horizontal, Self.contentSideInset)
            }

            actionsView(cardWidth: width, maxHeight: maxActionsHeight)
                .padding(.top, hasHeader ? 0 : Self.actionSideInset)
                .padding(.horizontal, Self.actionSideInset)
                .padding(.bottom, Self.actionSideInset)
        }
        .frame(width: width)
        .diguesGlassCard(.panel, cornerRadius: Self.cornerRadius, interactive: true)
    }

    @ViewBuilder
    private func actionsView(cardWidth: CGFloat, maxHeight: CGFloat) -> some View {
        let arrangement = resolvedArrangement(cardWidth: cardWidth)
        switch arrangement {
        case .horizontal:
            HStack(spacing: Self.actionSpacing) {
                ForEach(model.actions) { action in
                    actionButton(action)
                }
            }
        case .vertical(let reversed):
            let ordered = reversed ? Array(model.actions.reversed()) : model.actions
            let rowHeight = max(Self.actionHeight, DiguesTypography.scaled(Self.actionHeight, for: dynamicTypeSize))
            let estimatedHeight =
                CGFloat(ordered.count) * rowHeight
                + CGFloat(max(0, ordered.count - 1)) * Self.actionSpacing
            if estimatedHeight > maxHeight {
                ScrollView {
                    VStack(spacing: Self.actionSpacing) {
                        ForEach(ordered) { action in
                            actionButton(action)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: maxHeight)
            } else {
                VStack(spacing: Self.actionSpacing) {
                    ForEach(ordered) { action in
                        actionButton(action)
                    }
                }
            }
        }
    }

    private func actionButton(_ action: DiguesAlertAction) -> some View {
        let isBold = action.style == .default || action.style == .defaultDestructive
        return Button {
            onAction(action)
        } label: {
            Text(verbatim: action.title)
                .font(isBold ? Self.boldButtonFont : Self.buttonFont)
                .foregroundStyle(foregroundColor(for: action.style))
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: Self.actionHeight)
                .background(backgroundColor(for: action.style), in: Capsule())
        }
        .buttonStyle(.pressDim)
    }

    private func backgroundColor(for style: DiguesAlertActionStyle) -> Color {
        switch style {
        case .generic, .destructive:
            theme.list.primaryText.opacity(0.10)
        case .default:
            theme.accent
        case .defaultDestructive:
            theme.list.destructive
        }
    }

    private func foregroundColor(for style: DiguesAlertActionStyle) -> Color {
        switch style {
        case .generic:
            theme.list.primaryText
        case .default, .defaultDestructive:
            .white
        case .destructive:
            theme.list.destructive
        }
    }

    private func resolvedArrangement(cardWidth: CGFloat) -> DiguesAlertArrangement {
        let halfWidth = (cardWidth - Self.actionSideInset * 2 - Self.actionSpacing) / 2
        let availableTextWidth = halfWidth - 24
        let fitsHorizontally =
            model.actions.count == 2
            && model.actions.allSatisfy { action in
                let isBold = action.style == .default || action.style == .defaultDestructive
                let fontSize = (isBold ? Self.boldButtonFont : Self.buttonFont).pointSize(for: dynamicTypeSize)
                let uiFont = DiguesSystemFont.uiFont(size: fontSize, weight: isBold ? .semibold : .medium)
                let width = (action.title as NSString).size(withAttributes: [.font: uiFont]).width
                return width <= availableTextWidth
            }
        return DiguesAlertArrangement.resolve(
            layout: model.layout,
            actionCount: model.actions.count,
            fitsHalfWidth: fitsHorizontally
        )
    }
}
