import Chatmail
import SwiftUI

/// Core's `call_info` for a call message.
struct CallInfo: Decodable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case alerting, active, completed(seconds: Int), missed, declined, canceled
    }

    let hasVideo: Bool
    let state: State

    private enum Keys: CodingKey { case hasVideo, state }
    private enum StateKeys: CodingKey { case kind, duration }

    init(hasVideo: Bool, state: State) {
        self.hasVideo = hasVideo
        self.state = state
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Keys.self)
        hasVideo = try fields.decode(Bool.self, forKey: .hasVideo)
        let state = try fields.nestedContainer(keyedBy: StateKeys.self, forKey: .state)
        self.state =
            switch try state.decode(String.self, forKey: .kind) {
            case "Active": .active
            case "Completed": .completed(seconds: try state.decode(Int.self, forKey: .duration))
            case "Missed": .missed
            case "Declined": .declined
            case "Canceled": .canceled
            default: .alerting
            }
    }
}

/// A call in the history: what happened, an arrow with the time and duration, and a button that calls back.
struct CallBubbleRow: View {
    let message: ChatMessage
    let info: CallInfo?
    @Environment(\.diguesTheme) private var theme
    @Environment(\.chatActions) private var actions

    var body: some View {
        let summary = Self.summary(info, isOutgoing: message.isOutgoing, fallback: message.text)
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
                    Text(Self.subtitle(date: message.date, info: info))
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

    /// The title and whether the call went through (green arrow) or not (red).
    nonisolated static func summary(_ info: CallInfo?, isOutgoing: Bool, fallback: String) -> (title: String, isSuccessful: Bool)
    {
        guard let info else { return (fallback.split(separator: "\n").first.map(String.init) ?? fallback, true) }
        let video = info.hasVideo
        switch info.state {
        case .missed:
            return (video ? String(localized: "Missed Video Call") : String(localized: "Missed Call"), false)
        case .declined where !isOutgoing:
            return (video ? String(localized: "Missed Video Call") : String(localized: "Missed Call"), false)
        case .declined, .canceled:
            return (video ? String(localized: "Cancelled Video Call") : String(localized: "Cancelled Call"), false)
        case .alerting, .active, .completed:
            let title =
                isOutgoing
                ? (video ? String(localized: "Outgoing Video Call") : String(localized: "Outgoing Call"))
                : (video ? String(localized: "Incoming Video Call") : String(localized: "Incoming Call"))
            return (title, true)
        }
    }

    /// "12:34, 5 minutes": the time, and the duration of a call that lasted more than a second, in its largest unit.
    nonisolated static func subtitle(date: Date, info: CallInfo?) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        guard case .completed(let seconds)? = info?.state, seconds > 1 else { return time }
        let unit: Int = seconds < 60 ? 1 : seconds < 3600 ? 60 : seconds < 86400 ? 3600 : 86400
        let duration = Duration.seconds(seconds / unit * unit)
            .formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .wide, maximumUnitCount: 1))
        return String(localized: "\(time), \(duration)")
    }
}
