import Chatmail
import SwiftUI

/// A webxdc app in a chat: its icon, name and summary, and the button that opens it.
struct WebxdcBubbleRow<Meta: View>: View {
    let message: ChatMessage
    let showsMeta: Bool
    @ViewBuilder let meta: Meta
    @Environment(\.diguesTheme) private var theme
    @Environment(\.chatActions) private var actions

    private var isOutgoing: Bool { message.isOutgoing }
    private var state: String { message.downloadState ?? "Done" }
    private var needsDownload: Bool { state == "Available" || state == "Failure" }
    private var info: WebxdcInfo? { WebxdcStore.shared.info(accountId: actions.accountId, messageId: message.id) }

    /// The file name stands in until core answers, so the title keeps its line.
    private var title: String { info?.title ?? ((message.fileName ?? "") as NSString).deletingPathExtension }
    private var subtitle: String { info?.summary ?? String(localized: "App") }
    private var buttonTitle: LocalizedStringKey { state == "InProgress" ? "Downloading…" : needsDownload ? "Download" : "Open" }

    private var control: Color { isOutgoing ? theme.bubbles.outgoingAccentControl : theme.bubbles.incomingAccentText }
    /// White controls (Day outgoing) carry the bubble colour inside, as cut-out glyphs.
    private var glyph: Color { control == Color(hex: 0xFFFFFF) ? theme.bubbles.outgoingFill : .white }

    private var isDiguesPoll: Bool { PollSchema.isDiguesPoll(info) }
    private var pollState: PollState? {
        guard isDiguesPoll else { return nil }
        return PollStore.shared.state(accountId: actions.accountId, messageId: message.id)
    }

    var body: some View {
        Group {
            if let info, let pollState, !needsDownload, state != "InProgress" {
                PollBubbleRow(message: message, info: info, state: pollState, showsMeta: showsMeta) { meta }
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
    }

    private var genericBubble: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                WebxdcIcon(
                    image: WebxdcStore.shared.icon(accountId: actions.accountId, messageId: message.id), name: title, size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                        .foregroundStyle(isOutgoing ? theme.bubbles.outgoingFileTitle : theme.bubbles.incomingFileTitle)
                    Text(subtitle).font(.subheadline)
                        .foregroundStyle(
                            isOutgoing ? theme.bubbles.outgoingFileDescription : theme.bubbles.incomingFileDescription)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            Text(buttonTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(glyph)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(control, in: .capsule)
                .padding(.top, 12)
            if showsMeta {
                meta.frame(maxWidth: .infinity, alignment: .trailing).padding(.top, 4)
            }
        }
        .frame(minWidth: 232)
        .contentShape(Rectangle())
        .onTapGesture { needsDownload ? actions.download(message) : actions.openWebxdc(message) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
