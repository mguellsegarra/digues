import Foundation
import Observation

/// Visual layout for the top header inside a chat conversation.
enum ChatHeaderStyle: String, CaseIterable, Identifiable, Sendable {
    case classic
    case centered
    case capsule

    var id: String { rawValue }

    var title: String {
        switch self {
        case .centered: String(localized: "Centered")
        case .classic:
            String(
                localized: "chatHeader.style.classic",
                defaultValue: "Classic",
                comment: "Chat header style: centered title with avatar on the trailing side")
        case .capsule: String(localized: "Capsule")
        }
    }

    var description: String {
        switch self {
        case .centered: String(localized: "Photo and name centered at the top of the chat.")
        case .classic: String(localized: "Name centered, photo on the trailing side.")
        case .capsule: String(localized: "Name and photo in a floating capsule at the start.")
        }
    }
}

/// Optional trailing action buttons in the chat header, shown in this fixed priority order.
enum ChatHeaderAction: String, CaseIterable, Identifiable, Sendable {
    case audioCall
    case videoCall
    case search
    case mute

    var id: String { rawValue }

    var title: String {
        switch self {
        case .audioCall: String(localized: "Audio Call")
        case .videoCall: String(localized: "Video Call")
        case .search: String(localized: "Search")
        case .mute: String(localized: "Mute")
        }
    }

    var symbolName: String {
        switch self {
        case .audioCall: "phone"
        case .videoCall: "video"
        case .search: "magnifyingglass"
        case .mute: "bell"
        }
    }
}

/// Persists the user's chosen chat header style and optional trailing action buttons.
@MainActor @Observable
final class ChatHeaderSettings {
    static let shared = ChatHeaderSettings()

    static let defaultStyle: ChatHeaderStyle = .classic
    static let defaultActions: [ChatHeaderAction] = [.audioCall, .videoCall]
    static let maxButtons = 2
    static let styleKey = "digues.chatHeader.style.v2"
    static let actionsKey = "digues.chatHeader.actions.v2"

    private let defaults: UserDefaults

    var style: ChatHeaderStyle {
        didSet {
            if style != oldValue {
                defaults.set(style.rawValue, forKey: Self.styleKey)
            }
        }
    }

    /// Up to `maxButtons` enabled actions stored in canonical `ChatHeaderAction.allCases` order.
    private(set) var actions: [ChatHeaderAction]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.style =
            defaults.string(forKey: Self.styleKey).flatMap(ChatHeaderStyle.init(rawValue:))
            ?? Self.defaultStyle
        if let rawActions = defaults.stringArray(forKey: Self.actionsKey) {
            let parsed = Set(rawActions.compactMap(ChatHeaderAction.init(rawValue:)))
            self.actions = Array(ChatHeaderAction.allCases.filter { parsed.contains($0) }.prefix(Self.maxButtons))
        } else {
            self.actions = Self.defaultActions
        }
    }

    var isDefault: Bool {
        style == Self.defaultStyle && actions == Self.defaultActions
    }

    var isAtLimit: Bool {
        actions.count >= Self.maxButtons
    }

    static func maxActions(for style: ChatHeaderStyle) -> Int {
        style == .classic ? 0 : Self.maxButtons
    }

    func isEnabled(_ action: ChatHeaderAction) -> Bool {
        actions.contains(action)
    }

    func setEnabled(_ enabled: Bool, for action: ChatHeaderAction) {
        var set = Set(actions)
        if enabled {
            guard set.contains(action) || set.count < Self.maxButtons else { return }
            set.insert(action)
        } else {
            set.remove(action)
        }
        let next = ChatHeaderAction.allCases.filter { set.contains($0) }
        guard next != actions else { return }
        actions = next
        defaults.set(actions.map(\.rawValue), forKey: Self.actionsKey)
    }

    /// Filters enabled actions by what the current chat supports and caps to the style's slot limit.
    func resolvedActions(canCall: Bool, canSearch: Bool, canMute: Bool) -> [ChatHeaderAction] {
        let limit = Self.maxActions(for: style)
        guard limit > 0 else { return [] }
        let eligible = actions.filter { action in
            switch action {
            case .audioCall, .videoCall: canCall
            case .search: canSearch
            case .mute: canMute
            }
        }
        return Array(eligible.prefix(limit))
    }

    func reset() {
        style = Self.defaultStyle
        actions = Self.defaultActions
        defaults.set(style.rawValue, forKey: Self.styleKey)
        defaults.set(actions.map(\.rawValue), forKey: Self.actionsKey)
    }
}
