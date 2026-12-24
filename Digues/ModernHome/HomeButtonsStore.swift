import Foundation
import Observation

/// Actions that can be assigned to the configurable top and bottom buttons on the Chats screen.
enum HomeButtonAction: String, CaseIterable, Identifiable, Sendable {
    case newMessage
    case settings
    case qrMenu
    case scanQR
    case contacts
    case savedMessages
    case none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .newMessage: String(localized: "New Message")
        case .settings: String(localized: "Settings")
        case .qrMenu: String(localized: "QR Code Menu")
        case .scanQR: String(localized: "Scan QR Code")
        case .contacts: String(localized: "Contacts")
        case .savedMessages: String(localized: "Saved Messages")
        case .none: String(localized: "No Button")
        }
    }

    /// SF Symbol rendered inside the circular Liquid Glass button on the Chats screen, or `nil` when hidden.
    var symbolName: String? {
        switch self {
        case .newMessage: "square.and.pencil"
        case .settings: "gearshape"
        case .qrMenu: "qrcode"
        case .scanQR: "qrcode.viewfinder"
        case .contacts: "person.2"
        case .savedMessages: "bookmark"
        case .none: nil
        }
    }

    /// SF Symbol shown in Settings pickers, including a symbol for the hidden option.
    var pickerSymbolName: String {
        symbolName ?? "eye.slash"
    }
}

/// Ordered actions shown in the Chat List top-left profile menu, omitting any action already on screen.
enum HomeProfileMenuItem: Equatable, Sendable {
    case myQRCode
    case contacts
    case newMessage
    case settings
    case selectChats
    case offlineMode
}

/// Persists the user's chosen top and bottom action buttons on the Chats screen.
@MainActor @Observable
final class HomeButtonsStore {
    static let shared = HomeButtonsStore()

    static let defaultTop: HomeButtonAction = .newMessage
    static let defaultBottom: HomeButtonAction = .settings
    static let topKey = "digues.homeButtons.top"
    static let bottomKey = "digues.homeButtons.bottom"

    private let defaults: UserDefaults

    private(set) var top: HomeButtonAction
    private(set) var bottom: HomeButtonAction

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.top =
            defaults.string(forKey: Self.topKey).flatMap(HomeButtonAction.init(rawValue:))
            ?? Self.defaultTop
        self.bottom =
            defaults.string(forKey: Self.bottomKey).flatMap(HomeButtonAction.init(rawValue:))
            ?? Self.defaultBottom
    }

    var isDefault: Bool {
        top == Self.defaultTop && bottom == Self.defaultBottom
    }

    func setTop(_ action: HomeButtonAction) {
        guard action != top else { return }
        if action != .none, action == bottom {
            let previous = top
            top = action
            bottom = previous
        } else {
            top = action
        }
        persist()
    }

    func setBottom(_ action: HomeButtonAction) {
        guard action != bottom else { return }
        if action != .none, action == top {
            let previous = bottom
            bottom = action
            top = previous
        } else {
            bottom = action
        }
        persist()
    }

    func reset() {
        top = Self.defaultTop
        bottom = Self.defaultBottom
        persist()
    }

    private func persist() {
        defaults.set(top.rawValue, forKey: Self.topKey)
        defaults.set(bottom.rawValue, forKey: Self.bottomKey)
    }

    /// Orders the profile menu with My QR Code and Contacts first, omitting items already assigned to the top or bottom buttons.
    nonisolated static func profileMenuItems(top: HomeButtonAction, bottom: HomeButtonAction) -> [HomeProfileMenuItem] {
        let onScreen: Set<HomeButtonAction> = [top, bottom]
        var items: [HomeProfileMenuItem] = []
        if !onScreen.contains(.qrMenu) { items.append(.myQRCode) }
        if !onScreen.contains(.contacts) { items.append(.contacts) }
        if !onScreen.contains(.newMessage) { items.append(.newMessage) }
        if !onScreen.contains(.settings) { items.append(.settings) }
        items.append(.selectChats)
        items.append(.offlineMode)
        return items
    }
}
