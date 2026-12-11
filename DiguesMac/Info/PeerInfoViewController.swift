import AppKit
import Chatmail

/// The profile page shares its member and resource lists with the iPhone profile.
@MainActor
final class PeerInfoViewController: NSViewController {
    let accountId: Int
    let chatId: Int
    private let session: CoreSession
    private let store: PeerInfoStore
    private var eventToken: UUID?
    private var storeLoop: ObservationLoop?
    private var avatarLoop: ObservationLoop?
    private var loadTask: Task<Void, Never>?
    private var mediaTasks: [Task<Void, Never>] = []

    private var chat: ChatInfo?
    private var peer: PeerContact?
    private var selectedPane: PeerInfoPane?

    var onReady: (() -> Void)?
    var onCall: ((ChatInfo, Bool) -> Void)?
    var onSearch: (() -> Void)?
    var onDeleted: (() -> Void)?
    var onClose: (() -> Void)?
    var onOpenChat: ((Int, Int?) -> Void)?
    var onChatLeft: (() -> Void)?

    // Header
    private let headerView = NSView()
    private let headerTitle = NSTextField(labelWithString: String(localized: "Info"))
    private let editButton = NSButton()
    private let closeButton = NSButton()
    private let headerDivider = NSBox()

    // Scrollable body
    private let scrollView = OverlayScrollView()
    private let documentView = FlippedContentView()
    private let contentStack = NSStackView()
    private lazy var contentWidth = contentStack.widthAnchor.constraint(equalToConstant: 480)

    // Profile header
    private let avatarView = AvatarView()
    /// A group's avatar and the button under it change its photo.
    private let avatarButton = NSButton()
    private let photoButton = NSButton()
    private let photoBusy = NSView()
    private let photoSpinner = NSProgressIndicator()
    private let nameLabel = NSTextField(wrappingLabelWithString: "")
    private let subtitleLabel = NSTextField(wrappingLabelWithString: "")
    private let actionsRow = NSStackView()
    private let management = PeerInfoActionsView()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")

    // Info card
    private let infoCard = NSView()
    private let infoStack = NSStackView()

    // Shared panes
    private let tabsContainer = NSStackView()
    private let singlePaneLabel = NSTextField(labelWithString: "")
    private let segmentedControl = NSSegmentedControl()
    private let paneStack = NSStackView()
    private var displayedPanes: [PeerInfoPane] = []

    init(session: CoreSession, accountId: Int, chatId: Int) {
        self.session = session
        self.accountId = accountId
        self.chatId = chatId
        self.store = PeerInfoStore(client: session.client, accountId: accountId, chatId: chatId)
        super.init(nibName: nil, bundle: nil)
        eventToken = session.macEvents.register { [weak self] event in
            guard let self else { return }
            self.store.handle(event)
            guard event.contextId == self.accountId else { return }
            switch event.kind {
            case .chatModified:
                if event.chatId == self.chatId || event.chatId == 0 { self.reloadHeaderInfo() }
            case .unknown("ContactsChanged"):
                self.reloadHeaderInfo()
            default:
                break
            }
        }
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit {
        if let eventToken { session.macEvents.unregister(eventToken) }
        storeLoop?.cancel()
        avatarLoop?.cancel()
        loadTask?.cancel()
        for task in mediaTasks { task.cancel() }
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 660, height: 700))

        buildHeader()
        buildScrollBody()

        for subview in [headerView, headerDivider, scrollView] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(subview)
        }

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: root.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 52),

            headerDivider.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            headerDivider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            headerDivider.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: headerDivider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])

        view = root
        storeLoop = ObservationLoop { [weak self] in self?.applyStore() }
        avatarLoop = ObservationLoop { [weak self] in self?.applyAvatar() }
        reloadHeaderInfo()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let width = min(480, max(0, scrollView.contentSize.width - 32))
        if width > 0, contentWidth.constant != width { contentWidth.constant = width }
        infoCard.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        infoCard.layer?.borderColor = NSColor.separatorColor.cgColor
    }

    private func buildHeader() {
        headerTitle.font = MacTypography.header
        headerTitle.lineBreakMode = .byTruncatingTail

        editButton.image = NSImage(systemSymbolName: "pencil", accessibilityDescription: String(localized: "Edit"))
        editButton.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        editButton.isBordered = false
        editButton.toolTip = String(localized: "Edit")
        editButton.target = self
        editButton.action = #selector(editName)
        editButton.isHidden = true

        closeButton.image = NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: String(localized: "Back"))
        closeButton.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        closeButton.isBordered = false
        closeButton.toolTip = String(localized: "Back")
        closeButton.setAccessibilityLabel(String(localized: "Back"))
        closeButton.target = self
        closeButton.action = #selector(closeTapped)

        headerDivider.boxType = .separator

        for subview in [headerTitle, editButton, closeButton] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            headerView.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            headerTitle.centerXAnchor.constraint(equalTo: headerView.centerXAnchor),
            headerTitle.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            headerTitle.trailingAnchor.constraint(lessThanOrEqualTo: editButton.leadingAnchor, constant: -8),

            editButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -12),
            editButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            editButton.widthAnchor.constraint(equalToConstant: 26),
            editButton.heightAnchor.constraint(equalToConstant: 26),

            closeButton.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 12),
            closeButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 26),
            closeButton.heightAnchor.constraint(equalToConstant: 26),
        ])
    }

    private func buildScrollBody() {
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.documentView = documentView

        documentView.translatesAutoresizingMaskIntoConstraints = false
        contentStack.orientation = .vertical
        contentStack.alignment = .centerX
        contentStack.spacing = 16
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            contentWidth,
            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            contentStack.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 24),
            contentStack.centerXAnchor.constraint(equalTo: documentView.centerXAnchor),
            contentStack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -20),
        ])

        avatarView.translatesAutoresizingMaskIntoConstraints = false
        photoBusy.wantsLayer = true
        photoBusy.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.4).cgColor
        photoBusy.isHidden = true
        photoSpinner.style = .spinning
        photoSpinner.controlSize = .small
        photoSpinner.appearance = NSAppearance(named: .darkAqua)
        avatarButton.title = ""
        avatarButton.isBordered = false
        avatarButton.isHidden = true
        avatarButton.target = self
        avatarButton.action = #selector(choosePhotoSource)
        photoButton.isBordered = false
        photoButton.font = MacTypography.body
        photoButton.contentTintColor = .controlAccentColor
        photoButton.isHidden = true
        photoButton.target = self
        photoButton.action = #selector(choosePhotoSource)
        photoBusy.addSubview(photoSpinner)
        for child in [photoBusy, avatarButton, photoSpinner] {
            child.translatesAutoresizingMaskIntoConstraints = false
        }
        avatarView.addSubview(photoBusy)
        avatarView.addSubview(avatarButton)
        NSLayoutConstraint.activate([
            avatarView.widthAnchor.constraint(equalToConstant: 96),
            avatarView.heightAnchor.constraint(equalToConstant: 96),
            photoBusy.leadingAnchor.constraint(equalTo: avatarView.leadingAnchor),
            photoBusy.trailingAnchor.constraint(equalTo: avatarView.trailingAnchor),
            photoBusy.topAnchor.constraint(equalTo: avatarView.topAnchor),
            photoBusy.bottomAnchor.constraint(equalTo: avatarView.bottomAnchor),
            avatarButton.leadingAnchor.constraint(equalTo: avatarView.leadingAnchor),
            avatarButton.trailingAnchor.constraint(equalTo: avatarView.trailingAnchor),
            avatarButton.topAnchor.constraint(equalTo: avatarView.topAnchor),
            avatarButton.bottomAnchor.constraint(equalTo: avatarView.bottomAnchor),
            photoSpinner.centerXAnchor.constraint(equalTo: photoBusy.centerXAnchor),
            photoSpinner.centerYAnchor.constraint(equalTo: photoBusy.centerYAnchor),
        ])

        nameLabel.font = MacTypography.welcomeTitle
        nameLabel.alignment = .center
        nameLabel.isSelectable = true

        subtitleLabel.font = MacTypography.body
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.alignment = .center

        let titleBlock = NSStackView(views: [nameLabel, subtitleLabel])
        titleBlock.orientation = .vertical
        titleBlock.alignment = .centerX
        titleBlock.spacing = 3

        actionsRow.orientation = .horizontal
        actionsRow.distribution = .fillEqually
        actionsRow.spacing = 8

        errorLabel.font = .systemFont(ofSize: 12)
        errorLabel.textColor = .systemRed
        errorLabel.alignment = .center
        errorLabel.isHidden = true

        infoCard.wantsLayer = true
        infoCard.layer?.cornerRadius = 10
        infoCard.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        infoCard.layer?.borderWidth = 1
        infoCard.layer?.borderColor = NSColor.separatorColor.cgColor
        infoCard.isHidden = true

        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = 0
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        infoCard.addSubview(infoStack)
        NSLayoutConstraint.activate([
            infoStack.topAnchor.constraint(equalTo: infoCard.topAnchor),
            infoStack.leadingAnchor.constraint(equalTo: infoCard.leadingAnchor),
            infoStack.trailingAnchor.constraint(equalTo: infoCard.trailingAnchor),
            infoStack.bottomAnchor.constraint(equalTo: infoCard.bottomAnchor),
        ])

        singlePaneLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        singlePaneLabel.textColor = .secondaryLabelColor
        singlePaneLabel.isHidden = true

        segmentedControl.segmentStyle = .automatic
        segmentedControl.trackingMode = .selectOne
        segmentedControl.target = self
        segmentedControl.action = #selector(tabChanged)

        tabsContainer.orientation = .vertical
        tabsContainer.alignment = .leading
        tabsContainer.spacing = 0
        tabsContainer.detachesHiddenViews = true
        tabsContainer.addArrangedSubview(singlePaneLabel)
        tabsContainer.addArrangedSubview(segmentedControl)
        segmentedControl.widthAnchor.constraint(equalTo: tabsContainer.widthAnchor).isActive = true
        tabsContainer.isHidden = true

        paneStack.orientation = .vertical
        paneStack.alignment = .leading
        paneStack.spacing = 0

        for view in [avatarView, photoButton, titleBlock, actionsRow, errorLabel, infoCard, tabsContainer, paneStack, management]
            as [NSView]
        {
            contentStack.addArrangedSubview(view)
        }
        NSLayoutConstraint.activate([
            management.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            titleBlock.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            actionsRow.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            errorLabel.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            infoCard.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            tabsContainer.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            paneStack.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
        ])
        contentStack.setCustomSpacing(10, after: photoButton)
    }

    // MARK: Data loading

    private var isGroup: Bool { chat?.chatType == "Group" }
    private var isChannel: Bool { chat?.chatType == "OutBroadcast" }
    private var supportsInviteLink: Bool { (isGroup || isChannel) && chat?.canSend != false }

    private func reloadHeaderInfo() {
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let loadedChat = try await self.session.client.getFullChatById(accountId: self.accountId, chatId: self.chatId)
                var loadedPeer: PeerContact?
                if loadedChat.chatType == "Single", !loadedChat.isSelfTalk, !loadedChat.isDeviceChat,
                    let peerId = loadedChat.contactIds?.first(where: { $0 != 1 })
                {
                    loadedPeer = try? await self.session.client.peerContact(accountId: self.accountId, contactId: peerId)
                }
                guard !Task.isCancelled else { return }
                self.chat = loadedChat
                self.peer = loadedPeer
                await self.store.loadNow(isGroup: loadedChat.chatType == "Group")
                guard !Task.isCancelled else { return }
                self.applyHeaderAndActions()
                self.finishLoading()
            } catch {
                guard !Task.isCancelled else { return }
                self.showError(error.localizedDescription)
                self.finishLoading()
            }
        }
    }

    private func finishLoading() {
        let ready = onReady
        onReady = nil
        ready?()
    }

    func focusBack() { view.window?.makeFirstResponder(closeButton) }

    private func applyHeaderAndActions() {
        guard let chat else { return }
        if isGroup {
            headerTitle.stringValue = String(localized: "Group Info")
        } else if isChannel {
            headerTitle.stringValue = String(localized: "Channel Info")
        } else {
            headerTitle.stringValue = String(localized: "Info")
        }
        let canEditSingle = chat.chatType == "Single" && !chat.isSelfTalk && !chat.isDeviceChat && peer != nil
        let canEditGroup = (isGroup || isChannel) && chat.canSend != false
        editButton.isHidden = !(canEditSingle || canEditGroup)
        avatarButton.isHidden = !canEditGroup
        photoButton.isHidden = !canEditGroup
        contentStack.setCustomSpacing(canEditGroup ? 6 : 16, after: avatarView)
        // AvatarImages decodes synchronously, so the chat's photo is on screen once shown.
        store.settlePhotoChange(path: chat.profileImage, loadedPath: chat.profileImage)
        applyAvatar()
        nameLabel.stringValue = chat.name
        let sub = PeerStatus.subtitle(chat: chat, peer: peer) ?? ""
        subtitleLabel.stringValue = sub
        subtitleLabel.isHidden = sub.isEmpty

        rebuildActionButtons(for: chat)
        rebuildManagementActions(for: chat)
        rebuildInfoCard(for: chat)
        applyStore()
    }

    private func rebuildActionButtons(for chat: ChatInfo) {
        for view in actionsRow.arrangedSubviews {
            actionsRow.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        actionsRow.addArrangedSubview(
            makeActionCard(
                title: String(localized: "Message"), symbol: "bubble.left", action: #selector(openConversation)))
        actionsRow.addArrangedSubview(
            makeActionCard(
                title: String(localized: "Search"), symbol: "magnifyingglass", action: #selector(searchConversation)))
        if onCall != nil, CallManager.canCall(chat, peer: peer) {
            actionsRow.addArrangedSubview(
                makeActionCard(title: String(localized: "Audio"), symbol: "phone", action: #selector(startAudio)))
            actionsRow.addArrangedSubview(
                makeActionCard(title: String(localized: "Video"), symbol: "video", action: #selector(startVideo)))
        }
        if !chat.isSelfTalk, !chat.isDeviceChat {
            let muteBtn = makeActionCard(
                title: chat.isMuted ? String(localized: "Unmute") : String(localized: "Mute"),
                symbol: chat.isMuted ? "bell.slash.fill" : "bell.fill",
                action: #selector(muteActionTapped(_:)))
            actionsRow.addArrangedSubview(muteBtn)
        }
        if supportsInviteLink {
            let inviteBtn = makeActionCard(
                title: String(localized: "Invite"),
                symbol: "qrcode",
                action: #selector(showInviteQR))
            actionsRow.addArrangedSubview(inviteBtn)
        }
    }

    @objc private func startAudio() { if let chat { onCall?(chat, false) } }
    @objc private func startVideo() { if let chat { onCall?(chat, true) } }
    @objc private func openConversation() { onOpenChat?(chatId, nil) }
    @objc private func searchConversation() { onSearch?() }

    private func makeActionCard(title: String, symbol: String, action: Selector) -> NSView {
        InspectorActionCard(title: title, symbol: symbol, target: self, action: action)
    }

    private func rebuildInfoCard(for chat: ChatInfo) {
        for view in infoStack.arrangedSubviews {
            infoStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        var rows: [NSView] = []
        if let peer, !isGroup, !isChannel {
            if !peer.address.isEmpty {
                rows.append(
                    makeInfoRow(
                        label: String(localized: "Address"), value: peer.address, isAccent: true,
                        copyValue: peer.address))
            }
            if !peer.status.isEmpty {
                rows.append(
                    makeInfoRow(
                        label: String(localized: "Bio"), value: peer.status, isAccent: false,
                        copyValue: peer.status))
            }
        }
        if supportsInviteLink {
            rows.append(makeInviteLinkRow())
        }
        for (index, row) in rows.enumerated() {
            if index > 0 {
                let sep = NSBox()
                sep.boxType = .separator
                sep.translatesAutoresizingMaskIntoConstraints = false
                infoStack.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalTo: infoStack.widthAnchor).isActive = true
            }
            infoStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: infoStack.widthAnchor).isActive = true
        }
        infoCard.isHidden = rows.isEmpty
    }

    private func makeInfoRow(label: String, value: String, isAccent: Bool, copyValue: String) -> NSView {
        let container = NSView()
        let titleField = NSTextField(labelWithString: label)
        titleField.font = .systemFont(ofSize: 11, weight: .medium)
        titleField.textColor = .secondaryLabelColor

        let valueField = NSTextField(wrappingLabelWithString: value)
        valueField.font = MacTypography.body
        valueField.textColor = isAccent ? .controlAccentColor : .labelColor
        valueField.isSelectable = true

        let copyButton = CopyActionButton(value: copyValue)

        for child in [titleField, valueField, copyButton] as [NSView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(child)
        }
        NSLayoutConstraint.activate([
            titleField.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            titleField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            titleField.trailingAnchor.constraint(lessThanOrEqualTo: copyButton.leadingAnchor, constant: -6),

            valueField.topAnchor.constraint(equalTo: titleField.bottomAnchor, constant: 2),
            valueField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            valueField.trailingAnchor.constraint(equalTo: copyButton.leadingAnchor, constant: -6),
            valueField.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),

            copyButton.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            copyButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
            copyButton.widthAnchor.constraint(equalToConstant: 24),
            copyButton.heightAnchor.constraint(equalToConstant: 24),
        ])
        return container
    }

    private func makeInviteLinkRow() -> NSView {
        let container = NSView()
        let titleField = NSTextField(labelWithString: String(localized: "Invite Link"))
        titleField.font = .systemFont(ofSize: 11, weight: .medium)
        titleField.textColor = .secondaryLabelColor

        let subtitle = NSTextField(labelWithString: String(localized: "Copy or share to invite others"))
        subtitle.font = MacTypography.body
        subtitle.textColor = .labelColor
        subtitle.lineBreakMode = .byTruncatingTail

        let copyButton = NSButton(title: String(localized: "Copy"), target: self, action: #selector(copyInviteLink))
        copyButton.bezelStyle = .push
        copyButton.controlSize = .small

        for child in [titleField, subtitle, copyButton] as [NSView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(child)
        }
        NSLayoutConstraint.activate([
            titleField.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            titleField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            titleField.trailingAnchor.constraint(lessThanOrEqualTo: copyButton.leadingAnchor, constant: -8),

            subtitle.topAnchor.constraint(equalTo: titleField.bottomAnchor, constant: 2),
            subtitle.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            subtitle.trailingAnchor.constraint(lessThanOrEqualTo: copyButton.leadingAnchor, constant: -8),
            subtitle.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),

            copyButton.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            copyButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
        ])
        return container
    }

    // MARK: Store & Panes

    private func applyStore() {
        _ = (store.members, store.media, store.links)
        var panes = store.panes
        if isGroup, !panes.contains(.members) {
            panes.insert(.members, at: 0)
        }
        paneStack.isHidden = panes.isEmpty
        displayedPanes = panes
        if panes.isEmpty {
            tabsContainer.isHidden = true
            clearPaneStack()
            return
        }
        tabsContainer.isHidden = false
        if selectedPane == nil || !panes.contains(selectedPane!) {
            selectedPane = panes.first
        }
        if panes.count == 1, let only = panes.first {
            segmentedControl.isHidden = true
            singlePaneLabel.stringValue = only.title
            singlePaneLabel.isHidden = false
        } else {
            singlePaneLabel.isHidden = true
            segmentedControl.isHidden = false
            segmentedControl.segmentCount = panes.count
            for (index, pane) in panes.enumerated() {
                segmentedControl.setLabel(pane.title, forSegment: index)
            }
            if let active = selectedPane, let index = panes.firstIndex(of: active) {
                segmentedControl.selectedSegment = index
            }
        }
        rebuildActivePane()
    }

    private func clearPaneStack() {
        for task in mediaTasks { task.cancel() }
        mediaTasks = []
        for view in paneStack.arrangedSubviews {
            paneStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }

    private func rebuildActivePane() {
        clearPaneStack()
        guard let active = selectedPane else { return }
        switch active {
        case .members: buildMembersPane()
        case .media: buildMediaPane()
        case .files, .music, .voice, .apps: buildFilesPane(store.media[active] ?? [])
        case .links: buildLinksPane()
        }
    }

    private func buildMembersPane() {
        let canManage = isGroup && chat?.canSend != false
        if canManage {
            let addButton = NSButton(
                title: String(localized: "Add Member…"), target: self, action: #selector(addMemberTapped))
            addButton.image = NSImage(systemSymbolName: "person.badge.plus", accessibilityDescription: nil)
            addButton.imagePosition = .imageLeading
            addButton.imageHugsTitle = true
            addButton.bezelStyle = .push
            addButton.translatesAutoresizingMaskIntoConstraints = false
            paneStack.addArrangedSubview(addButton)
            addButton.widthAnchor.constraint(equalTo: paneStack.widthAnchor).isActive = true
            paneStack.setCustomSpacing(8, after: addButton)
        }
        for member in store.members {
            let row = makeMemberRow(member, canRemove: canManage && member.id != 1)
            paneStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: paneStack.widthAnchor).isActive = true
        }
    }

    private func makeMemberRow(_ member: PeerContact, canRemove: Bool) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.heightAnchor.constraint(equalToConstant: 46).isActive = true

        let avatar = AvatarView()
        avatar.show(member)
        avatar.translatesAutoresizingMaskIntoConstraints = false

        let name = NSTextField(labelWithString: member.id == 1 ? String(localized: "You") : member.displayName)
        name.font = .systemFont(ofSize: 13, weight: .medium)
        name.lineBreakMode = .byTruncatingTail

        let status = NSTextField(
            labelWithString: member.id == 1 ? String(localized: "online") : PeerStatus.lastSeen(member.lastSeen))
        status.font = .systemFont(ofSize: 11)
        status.textColor = member.id == 1 ? .controlAccentColor : .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail

        let labels = NSStackView(views: [name, status])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 1
        labels.translatesAutoresizingMaskIntoConstraints = false

        row.addSubview(avatar)
        row.addSubview(labels)

        let openButton = PeerMemberActionButton(member: member) { [weak self] contact in
            self?.openMemberChat(contact)
        }
        openButton.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(openButton)

        var constraints = [
            avatar.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 2),
            avatar.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 34),
            avatar.heightAnchor.constraint(equalToConstant: 34),

            labels.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 10),
            labels.centerYAnchor.constraint(equalTo: row.centerYAnchor),

            openButton.leadingAnchor.constraint(equalTo: avatar.leadingAnchor),
            openButton.topAnchor.constraint(equalTo: row.topAnchor),
            openButton.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            openButton.trailingAnchor.constraint(equalTo: labels.trailingAnchor),
        ]

        if canRemove {
            let removeButton = PeerMemberRemoveButton(member: member) { [weak self] contact in
                self?.confirmRemoveMember(contact)
            }
            removeButton.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(removeButton)
            constraints += [
                removeButton.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -2),
                removeButton.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                removeButton.widthAnchor.constraint(equalToConstant: 24),
                removeButton.heightAnchor.constraint(equalToConstant: 24),
                labels.trailingAnchor.constraint(lessThanOrEqualTo: removeButton.leadingAnchor, constant: -6),
            ]
        } else {
            constraints.append(labels.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor, constant: -4))
        }
        NSLayoutConstraint.activate(constraints)
        return row
    }

    private func buildMediaPane() {
        let messages = store.media[.media] ?? []
        guard !messages.isEmpty else { return }
        let columns = 3
        let spacing: CGFloat = 4
        var index = 0
        while index < messages.count {
            let rowStack = NSStackView()
            rowStack.orientation = .horizontal
            rowStack.distribution = .fillEqually
            rowStack.spacing = spacing
            for col in 0..<columns {
                let itemIndex = index + col
                if itemIndex < messages.count {
                    let message = messages[itemIndex]
                    let cell = PeerMediaTileView(message: message) { [weak self] msg in
                        self?.openMediaMessage(msg)
                    }
                    let task = cell.loadThumbnail()
                    if let task { mediaTasks.append(task) }
                    rowStack.addArrangedSubview(cell)
                } else {
                    let spacer = NSView()
                    rowStack.addArrangedSubview(spacer)
                }
            }
            paneStack.addArrangedSubview(rowStack)
            rowStack.widthAnchor.constraint(equalTo: paneStack.widthAnchor).isActive = true
            paneStack.setCustomSpacing(spacing, after: rowStack)
            index += columns
        }
    }

    private func buildFilesPane(_ messages: [ChatMessage]) {
        for message in messages {
            let icon =
                message.viewType == "Voice" ? "waveform" : message.viewType == "Audio" ? "music.note" : "doc.fill"
            let title =
                message.viewType == "Voice"
                ? message.sender.displayName : (message.fileName ?? String(localized: "File"))
            let detail = fileDetail(for: message)
            let row = makeResourceRow(icon: icon, letter: nil, title: title, detail: detail, accentDetail: false) {
                [weak self] in
                guard let self else { return }
                if message.viewType == "Webxdc" {
                    WebxdcWindow.open(session: session, accountId: accountId, message: message)
                } else {
                    openFileMessage(message)
                }
            }
            paneStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: paneStack.widthAnchor).isActive = true
        }
    }

    private func buildLinksPane() {
        for link in store.links {
            let host = link.url.host() ?? link.url.absoluteString
            let letter = String(host.replacingOccurrences(of: "www.", with: "").prefix(1)).uppercased()
            let row = makeResourceRow(
                icon: nil, letter: letter.isEmpty ? "?" : letter, title: host, detail: link.url.absoluteString,
                accentDetail: true
            ) {
                if MessageLinks.isAllowedExternal(link.url) { SystemActions.open(link.url) }
            }
            paneStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: paneStack.widthAnchor).isActive = true
        }
    }

    private func makeResourceRow(
        icon: String?, letter: String?, title: String, detail: String, accentDetail: Bool,
        action: @escaping @MainActor () -> Void
    ) -> NSView {
        let row = ClickableResourceRow(action: action)
        row.translatesAutoresizingMaskIntoConstraints = false
        row.heightAnchor.constraint(equalToConstant: 48).isActive = true

        let badge = NSView()
        badge.wantsLayer = true
        badge.layer?.cornerRadius = icon == nil ? 7 : 17
        badge.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        badge.translatesAutoresizingMaskIntoConstraints = false

        if let icon {
            let iv = NSImageView(image: NSImage(systemSymbolName: icon, accessibilityDescription: nil) ?? NSImage())
            iv.contentTintColor = .white
            iv.symbolConfiguration = .init(pointSize: 14, weight: .medium)
            iv.translatesAutoresizingMaskIntoConstraints = false
            badge.addSubview(iv)
            NSLayoutConstraint.activate([
                iv.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
                iv.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            ])
        } else if let letter {
            let lbl = NSTextField(labelWithString: letter)
            lbl.font = .systemFont(ofSize: 15, weight: .semibold)
            lbl.textColor = .white
            lbl.translatesAutoresizingMaskIntoConstraints = false
            badge.addSubview(lbl)
            NSLayoutConstraint.activate([
                lbl.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
                lbl.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            ])
        }

        let titleField = NSTextField(labelWithString: title)
        titleField.font = .systemFont(ofSize: 13, weight: .medium)
        titleField.lineBreakMode = .byTruncatingTail

        let detailField = NSTextField(labelWithString: detail)
        detailField.font = .systemFont(ofSize: 11)
        detailField.textColor = accentDetail ? .controlAccentColor : .secondaryLabelColor
        detailField.lineBreakMode = .byTruncatingTail

        let labels = NSStackView(views: [titleField, detailField])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 1
        labels.translatesAutoresizingMaskIntoConstraints = false

        row.addSubview(badge)
        row.addSubview(labels)
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 2),
            badge.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 34),
            badge.heightAnchor.constraint(equalToConstant: 34),

            labels.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 10),
            labels.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -4),
            labels.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])
        return row
    }

    private func fileDetail(for message: ChatMessage) -> String {
        let date = message.date.formatted(date: .abbreviated, time: .omitted)
        if message.viewType == "Voice", let duration = message.duration, duration > 0 {
            return "\(BubbleFormat.duration(seconds: duration / 1000)) · \(date)"
        }
        guard let bytes = message.fileBytes else { return date }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) + " · " + date
    }

    // MARK: Actions

    @objc private func closeTapped() { onClose?() }

    @objc private func tabChanged() {
        let index = segmentedControl.selectedSegment
        guard displayedPanes.indices.contains(index) else { return }
        selectedPane = displayedPanes[index]
        rebuildActivePane()
    }

    @objc private func muteActionTapped(_ sender: NSView) {
        guard let chat else { return }
        if chat.isMuted {
            Task { [weak self] in
                await self?.store.setMuted(seconds: 0)
                self?.reloadHeaderInfo()
            }
            return
        }
        let menu = NSMenu()
        addMuteMenuItem(to: menu, title: String(localized: "Mute for 1 Hour"), tag: 3600)
        addMuteMenuItem(to: menu, title: String(localized: "Mute for 8 Hours"), tag: 8 * 3600)
        addMuteMenuItem(to: menu, title: String(localized: "Mute for 2 Days"), tag: 2 * 86400)
        addMuteMenuItem(to: menu, title: String(localized: "Mute for 1 Week"), tag: 7 * 86400)
        menu.addItem(.separator())
        addMuteMenuItem(to: menu, title: String(localized: "Mute Forever"), tag: -1)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    private func addMuteMenuItem(to menu: NSMenu, title: String, tag: Int) {
        let item = NSMenuItem(title: title, action: #selector(applyMuteDuration(_:)), keyEquivalent: "")
        item.target = self
        item.tag = tag
        menu.addItem(item)
    }

    @objc private func applyMuteDuration(_ sender: NSMenuItem) {
        let seconds: Int64? = sender.tag < 0 ? nil : Int64(sender.tag)
        Task { [weak self] in
            await self?.store.setMuted(seconds: seconds)
            self?.reloadHeaderInfo()
        }
    }

    private func rebuildManagementActions(for chat: ChatInfo) {
        management.clear()
        if let peer, !chat.isSelfTalk, !chat.isDeviceChat {
            management.add(
                peer.isBlocked ? String(localized: "Unblock User") : String(localized: "Block User"),
                symbol: peer.isBlocked ? "hand.raised.slash" : "hand.raised", target: self,
                action: peer.isBlocked ? #selector(unblockPeer) : #selector(confirmBlockPeer))
        }
        if isGroup, chat.canSend == true {
            management.add(
                String(localized: "Leave Group"), symbol: "rectangle.portrait.and.arrow.right",
                target: self, action: #selector(confirmLeaveGroup))
        }
        management.add(
            String(localized: "Clear Messages"), symbol: "eraser", target: self, action: #selector(confirmClearHistory))
        management.add(String(localized: "Delete Chat"), symbol: "trash", target: self, action: #selector(confirmDeleteChat))
    }

    @objc private func confirmDeleteChat() {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Delete this chat and its messages from all your devices?")
        alert.addButton(withTitle: String(localized: "Delete Chat")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            Task {
                do {
                    _ = try await session.client.request("delete_chat", [accountId, chatId], as: CoreNull.self)
                    if view.window === window { onDeleted?() }
                } catch {
                    showError(error.localizedDescription)
                }
            }
        }
    }

    @objc private func showInviteQR() {
        guard let chat else { return }
        presentAsSheet(
            QRCodeSheetController(
                client: session.client, accountId: accountId,
                mode: .chatInvite(chatId: chatId, chatName: chat.name)))
    }

    @objc private func copyInviteLink() {
        Task { [weak self] in
            guard let self else { return }
            do {
                let qr = try await self.store.inviteQR()
                SystemActions.copy(qr)
            } catch {
                self.showError(error.localizedDescription)
            }
        }
    }

    // MARK: Group photo

    @objc private func choosePhotoSource(_ sender: NSView) {
        guard let chat, store.photoChange == nil else { return }
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: String(localized: "Choose Photo…"), action: #selector(choosePhoto), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: String(localized: "Take Photo…"), action: #selector(takePhoto), keyEquivalent: ""))
        if chat.profileImage != nil {
            menu.addItem(
                NSMenuItem(title: String(localized: "Remove Photo"), action: #selector(confirmRemovePhoto), keyEquivalent: ""))
        }
        for item in menu.items { item.target = self }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.isFlipped ? sender.bounds.height + 4 : -4), in: sender)
    }

    @objc private func choosePhoto() {
        guard let window = view.window else { return }
        if let staged = Snapshot.stagedMedia { return cropPhoto(.file(staged)) }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.cropPhoto(.file(url))
        }
    }

    @objc private func takePhoto() {
        guard let window = view.window else { return }
        let sheet = ChatCameraSheet(photoOnly: true)
        window.beginSheet(sheet) { [weak self] response in
            guard response == .OK, let source = sheet.source else { return }
            // The camera sheet is still attached here; the editor opens on the next turn.
            Task { @MainActor [weak self] in self?.cropPhoto(source) }
        }
    }

    private func cropPhoto(_ source: ChatAttachmentSource) {
        Task { [weak self] in
            guard let image = await Self.photo(from: source) else {
                self?.showError(String(localized: "Couldn't read that image."))
                return
            }
            guard let self, let window = self.view.window, window.attachedSheet == nil else { return }
            let key = AppearanceSettings.chatKey(accountId: self.accountId, chatId: self.chatId)
            let dark = self.view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let editor = ChatImageEditor(
                image: image, theme: AppearanceStore.shared.theme(isDark: dark, chat: key), accent: .controlAccentColor,
                round: true)
            guard await window.beginSheet(editor) == .OK, let edit = editor.result else { return }
            guard let cropped = await Self.cropped(image, quarterTurns: edit.quarterTurns, crop: edit.crop),
                let file = await ProfileSettingsViewController.prepareAvatarJPEG(from: cropped)
            else {
                self.showError(String(localized: "Couldn't read that image."))
                return
            }
            await self.changePhoto(cropped, path: file.path)
            await Self.remove(file)
        }
    }

    @objc private func confirmRemovePhoto() {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Remove photo?")
        alert.addButton(withTitle: String(localized: "Remove")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            Task { [weak self] in await self?.changePhoto(nil, path: nil) }
        }
    }

    /// The header shows the change at once (`avatarLoop`); a failure brings the previous avatar back.
    private func changePhoto(_ image: CGImage?, path: String?) async {
        showError("")
        do {
            try await store.changePhoto(image, path: path)
            reloadHeaderInfo()
        } catch {
            showError(error.localizedDescription)
        }
    }

    /// The new or kept avatar, dimmed under a spinner while core saves a change.
    private func applyAvatar() {
        guard let chat else { return }
        let change = store.photoChange
        avatarView.show(chat)
        if let change { avatarView.showPicture(change.image) }
        let saving = change.map { !$0.isSaved } ?? false
        photoBusy.isHidden = !saving
        if saving { photoSpinner.startAnimation(nil) } else { photoSpinner.stopAnimation(nil) }
        let title =
            (change.map { $0.image != nil } ?? (chat.profileImage != nil))
            ? String(localized: "Change Photo") : String(localized: "Set Photo")
        photoButton.title = title
        avatarButton.setAccessibilityLabel(title)
        avatarButton.isEnabled = change == nil
        photoButton.isEnabled = change == nil
    }

    @concurrent private static func photo(from source: ChatAttachmentSource) async -> CGImage? {
        let image: CGImageSource? =
            switch source {
            case .file(let url): CGImageSourceCreateWithURL(url as CFURL, nil)
            case .image(let data, _): CGImageSourceCreateWithData(data as CFData, nil)
            case .capturedMovie: nil
            }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
        ]
        return image.flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
    }

    @concurrent private static func cropped(_ image: CGImage, quarterTurns: Int, crop: CGRect) async -> CGImage? {
        ChatAttachmentSource.edited(image, quarterTurns: quarterTurns, crop: crop)
    }

    @concurrent private static func remove(_ file: URL) async { try? FileManager.default.removeItem(at: file) }

    @objc private func editName() {
        guard let chat, let window = view.window else { return }
        let currentName = (chat.chatType == "Single" ? peer?.displayName : chat.name) ?? chat.name
        let alert = NSAlert()
        alert.messageText =
            isGroup
            ? String(localized: "Edit Group Name")
            : isChannel ? String(localized: "Edit Channel Name") : String(localized: "Edit Contact")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = currentName
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "Save"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != currentName else { return }
            Task { [weak self] in
                guard let self else { return }
                do {
                    if self.isGroup || self.isChannel {
                        try await self.store.renameChat(trimmed)
                    } else if let peer = self.peer {
                        try await self.store.renameContact(peer.id, to: trimmed)
                    }
                    self.reloadHeaderInfo()
                } catch {
                    self.showError(error.localizedDescription)
                }
            }
        }
    }

    @objc private func addMemberTapped() {
        let existing = Set(store.members.map(\.id))
        let picker = ContactPickerSheetController(client: session.client, accountId: accountId, excluding: existing) {
            [weak self] contact in
            guard let self else { return }
            Task { [weak self] in
                guard let self else { return }
                do {
                    try await self.store.addMember(contact.id)
                    self.reloadHeaderInfo()
                } catch {
                    self.showError(error.localizedDescription)
                }
            }
        }
        presentAsSheet(picker)
    }

    private func confirmRemoveMember(_ member: PeerContact) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Remove \(member.displayName) from this group?")
        let remove = alert.addButton(withTitle: String(localized: "Remove"))
        remove.hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            Task { [weak self] in
                guard let self else { return }
                do {
                    try await self.store.removeMember(member.id)
                    self.reloadHeaderInfo()
                } catch {
                    self.showError(error.localizedDescription)
                }
            }
        }
    }

    private func openMemberChat(_ member: PeerContact) {
        guard member.id != 1 else { return }
        Task { [weak self] in
            guard let self else { return }
            if let chatId = try? await self.session.client.request(
                "create_chat_by_contact_id", [self.accountId, member.id], as: Int.self)
            {
                self.onOpenChat?(chatId, nil)
            }
        }
    }

    /// Received files are never handed to other apps from here: the chat shows them in its Quick Look preview.
    private func openMediaMessage(_ message: ChatMessage) { onOpenChat?(chatId, message.id) }

    private func openFileMessage(_ message: ChatMessage) { onOpenChat?(chatId, message.id) }

    @objc private func confirmClearHistory() {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Delete all messages in this chat?")
        let clear = alert.addButton(withTitle: String(localized: "Clear Messages"))
        clear.hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            Task { [weak self] in
                await self?.store.clearHistory()
                self?.reloadHeaderInfo()
            }
        }
    }

    @objc private func confirmBlockPeer() {
        guard let peer, let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Block \(peer.displayName)?")
        let block = alert.addButton(withTitle: String(localized: "Block User"))
        block.hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            Task { [weak self] in
                await self?.store.setBlocked(peer, true)
                self?.reloadHeaderInfo()
            }
        }
    }

    @objc private func unblockPeer() {
        guard let peer else { return }
        Task { [weak self] in
            await self?.store.setBlocked(peer, false)
            self?.reloadHeaderInfo()
        }
    }

    @objc private func confirmLeaveGroup() {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Leave this group?")
        let leave = alert.addButton(withTitle: String(localized: "Leave Group"))
        leave.hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            Task { [weak self] in
                await self?.store.leaveGroup()
                self?.reloadHeaderInfo()
                self?.onChatLeft?()
            }
        }
    }

    private func showError(_ message: String) {
        errorLabel.stringValue = message
        errorLabel.isHidden = message.isEmpty
    }
}

// MARK: - Inspector Helper Views

/// Rounded quick-action card (icon above label) for the Peer Info inspector.
@MainActor
private final class InspectorActionCard: NSControl {
    private let titleText: String
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var isPressed = false { didSet { updateAppearance() } }

    init(title: String, symbol: String, target: AnyObject, action: Selector) {
        self.titleText = title
        super.init(frame: .zero)
        self.target = target
        self.action = action
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1

        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        iconView.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        iconView.contentTintColor = .controlAccentColor

        label.stringValue = title
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail

        let stack = NSStackView(views: [iconView, label])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 48),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityTitle(title)
        setAccessibilityLabel(title)
        updateAppearance()
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        updateAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        let base = NSColor.controlBackgroundColor
        layer?.backgroundColor = (isPressed ? base.blended(withFraction: 0.14, of: .labelColor) ?? base : base).cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
        alphaValue = isPressed ? 0.8 : 1.0
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        if inside, let action {
            sendAction(action, to: target)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let action else { return false }
        return sendAction(action, to: target)
    }
}

@MainActor
private final class FlippedContentView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class CopyActionButton: NSButton {
    private let value: String
    private var feedbackTask: Task<Void, Never>?

    init(value: String) {
        self.value = value
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: String(localized: "Copy"))
        symbolConfiguration = .init(pointSize: 12, weight: .regular)
        isBordered = false
        toolTip = String(localized: "Copy")
        target = self
        action = #selector(copyValue)
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit { feedbackTask?.cancel() }

    @objc private func copyValue() {
        SystemActions.copy(value)
        image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: String(localized: "Copied"))
        contentTintColor = .systemGreen
        feedbackTask?.cancel()
        feedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.2)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: String(localized: "Copy"))
            self.contentTintColor = nil
        }
    }
}

@MainActor
private final class PeerMemberActionButton: NSButton {
    private let member: PeerContact
    private let handler: @MainActor (PeerContact) -> Void

    init(member: PeerContact, handler: @escaping @MainActor (PeerContact) -> Void) {
        self.member = member
        self.handler = handler
        super.init(frame: .zero)
        isBordered = false
        title = ""
        target = self
        action = #selector(tapped)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func tapped() { handler(member) }
}

@MainActor
private final class PeerMemberRemoveButton: NSButton {
    private let member: PeerContact
    private let handler: @MainActor (PeerContact) -> Void

    init(member: PeerContact, handler: @escaping @MainActor (PeerContact) -> Void) {
        self.member = member
        self.handler = handler
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: "minus.circle", accessibilityDescription: String(localized: "Remove"))
        symbolConfiguration = .init(pointSize: 13, weight: .regular)
        contentTintColor = .secondaryLabelColor
        isBordered = false
        toolTip = String(localized: "Remove from Group")
        target = self
        action = #selector(tapped)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func tapped() { handler(member) }
}

@MainActor
private final class ClickableResourceRow: NSView {
    private let action: @MainActor () -> Void

    init(action: @escaping @MainActor () -> Void) {
        self.action = action
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) { action() }
    }
}

@MainActor
private final class PeerMediaTileView: NSView {
    private let message: ChatMessage
    private let onTap: @MainActor (ChatMessage) -> Void
    private let imageLayer = CALayer()
    private let durationLabel = NSTextField(labelWithString: "")

    init(message: ChatMessage, onTap: @escaping @MainActor (ChatMessage) -> Void) {
        self.message = message
        self.onTap = onTap
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.25).cgColor
        imageLayer.contentsGravity = .resizeAspectFill
        layer?.addSublayer(imageLayer)

        if let file = message.file, let cached = BubbleImageCache.cached(file) {
            imageLayer.contents = cached.image
        }
        if message.viewType == "Video", let ms = message.duration, ms > 0 {
            durationLabel.stringValue = BubbleFormat.duration(seconds: ms / 1000)
            durationLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
            durationLabel.textColor = .white
            durationLabel.wantsLayer = true
            durationLabel.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
            durationLabel.layer?.cornerRadius = 4
            durationLabel.translatesAutoresizingMaskIntoConstraints = false
            addSubview(durationLabel)
            NSLayoutConstraint.activate([
                durationLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                durationLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            ])
        }
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalTo: widthAnchor).isActive = true
    }

    required init?(coder: NSCoder) { nil }

    func loadThumbnail() -> Task<Void, Never>? {
        guard let file = message.file, imageLayer.contents == nil else { return nil }
        let isVideo = message.viewType == "Video"
        return Task { [weak self] in
            let entry = await BubbleImageCache.load(file, isVideo: isVideo)
            guard let self, !Task.isCancelled, self.message.file == file, let entry else { return }
            self.imageLayer.contents = entry.image
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        CATransaction.commit()
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) { onTap(message) }
    }
}
