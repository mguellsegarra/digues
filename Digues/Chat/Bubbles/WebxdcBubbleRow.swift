import Chatmail
import SwiftUI

/// A webxdc app in a chat: its icon, name and summary, and the button that opens it.
struct WebxdcBubbleRow<Meta: View>: View {
    let message: ChatMessage
    let maxWidth: CGFloat
    let showsMeta: Bool
    @ViewBuilder let meta: Meta
    @Environment(\.diguesTheme) private var theme
    @Environment(\.chatActions) private var actions

    private var isOutgoing: Bool { message.isOutgoing }
    private var state: String { message.downloadState ?? "Done" }
    private var needsDownload: Bool { state == "Available" || state == "Failure" }
    private var info: WebxdcInfo? { WebxdcStore.shared.info(accountId: actions.accountId, messageId: message.id) }

    /// The file name stands in until core answers, so the title keeps its line. A sticker pack shows its app name,
    /// which names the part of a split pack ("Animated Emoji 2 of 4") like its file name does.
    private var title: String {
        if isStickerPack { return info?.title ?? String((message.fileName ?? "").dropLast(".stickers.xdc".count)) }
        return info?.title ?? ((message.fileName ?? "") as NSString).deletingPathExtension
    }
    private var subtitle: String {
        if isStickerPack {
            return stickerPack?.pack.map { String(localized: "\($0.stickers.count) Stickers") }
                ?? String(localized: "Sticker Pack")
        }
        if let catalog = stickerCatalog?.catalog {
            return String(localized: "\(catalog.entries.count) Packs")
        }
        return info?.summary ?? String(localized: "App")
    }
    private var buttonTitle: LocalizedStringKey {
        if state == "InProgress" { return "Downloading…" }
        if needsDownload { return "Download" }
        if isStickerPack {
            switch stickerPack {
            case .added: return "Added"
            case .update: return "Update"
            case .adding: return "Adding…"
            case .updating: return "Updating…"
            case .ready, .addFailed, nil: return "Add Stickers"
            case .failed: return "Open"
            }
        }
        return "Open"
    }

    private var isStickerPackAdded: Bool {
        guard isStickerPack, !needsDownload, state != "InProgress" else { return false }
        if case .added = stickerPack { return true }
        return false
    }

    private var control: Color { isOutgoing ? theme.bubbles.outgoingAccentControl : theme.bubbles.incomingAccentText }
    /// White controls carry the bubble colour inside; tinted capsules pick dark or light ink by WCAG contrast.
    private var glyph: Color {
        control == Color(hex: 0xFFFFFF) ? theme.bubbles.outgoingFill : DiguesTheme.textColor(over: [control])
    }

    /// The file name is known on the first frame; a pack's one button keeps its place through the download and the check.
    private var isStickerPack: Bool { StickerPackInstall.isPack(message.fileName) }
    /// The pack is checked once its file is here.
    private var stickerPackKey: StickerPackInstall.Key? {
        isStickerPack && !needsDownload && state != "InProgress"
            ? StickerPackInstall.Key(accountId: actions.accountId, messageId: message.id) : nil
    }
    private var stickerPack: StickerPackInstall.State? {
        StickerPackInstall.shared.state(accountId: actions.accountId, messageId: message.id)
    }

    /// Faded until the pack is checked.
    private var stickerPackTitle: LocalizedStringKey { StickerPackInstall.title(for: stickerPack) }
    /// A downloaded pack that passed the checks opens its preview.
    private var previewsStickerPack: Bool { stickerPackKey != nil && stickerPack?.pack != nil }

    private var canAddStickerPack: Bool { stickerPack?.canAdd == true }

    private var isStickerCatalogCandidate: Bool {
        !isStickerPack && StickerCatalogStore.isCandidate(fileName: message.fileName, infoName: info?.name)
    }
    private var stickerCatalogKey: StickerCatalogStore.Key? {
        isStickerCatalogCandidate && !needsDownload && state != "InProgress"
            ? StickerCatalogStore.Key(accountId: actions.accountId, messageId: message.id) : nil
    }
    private var stickerCatalog: StickerCatalogStore.State? {
        StickerCatalogStore.shared.state(accountId: actions.accountId, messageId: message.id)
    }

    private var isDiguesPoll: Bool { PollSchema.isDiguesPoll(info) }
    private var pollState: PollState? {
        guard isDiguesPoll else { return nil }
        return PollStore.shared.state(accountId: actions.accountId, messageId: message.id)
    }

    var body: some View {
        Group {
            if let info, let pollState, !needsDownload, state != "InProgress" {
                PollBubbleRow(message: message, info: info, state: pollState, maxWidth: maxWidth, showsMeta: showsMeta) {
                    meta
                }
                .id(message.id)
            } else {
                genericBubble
            }
        }
        .task(id: message.id) {
            await WebxdcStore.shared.load(accountId: actions.accountId, messageId: message.id)
            if PollSchema.isDiguesPoll(WebxdcStore.shared.info(accountId: actions.accountId, messageId: message.id)) {
                await PollStore.shared.load(accountId: actions.accountId, messageId: message.id)
            }
        }
        .task(id: stickerPackKey) {
            if stickerPackKey != nil { await actions.loadStickerPack(message) }
        }
        .task(id: stickerCatalogKey) {
            if stickerCatalogKey != nil { await actions.loadStickerCatalog(message) }
        }
    }

    private var genericBubble: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if isStickerPack {
                    stickerPackIcon.frame(width: 56, height: 56).accessibilityHidden(true)
                } else {
                    WebxdcIcon(
                        image: WebxdcStore.shared.icon(accountId: actions.accountId, messageId: message.id), name: title,
                        size: 56,
                        isOutgoing: isOutgoing
                    )
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(DiguesFont(size: 17, weight: .semibold))
                        .foregroundStyle(isOutgoing ? theme.bubbles.outgoingFileTitle : theme.bubbles.incomingFileTitle)
                    Text(subtitle).font(DiguesFont(size: 15))
                        .foregroundStyle(
                            isOutgoing ? theme.bubbles.outgoingFileDescription : theme.bubbles.incomingFileDescription)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            // A checked pack opens its preview, where it is added; its gallery app is in the message menu.
            capsule(Text(buttonTitle), checked: isStickerPackAdded).padding(.top, 12)
            if showsMeta {
                meta.frame(maxWidth: .infinity, alignment: .trailing).padding(.top, 4)
            }
        }
        .frame(minWidth: min(232, max(0, maxWidth)))
        .contentShape(Rectangle())
        .onTapGesture(perform: openOrPreview)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        // The pack's state (Adding…, Stickers Added) is read here; the bubble shows it only in the preview.
        .accessibilityValue(isStickerPack && stickerPackKey != nil ? Text(stickerPackTitle) : Text(verbatim: ""))
        .accessibilityAction { openOrPreview() }
        .accessibilityActions {
            if canAddStickerPack {
                Button(stickerPackTitle) { actions.addStickerPack(message) }
            }
        }
    }

    /// A pack or catalog still being checked waits rather than flashing the web app for a moment.
    private func openOrPreview() {
        if stickerPackKey != nil, stickerPack == nil { return }
        if previewsStickerPack {
            actions.previewStickerPack(message)
            return
        }
        if stickerCatalogKey != nil {
            if stickerCatalog == nil { return }
            if let catalog = stickerCatalog?.catalog {
                actions.openStickerCatalog(message, catalog)
                return
            }
        }
        open()
    }

    /// The pack's cover, animated once it is checked and cached; until then its icon, which is the cover's first frame
    /// drawn the same way, so the swap shows no jump.
    @ViewBuilder private var stickerPackIcon: some View {
        let cover = StickerPackInstall.coverKey(accountId: actions.accountId, messageId: message.id)
        if stickerPack?.pack?.cover != nil, LottieSticker.cached(cover) != nil {
            LottieStickerView(path: cover, motion: .grid)
        } else if let icon = WebxdcStore.shared.icon(accountId: actions.accountId, messageId: message.id) {
            Image(uiImage: icon).resizable().scaledToFit()
        } else {
            Color.clear
        }
    }

    private func capsule(_ text: Text, checked: Bool = false) -> some View {
        HStack(spacing: 5) {
            if checked {
                Image(systemName: "checkmark")
                    .accessibilityHidden(true)
            }
            text
        }
        .font(DiguesFont(size: 15, weight: .semibold))
        .foregroundStyle(checked ? control : glyph)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 36)
        .background(checked ? control.opacity(0.16) : control, in: .capsule)
    }

    private func open() { needsDownload ? actions.download(message) : actions.openWebxdc(message) }
}
