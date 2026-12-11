import AppKit

@MainActor
final class ActivityJumpButtons: NSView {
    private final class Button: NSView {
        let glass = NSGlassEffectView.chatChrome()
        let badge = UnreadBadge()
        let control: NSButton

        init(_ symbol: String, title: String, target: AnyObject, action: Selector) {
            control = chatButton(symbol, title, target: target, action: action)
            super.init(frame: .zero)
            glass.cornerRadius = 20
            glass.contentView = control
            addSubview(glass)
            addSubview(badge)
        }

        required init?(coder: NSCoder) { nil }

        func update(_ count: Int) {
            isHidden = count == 0
            badge.count = count
            control.setAccessibilityValue(String(count))
            needsLayout = true
        }

        override func layout() {
            super.layout()
            glass.frame = CGRect(x: 0, y: 0, width: 40, height: 40)
            let size = badge.fittingSize
            badge.frame = CGRect(x: floor((40 - size.width) / 2), y: 40 - size.height / 2, width: size.width, height: size.height)
        }
    }

    private lazy var mention = Button(
        "at", title: String(localized: "Next mention"), target: self, action: #selector(nextMention))
    private lazy var reaction = Button(
        "heart", title: String(localized: "Next reaction"), target: self, action: #selector(nextReaction))
    private var action: ((ChatActivity.Kind) -> Void)?
    private var seen: ((Set<Int>) -> Void)?
    private var loop: ObservationLoop?

    func bind(
        activity: ChatActivity, chat: ChatActivity.Chat, visible: @escaping () -> Set<Int>, jump: @escaping (Int) -> Void
    ) {
        addSubview(mention)
        addSubview(reaction)
        action = { kind in
            if let id = activity.take(kind, in: chat) { jump(id) }
        }
        seen = { activity.remove($0, in: chat) }
        loop = ObservationLoop { [weak self] in
            guard let self else { return }
            // A reaction or mention to a message already on screen never shows the button.
            activity.remove(visible(), in: chat)
            mention.update(activity.ids(.mention, in: chat).count)
            reaction.update(activity.ids(.reaction, in: chat).count)
            needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        var right = bounds.maxX
        for button in [reaction, mention] where !button.isHidden {
            right -= 40
            button.frame = CGRect(x: right, y: 0, width: 40, height: bounds.height)
            right -= 8
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    func markSeen(_ ids: Set<Int>) { seen?(ids) }

    @objc private func nextMention() { action?(.mention) }
    @objc private func nextReaction() { action?(.reaction) }
    isolated deinit { loop?.cancel() }
}
