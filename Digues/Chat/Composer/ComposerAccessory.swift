import SwiftUI

struct ComposerAccessory: View {
    let mode: ComposerMode
    let close: () -> Void
    @Environment(\.diguesTheme) private var theme

    private var isEdit: Bool { if case .edit = mode { true } else { false } }

    var body: some View {
        let message = mode.message
        let name = message.overrideSenderName ?? message.sender.displayName
        // Reply panel: 45pt tall, 2pt line from y 8, title at y 7 and text at y 25, both 15pt.
        HStack(alignment: .top, spacing: 0) {
            Capsule().fill(theme.accent)
                .frame(width: 2, height: 35)
                .padding(.leading, 12)
                .padding(.top, 8)
            VStack(alignment: .leading, spacing: 0) {
                Text(isEdit ? "Edit Message" : "Reply to \(name)")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(theme.accent)
                    .frame(height: 18, alignment: .top)
                Text(message.text.isEmpty ? (message.fileName ?? message.viewType) : message.text)
                    .font(.system(size: 15))
                    .foregroundStyle(theme.composer.inputText)
            }
            .lineLimit(1)
            .padding(.top, 7)
            .padding(.leading, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: close) {
                Image(systemName: "xmark").resizable().scaledToFit().frame(width: 12, height: 12)
                    .foregroundStyle(theme.composer.inputText.opacity(0.5))
                    .frame(width: 44, height: 45)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
            .accessibilityLabel(isEdit ? "Cancel editing" : "Cancel reply")
        }
        .frame(height: 45, alignment: .top)
    }
}

