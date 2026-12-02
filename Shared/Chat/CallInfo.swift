import Foundation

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

extension CallInfo {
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
