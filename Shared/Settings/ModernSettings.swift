import SwiftUI

enum ModernColorScheme: String, Codable, CaseIterable, Hashable, Sendable {
    case automatic
    case light
    case dark
}

struct ModernAppearance: Codable, Equatable, Hashable, Sendable {
    var family: ModernThemeFamily = .digues
    var lightFlavour: ModernThemeFlavour = .diguesLight
    var darkFlavour: ModernThemeFlavour = .diguesDark
    var scheme: ModernColorScheme = .automatic
    var accentIndex: Int?
    var font: ModernFontFamily?

    func resolvedFlavour(systemIsDark: Bool) -> ModernThemeFlavour {
        if !family.supportsLightMode {
            return darkFlavour.family == family ? darkFlavour : family.defaultDarkFlavour
        }
        let useDark: Bool =
            switch scheme {
            case .automatic: systemIsDark
            case .light: false
            case .dark: true
            }
        if useDark {
            return (darkFlavour.family == family && darkFlavour.isDark) ? darkFlavour : family.defaultDarkFlavour
        }
        return (lightFlavour.family == family && !lightFlavour.isDark) ? lightFlavour : family.defaultLightFlavour
    }

    var resolvedAccentRGB: UInt32 {
        let accents = family.accents
        if let accentIndex, accents.indices.contains(accentIndex) {
            return accents[accentIndex]
        }
        return accents.first ?? 0xA9309A
    }

    var resolvedFont: ModernFontFamily {
        font ?? family.defaultFont
    }

    var preferredColorScheme: ColorScheme? {
        if !family.supportsLightMode { return .dark }
        switch scheme {
        case .automatic: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

struct ModernLayout: Codable, Equatable, Hashable, Sendable {
    enum TopLeadingButton: String, Codable, CaseIterable, Sendable {
        case profile
        case edit
        case none
    }

    enum TopTrailingButton: String, Codable, CaseIterable, Sendable {
        case compose
        case edit
    }

    enum BottomBarStyle: String, Codable, CaseIterable, Sendable {
        case searchPill
        case searchAndCompose
        case tabs
        case none
    }

    enum HomeTab: String, Codable, CaseIterable, Identifiable, Sendable {
        case chats
        case contacts
        case settings

        var id: String { rawValue }
    }

    enum FolderBarStyle: String, Codable, CaseIterable, Sendable {
        case pills
        case capsule
        case hidden
    }

    enum RowDensity: String, Codable, CaseIterable, Sendable {
        case compact
        case comfortable
        case spacious
    }

    enum AvatarShape: String, Codable, CaseIterable, Sendable {
        case circle
        case squircle
    }

    enum UnreadBadgeStyle: String, Codable, CaseIterable, Sendable {
        case accent
        case monochrome
    }

    enum Preset: String, Codable, CaseIterable, Identifiable, Sendable {
        case minimal
        case oneHanded
        case tabs
        case topSearch

        var id: String { rawValue }
    }

    var leading: TopLeadingButton = .profile
    var trailing: TopTrailingButton = .compose
    var bottom: BottomBarStyle = .searchPill
    var tabs: [HomeTab] = [.chats, .contacts, .settings]
    var folders: FolderBarStyle = .pills
    var density: RowDensity = .comfortable
    var avatarShape: AvatarShape = .circle
    var badgeStyle: UnreadBadgeStyle = .accent
    var showFolderDots = true

    func normalized() -> ModernLayout {
        var result = self

        var uniqueTabs: [HomeTab] = []
        for tab in result.tabs where !uniqueTabs.contains(tab) {
            uniqueTabs.append(tab)
        }
        if !uniqueTabs.contains(.chats) {
            uniqueTabs.insert(.chats, at: 0)
        }
        result.tabs = uniqueTabs

        result.trailing = result.bottom == .searchAndCompose ? .edit : .compose

        if result.bottom != .tabs || !result.tabs.contains(.settings) {
            result.leading = .profile
        }

        return result
    }

    static func preset(_ preset: Preset) -> ModernLayout {
        var layout = ModernLayout()
        switch preset {
        case .minimal:
            layout.leading = .profile
            layout.trailing = .compose
            layout.bottom = .searchPill
            layout.tabs = [.chats, .contacts, .settings]
        case .oneHanded:
            layout.leading = .profile
            layout.trailing = .edit
            layout.bottom = .searchAndCompose
            layout.tabs = [.chats, .contacts, .settings]
        case .tabs:
            layout.leading = .edit
            layout.trailing = .compose
            layout.bottom = .tabs
            layout.tabs = [.chats, .contacts, .settings]
        case .topSearch:
            layout.leading = .profile
            layout.trailing = .compose
            layout.bottom = .none
            layout.tabs = [.chats, .contacts, .settings]
        }
        return layout.normalized()
    }

    var matchingPreset: Preset? {
        let current = normalized()
        return Preset.allCases.first { candidate in
            let target = Self.preset(candidate)
            return current.leading == target.leading
                && current.trailing == target.trailing
                && current.bottom == target.bottom
                && current.tabs == target.tabs
        }
    }
}
