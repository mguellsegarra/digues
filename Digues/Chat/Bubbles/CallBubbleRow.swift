import Chatmail
import SwiftUI

/// A call in the history: what happened, an arrow with the time and duration, and a button that calls back.
struct CallBubbleRow: View {
    let message: ChatMessage
    let info: CallInfo?
    @Environment(\.diguesTheme) private var theme
    @Environment(\.chatActions) private var actions

    var body: some View {
        let summary = CallInfo.summary(info, isOutgoing: message.isOutgoing, fallback: message.text)
        // The bubble fits the text; 24pt stand between it and the call button.
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text(summary.title)
                    .font(DiguesTypography.callBubbleTitle)
                    .foregroundStyle(message.isOutgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText)
                HStack(spacing: 5) {
                    Image(systemName: message.isOutgoing ? "arrow.up.right" : "arrow.down.left")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(summary.isSuccessful ? Color(hex: 0x36C033) : Color(hex: 0xFF4747))
                    Text(CallInfo.subtitle(date: message.date, info: info))
                        .font(DiguesTypography.callBubbleSubtitle)
                        .foregroundStyle(
                            message.isOutgoing ? theme.bubbles.outgoingFileDescription : theme.bubbles.incomingFileDescription)
                }
            }
            .lineLimit(1)
            Image(systemName: info?.hasVideo == true ? "video" : "phone")
                .font(.system(size: 20))
                .frame(width: 30, height: 30)
                .foregroundStyle(message.isOutgoing ? theme.bubbles.outgoingAccentControl : theme.bubbles.incomingAccentText)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { actions.call(message) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("Calls back"))
    }
}
