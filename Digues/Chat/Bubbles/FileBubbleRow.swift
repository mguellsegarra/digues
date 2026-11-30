import Chatmail
import SwiftUI

/// Document row: 44pt accent circle, 8pt gap, regular 16 name over monospaced 13 size
/// `meta` (the date) takes its own line, riding 10pt up into the row.
struct FileBubbleRow<Meta: View>: View {
    let message: ChatMessage
    @ViewBuilder let meta: Meta
    @Environment(\.diguesTheme) private var theme
    @Environment(\.chatActions) private var actions

    private var isOutgoing: Bool { message.isOutgoing }
    private var state: String { message.downloadState ?? "Done" }
    private var needsDownload: Bool { state == "Available" || state == "Failure" }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            icon
            FileTextLayout {
                Text(message.fileName ?? "File")
                    .font(.system(size: 16))
                    .foregroundStyle(isOutgoing ? theme.bubbles.outgoingFileTitle : theme.bubbles.incomingFileTitle)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(description)
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(isOutgoing ? theme.bubbles.outgoingFileDescription : theme.bubbles.incomingFileDescription)
                    .lineLimit(1)
                meta
            }
        }
        .padding(.leading, 3)
        .contentShape(Rectangle())
        .onTapGesture { needsDownload ? actions.download(message) : actions.openFile(message) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var description: String {
        if state == "InProgress" { return "Downloading…" }
        return BubbleFormat.fileSize(message.fileBytes) ?? (message.viewType == "Webxdc" ? "App" : "")
    }

    private var control: Color { isOutgoing ? theme.bubbles.outgoingAccentControl : theme.bubbles.incomingAccentText }
    /// White controls (Day outgoing) carry the bubble colour inside, as cut-out glyphs.
    private var glyph: Color { control == Color(hex: 0xFFFFFF) ? theme.bubbles.outgoingFill : .white }

    private var icon: some View {
        Circle()
            .fill(control)
            .frame(width: 44, height: 44)
            .overlay {
                if state == "InProgress" {
                    ProgressView().tint(glyph)
                } else if needsDownload {
                    Image(systemName: "arrow.down").font(.system(size: 20, weight: .semibold)).foregroundStyle(glyph)
                } else if message.viewType == "Audio" {
                    // Music plays inline (.play icon); other files get the document glyph.
                    Image(systemName: "play.fill").font(.system(size: 20)).foregroundStyle(glyph).offset(x: 1.5)
                } else {
                    Image(systemName: "doc.fill").font(.system(size: 18)).foregroundStyle(glyph)
                }
            }
    }
}

/// Name over size, the optional date right-aligned on a line of its own under the 44pt row (the status
/// offset of -10). Sized to its content (never stretched), so the bubble is as wide as the longer line.
struct FileTextLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let f = frames(width: proposal.width ?? .greatestFiniteMagnitude, subviews: subviews)
        return CGSize(width: f.width, height: f.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let f = frames(width: bounds.width, subviews: subviews)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY + f.top), proposal: ProposedViewSize(width: bounds.width, height: nil))
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + f.top + f.title.height - 1), proposal: ProposedViewSize(width: f.description.width, height: nil))
        if subviews.count > 2 {
            subviews[2].place(at: CGPoint(x: bounds.maxX - f.meta.width, y: bounds.minY + f.rowHeight - Self.metaOverlap), proposal: .unspecified)
        }
    }

    /// Title and size centred on the 44pt control.
    static let metaOverlap: CGFloat = 10

    private func frames(width: CGFloat, subviews: Subviews) -> (title: CGSize, description: CGSize, meta: CGSize, width: CGFloat, height: CGFloat, top: CGFloat, rowHeight: CGFloat) {
        let meta = subviews.count > 2 ? subviews[2].sizeThatFits(.unspecified) : .zero
        let title = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        let description = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
        let w = min(width, max(title.width, description.width, meta.width))
        let textHeight = title.height - 1 + description.height
        let rowHeight = max(44, textHeight)
        let height = rowHeight + (meta.height > 0 ? meta.height - Self.metaOverlap : 0)
        return (title, description, meta, w, height, ((rowHeight - textHeight) / 2).rounded(.down), rowHeight)
    }
}
