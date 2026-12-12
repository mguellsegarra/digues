import AppKit

@MainActor
final class SettingsDetailViewController: NSViewController {
    private let model: AppModel
    private let onBadgePreferenceChanged: () -> Void
    private let heading = NSTextField(labelWithString: "")
    private lazy var back = chatButton("chevron.backward", String(localized: "Back"), target: self, action: #selector(pop))
    private let scroll = OverlayScrollView()
    private let document = FlippedView()
    private var stack: [NSViewController] = []
    private(set) var section: SettingsSection?

    init(model: AppModel, onBadgePreferenceChanged: @escaping () -> Void) {
        self.model = model
        self.onBadgePreferenceChanged = onBadgePreferenceChanged
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: 660, height: 700))
        heading.font = MacTypography.header
        heading.alignment = .center
        heading.lineBreakMode = .byTruncatingTail
        back.bezelStyle = .toolbar
        back.isBordered = true
        back.keyEquivalent = "\u{1b}"
        scroll.wantsLayer = true
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = document
        for child in [heading, back, scroll] as [NSView] { root.addSubview(child) }
        view = root
    }

    func select(_ section: SettingsSection, option: String? = nil) {
        defer { if let option { reveal(option) } }
        if self.section == section {
            guard stack.count > 1, let root = stack.first else { return }
            stack = [root]
            display(root, slideFrom: .fromLeft)
            return
        }
        let page: NSViewController
        switch section {
        case .linkDevice:
            if let client = model.client, case .ready(let id) = model.phase, model.calls.call == nil {
                page = QRCodeSheetController(client: client, accountId: id, mode: .linkDevice(model), embedded: true)
            } else {
                let info = NSViewController()
                let form = SettingsForm()
                form.note(
                    model.calls.call != nil
                        ? String(localized: "Finish the call before changing profiles.")
                        : String(localized: "Create or sign in to a profile first."))
                info.view = form.page()
                page = info
            }
        case .backup: page = BackupSettingsViewController(model: model)
        case .media: page = GeneralSettingsViewController(.media, model: model)
        case .storage: page = GeneralSettingsViewController(.storage, model: model)
        case .advanced: page = GeneralSettingsViewController(.advanced, model: model)
        case .power: page = GeneralSettingsViewController(.power, model: model)
        case .language: page = GeneralSettingsViewController(.language, model: model)
        case .transcription: page = VoiceTranscriptionSettingsViewController()
        case .stickers: page = StickerSettingsViewController()
        case .profile: page = ProfileSettingsViewController(model: model)
        case .profiles: page = ProfilesSettingsViewController(model: model)
        case .relays: page = RelaysSettingsViewController(model: model)
        case .appearance: page = AppearanceSettingsViewController()
        case .privacy: page = PrivacySettingsViewController(model: model)
        case .notifications: page = NotificationsSettingsViewController(onBadgePreferenceChanged: onBadgePreferenceChanged)
        case .about: page = AboutSettingsViewController()
        }
        self.section = section
        page.title = section.title
        stack = [page]
        display(page)
    }

    private func reveal(_ option: String) {
        guard let target = control(titled: option) else { return }
        target.scrollToVisible(target.bounds.insetBy(dx: -8, dy: -12))
        if target.acceptsFirstResponder { view.window?.makeFirstResponder(target) }
        NSAccessibility.post(element: target, notification: .focusedUIElementChanged)
    }

    /// The shown page's control that a search result names: the two are tied only by this text.
    func control(titled option: String) -> NSView? {
        guard let page = stack.last else { return nil }
        func find(_ candidate: NSView) -> NSView? {
            guard !candidate.isHidden else { return nil }
            if candidate.accessibilityLabel() == option || candidate.toolTip == option { return candidate }
            if let button = candidate as? NSButton, button.title == option { return button }
            if let field = candidate as? NSTextField,
                field.placeholderString == option || (!field.isEditable && field.stringValue == option)
            {
                return field
            }
            for child in candidate.subviews {
                if let match = find(child) { return match }
            }
            return nil
        }
        page.view.layoutSubtreeIfNeeded()
        return find(page.view)
    }

    func push(_ page: NSViewController, title: String) {
        page.title = title
        stack.append(page)
        display(page, slideFrom: .fromRight)
    }

    @objc func pop() {
        guard stack.count > 1 else { return }
        stack.removeLast()
        if let page = stack.last { display(page, slideFrom: .fromLeft) }
    }

    private func display(_ page: NSViewController, slideFrom direction: CATransitionSubtype? = nil) {
        _ = view
        scroll.layer?.removeAnimation(forKey: "settingsPage")
        if let direction, view.window != nil, !PowerSaving.reducesMotion {
            let transition = CATransition()
            transition.type = .push
            transition.subtype = direction
            transition.duration = 0.18
            transition.timingFunction = CAMediaTimingFunction(name: .easeOut)
            scroll.layer?.add(transition, forKey: "settingsPage")
        }
        if let previous = children.first {
            previous.view.removeFromSuperview()
            previous.removeFromParent()
        }
        addChild(page)
        heading.stringValue = page.title ?? ""
        back.isHidden = stack.count == 1
        document.addSubview(page.view)
        layoutPage()
        document.scroll(.zero)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        layoutPage()
    }

    private func layoutPage() {
        let bounds = view.bounds
        let headerHeight = SidebarHeader.titleRow + 8
        let labelHeight = heading.intrinsicContentSize.height
        heading.frame = CGRect(x: 48, y: floor((headerHeight - labelHeight) / 2), width: bounds.width - 96, height: labelHeight)
        back.frame = CGRect(x: 16, y: floor((headerHeight - 32) / 2), width: 32, height: 32)
        scroll.frame = CGRect(x: 0, y: headerHeight, width: bounds.width, height: max(0, bounds.height - headerHeight))
        guard let page = stack.last else { return }
        // Keep fixed-width controls reachable when the chat divider leaves a narrow detail pane.
        let fitting = page.view.fittingSize
        let pageWidth = max(ceil(fitting.width), min(scroll.contentSize.width, 680))
        let width = max(scroll.contentSize.width, pageWidth)
        let height = max(scroll.contentSize.height, page.preferredContentSize.height, ceil(fitting.height))
        document.frame.size = CGSize(width: width, height: height)
        page.view.frame = CGRect(x: floor((width - pageWidth) / 2), y: 0, width: pageWidth, height: height)
    }
}
