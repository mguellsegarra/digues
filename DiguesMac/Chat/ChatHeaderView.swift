import AppKit
import Chatmail

/// Two glass capsules over the top of the history: the chat (avatar, name, status) and its actions.
/// The view itself is transparent and lets clicks outside the capsules through to the messages.
@MainActor
final class ChatHeaderView: NSView {
    static let height: CGFloat = inset + capsule + bottomInset
    private static let inset: CGFloat = 12
    private static let bottomInset: CGFloat = 10
    private static let capsule: CGFloat = 40
    private let titleGlass = NSGlassEffectView.chatChrome()
    private let actionsGlass = NSGlassEffectView.chatChrome()
    private let avatar = AvatarView()
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let info = NSButton()
    private lazy var audio = chatButton("phone", String(localized: "Audio call"), target: self, action: #selector(startAudio))
    private lazy var video = chatButton("video", String(localized: "Video call"), target: self, action: #selector(startVideo))
    var onCall: ((Bool) -> Void)?
    private lazy var search = chatButton(
        "magnifyingglass", String(localized: "Search in chat"), target: self, action: #selector(find))
    private lazy var more = chatButton(
        "ellipsis", String(localized: "More chat actions"), target: self, action: #selector(showMore))
    private var peerStatus = ""
    private var connectionLoop: ObservationLoop?
    var makeMenu: (() -> NSMenu?)?
    var onFind: (() -> Void)?
    var onShowInfo: (() -> Void)? {
        didSet { info.isHidden = onShowInfo == nil }
    }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        title.font = MacTypography.chatHeaderTitle
        subtitle.font = MacTypography.chatHeaderStatus
        subtitle.textColor = .secondaryLabelColor
        for label in [title, subtitle] {
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
        }
        info.isBordered = false
        info.title = ""
        info.target = self
        info.action = #selector(showInfo)
        info.isHidden = true
        let infoLabel = String(localized: "Chat Info")
        info.toolTip = shortcutTip(infoLabel, "⌘I")
        search.toolTip = shortcutTip(String(localized: "Search in chat"), "⌘F")
        info.setAccessibilityLabel(infoLabel)
        for glass in [titleGlass, actionsGlass] {
            glass.cornerRadius = Self.capsule / 2
            glass.contentView = FlippedView()
            addSubview(glass)
        }
        for child in [avatar, title, subtitle, info] { titleGlass.contentView?.addSubview(child) }
        audio.isHidden = true
        video.isHidden = true
        for button in [audio, video, search, more] {
            button.symbolConfiguration = .init(pointSize: 15, weight: .medium)
            button.contentTintColor = .labelColor
            actionsGlass.contentView?.addSubview(button)
        }
        connectionLoop = ObservationLoop { [weak self] in self?.applyStatus() }
    }

    isolated deinit { connectionLoop?.cancel() }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    override func layout() {
        super.layout()
        let rtl = isRTL
        let inset = Self.inset, side = Self.capsule
        let buttons = [audio, video, search, more].filter { !$0.isHidden }
        let actionsWidth = CGFloat(buttons.count) * side + 8
        let actionsRect = CGRect(x: bounds.width - inset - actionsWidth, y: inset, width: actionsWidth, height: side)
        actionsGlass.frame = flipFrameForRTL(actionsRect)
        for (index, button) in buttons.enumerated() {
            button.frame = flipFrameForRTL(
                CGRect(x: 4 + CGFloat(index) * side, y: 0, width: side, height: side), in: actionsWidth)
        }
        // Avatar 32 with 4 around it, 8 to the text, 14 after it; the text gets at least 160.
        let text = max(160, ceil(max(title.intrinsicContentSize.width, subtitle.intrinsicContentSize.width)))
        let available = actionsRect.minX - 10 - inset
        let width = max(side, min(available, 4 + 32 + 8 + text + 14))
        titleGlass.frame = flipFrameForRTL(CGRect(x: inset, y: inset, width: width, height: side))
        avatar.frame = flipFrameForRTL(CGRect(x: 4, y: 4, width: 32, height: 32), in: width)
        let textWidth = max(0, width - 44 - 14)
        let titleHeight = ceil(title.intrinsicContentSize.height)
        let subtitleHeight = subtitle.isHidden ? 0 : ceil(subtitle.intrinsicContentSize.height)
        let top = floor((side - titleHeight - subtitleHeight) / 2)
        title.alignment = rtl ? .right : .left
        subtitle.alignment = rtl ? .right : .left
        title.frame = flipFrameForRTL(CGRect(x: 44, y: top, width: textWidth, height: titleHeight), in: width)
        subtitle.frame = flipFrameForRTL(CGRect(x: 44, y: top + titleHeight, width: textWidth, height: subtitleHeight), in: width)
        info.frame = titleGlass.bounds
    }

    @objc private func showMore() {
        makeMenu?()?.popUp(positioning: nil, at: NSPoint(x: more.bounds.minX, y: more.bounds.maxY), in: more)
    }

    func show(chat: ChatInfo?, peer: PeerContact?, item: ChatListItem?) {
        audio.isHidden = onCall == nil || !CallManager.canCall(chat, peer: peer)
        video.isHidden = audio.isHidden
        title.stringValue = chat?.name ?? item?.name ?? ""
        peerStatus = chat.flatMap { PeerStatus.subtitle(chat: $0, peer: peer) } ?? ""
        applyStatus()
        if let chat { avatar.show(chat) } else if let item { avatar.show(item) }
        needsLayout = true
    }

    /// The connection state ("Connecting…") replaces the members or last seen line while core is not online.
    private func applyStatus() {
        subtitle.stringValue =
            SyncPause.shared.isOn ? String(localized: "Offline") : ConnectionStatus.shared.connection?.text ?? peerStatus
        subtitle.isHidden = subtitle.stringValue.isEmpty
        needsLayout = true
    }

    @objc private func startAudio() { onCall?(false) }
    @objc private func startVideo() { onCall?(true) }
    @objc private func find() { onFind?() }
    @objc private func showInfo() { onShowInfo?() }
}

/// Top-left origin, for frame layout inside glass and other containers.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
