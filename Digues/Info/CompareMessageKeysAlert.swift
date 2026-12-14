import SwiftUI

/// What the Compare Message Keys alert shows once the keys are read.
enum MessageKeyComparisonAlert {
    case loaded(MessageKeyComparison.Result)
    case unavailable

    init(_ result: MessageKeyComparison.Result?) {
        self = result.map(Self.loaded) ?? .unavailable
    }
}

extension View {
    func compareMessageKeysAlert(_ item: Binding<MessageKeyComparisonAlert?>) -> some View {
        diguesAlert(item: item) { content in
            switch content {
            case let .loaded(result):
                DiguesAlertModel(
                    title: String(localized: "Compare Message Keys"),
                    message: String(
                        localized:
                            "Ask your contact to open Compare Message Keys. Compare the emojis in order in person or over a separate trusted channel."
                    ),
                    layout: .automatic,
                    actions: [DiguesAlertAction("Close", id: "close")],
                    accessory: AnyView(MessageKeyEmojiCode(result: result))
                )
            case .unavailable:
                DiguesAlertModel(
                    title: String(localized: "Compare Message Keys"),
                    message: String(localized: "Encryption keys are unavailable for this chat."),
                    layout: .automatic,
                    actions: [DiguesAlertAction("Close", id: "close")]
                )
            }
        }
    }
}

private struct MessageKeyEmojiCode: View {
    let result: MessageKeyComparison.Result
    @State private var showsFingerprints = false
    @Environment(\.diguesTheme) private var theme

    /// A cell's id is its position in the code: the same emoji may appear twice.
    private struct Cell: Identifiable {
        let id: Int
        let emoji: String
    }

    private var rows: [[Cell]] {
        let emojis = result.emojiCode.split(whereSeparator: \.isWhitespace).map(String.init)
        let cells = emojis.enumerated().map { Cell(id: $0.offset, emoji: $0.element) }
        return stride(from: 0, to: cells.count, by: 5).map { Array(cells[$0..<min($0 + 5, cells.count)]) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(horizontalSpacing: 0, verticalSpacing: 10) {
                ForEach(rows, id: \.first?.id) { row in
                    GridRow {
                        ForEach(row) { cell in
                            Text(verbatim: cell.emoji)
                                .font(DiguesFont(size: 34))
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: result.emojiCode))

            Button {
                withAnimation(.easeOut(duration: 0.2)) { showsFingerprints.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text("Full fingerprints")
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .rotationEffect(.degrees(showsFingerprints ? 90 : 0))
                }
                .font(DiguesTypography.listSectionFooter)
                .foregroundStyle(theme.list.secondaryText)
            }
            .buttonStyle(.pressDim)

            if showsFingerprints {
                Text(verbatim: result.fingerprints.joined(separator: "\n\n"))
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(theme.list.primaryText)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
