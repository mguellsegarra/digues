import SwiftUI

struct ComposerAccessory: View {
    let mode: ComposerMode
    let close: () -> Void
    @Environment(\.diguesTheme) private var theme

    private var isEdit: Bool { if case .edit = mode { true } else { false } }

    var body: some View {
        let message = mode.message
        let name = message.overrideSenderName ?? message.sender.displayName
        // Reply panel: 52pt tall, 2x38pt line from y 8, 14pt title at y 10 and the text 1pt under it.
        HStack(alignment: .top, spacing: 0) {
            Capsule().fill(theme.accent)
                .frame(width: 2, height: 38)
                .padding(.leading, 12)
                .padding(.top, 8)
            VStack(alignment: .leading, spacing: 0) {
                Text(isEdit ? "Edit Message" : "Reply to \(name)")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.accent)
                    .padding(.bottom, 1)
                Text(
                    message.text.isEmpty
                        ? (message.fileName ?? message.kindName ?? String(localized: "Message"))
                        : MessageMarkup.preview(message.text)
                )
                .font(.system(size: 14))
                .foregroundStyle(theme.composer.inputText)
            }
            .lineLimit(1)
            .padding(.top, 10)
            .padding(.leading, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: close) {
                Image(systemName: "xmark").resizable().scaledToFit().frame(width: 12, height: 12)
                    .foregroundStyle(theme.composer.inputText.opacity(0.5))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
            .accessibilityLabel(isEdit ? "Cancel editing" : "Cancel reply")
        }
        .frame(height: 52, alignment: .top)
    }
}
