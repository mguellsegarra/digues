import Chatmail
import SwiftUI

/// Document title and transfer state beside a 44pt control, with the date at the bubble's trailing edge.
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
            FileTextLayout(hasFileSize: message.fileBytes != nil) {
                // The size line starts 1pt above the title's bottom.
                VStack(alignment: .leading, spacing: -1) {
                    Text(message.fileName ?? String(localized: "File"))
                        .font(DiguesSystemFont.font(size: 16))
                        .foregroundStyle(isOutgoing ? theme.bubbles.outgoingFileTitle : theme.bubbles.incomingFileTitle)
                    if let description {
                        Text(description)
                            .font(DiguesSystemFont.font(size: 13, monospacedDigit: true))
                            .foregroundStyle(
                                isOutgoing ? theme.bubbles.outgoingFileDescription : theme.bubbles.incomingFileDescription)
                    }
                }
                .lineLimit(1)
                .truncationMode(.middle)
                meta
            }
        }
        // Align the trailing timestamp 11pt from the bubble edge.
        .padding(.leading, 3)
        .padding(.trailing, -1)
        .contentShape(Rectangle())
        .onTapGesture { needsDownload ? actions.download(message) : actions.openFile(message) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var description: String? {
        if state == "InProgress" { return FileTextLayout.downloadingLabel }
        return BubbleFormat.fileSize(message.fileBytes) ?? (message.viewType == "Webxdc" ? String(localized: "App") : nil)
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
                } else if MarkdownDocument.isMarkdownFile(
                    fileName: message.fileName, file: message.file, mime: message.fileMime)
                {
                    Image(systemName: "doc.richtext.fill")
                        .resizable().scaledToFit().frame(width: 17, height: 21).foregroundStyle(glyph)
                } else {
                    Image(systemName: "doc.fill").resizable().scaledToFit().frame(width: 16, height: 20).foregroundStyle(glyph)
                }
            }
            .accessibilityHidden(true)
    }
}

private struct FileTextLayout: Layout {
    let hasFileSize: Bool
    static let downloadingLabel = String(localized: "Downloading…")

    // Reserve a pair of byte counts, or the download label when the message carries no size.
    private static let transferWidth = labelWidth("888.8 MB / 888.8 MB")
    private static let unknownSizeWidth = labelWidth(downloadingLabel)

    private static func labelWidth(_ text: String) -> CGFloat {
        let font = DiguesSystemFont.uiFont(size: 13, weight: .regular, monospacedDigit: true)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil }
        let labels = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        let date = subviews.dropFirst().first?.sizeThatFits(.unspecified) ?? .zero
        let idealWidth = max(labels.width, date.width, hasFileSize ? Self.transferWidth : Self.unknownSizeWidth)
        return CGSize(
            width: width ?? idealWidth, height: max(44, labels.height) + max(0, date.height - 10) + dateDrop(labels, date))
    }

    /// A date wider than the labels (counting its 5pt lead and the 3pt control shift) drops 6pt and grows the row.
    private func dateDrop(_ labels: CGSize, _ date: CGSize) -> CGFloat {
        date.width > 0 && date.width + 8 > max(labels.width, hasFileSize ? Self.transferWidth : Self.unknownSizeWidth) ? 6 : 0
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let labelProposal = ProposedViewSize(width: bounds.width, height: nil)
        let labelSize = subviews[0].sizeThatFits(labelProposal)
        let labelHeight = labelSize.height
        let rowHeight = max(44, labelHeight)
        let drop = dateDrop(labelSize, subviews.dropFirst().first?.sizeThatFits(.unspecified) ?? .zero)
        let labelY = bounds.minY + floor((rowHeight - labelHeight) / 2)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: labelY), proposal: labelProposal)

        // The date paints 8pt into the outer file padding without making the bubble taller.
        subviews.dropFirst().first?.place(
            at: CGPoint(x: bounds.maxX, y: bounds.minY + rowHeight - 2 + drop),
            anchor: .topTrailing, proposal: .unspecified)
    }
}
