import SwiftUI

enum ModernThemeMode: String, Codable, CaseIterable, Hashable, Sendable {
    case system
    case light
    case dark
    case oled

    var localizedName: String {
        switch self {
        case .system: String(localized: "System")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        case .oled: String(localized: "OLED")
        }
    }
}

struct ModernAppearance: Codable, Equatable, Hashable, Sendable {
    var family: ModernThemeFamily = .digues
    var mode: ModernThemeMode = .system
    var accentIndex: Int?
    var customAccentHex: UInt32?
    var secondaryAccentHex: UInt32?
    var bubbleShape: ModernBubbleShape?
    var bubbleFill: ModernBubbleFill?
    var iconStyle: ModernIconStyle?
    var font: ModernFontFamily?
    var wallpaperGrain: Double?

    init(
        family: ModernThemeFamily = .digues,
        mode: ModernThemeMode = .system,
        accentIndex: Int? = nil,
        customAccentHex: UInt32? = nil,
        secondaryAccentHex: UInt32? = nil,
        bubbleShape: ModernBubbleShape? = nil,
        bubbleFill: ModernBubbleFill? = nil,
        iconStyle: ModernIconStyle? = nil,
        font: ModernFontFamily? = nil,
        wallpaperGrain: Double? = nil
    ) {
        self.family = family
        self.mode = mode
        self.accentIndex = accentIndex
        self.customAccentHex = customAccentHex
        self.secondaryAccentHex = secondaryAccentHex
        self.bubbleShape = bubbleShape
        self.bubbleFill = bubbleFill
        self.iconStyle = iconStyle
        self.font = font
        self.wallpaperGrain = wallpaperGrain
    }

    private enum CodingKeys: String, CodingKey {
        case family, mode, accentIndex, customAccentHex, secondaryAccentHex
        case bubbleShape, bubbleFill, iconStyle, font, wallpaperGrain
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case scheme, darkFlavour
    }

    static func migratedAccentHex(forRemovedFamily rawValue: String) -> UInt32? {
        switch rawValue {
        case "solar": 0xFACC15
        case "sunset": 0xFF5A36
        case "cobalt": 0x2C6BED
        default: nil
        }
    }

    static func decodeHexColor(_ raw: String) -> UInt32? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let hex = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard hex.count == 6, hex.allSatisfy(\.isHexDigit) else { return nil }
        return UInt32(hex, radix: 16)
    }

    private static func decodeHex(
        _ container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) -> UInt32? {
        if let value = try? container.decodeIfPresent(UInt32.self, forKey: key), value <= 0xFFFFFF {
            return value
        }
        if let string = try? container.decodeIfPresent(String.self, forKey: key) {
            return decodeHexColor(string)
        }
        return nil
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let familyRaw = try? container.decodeIfPresent(String.self, forKey: .family)
        self.family = familyRaw.flatMap(ModernThemeFamily.init(rawValue:)) ?? .digues

        if let modeRaw = try? container.decodeIfPresent(String.self, forKey: .mode),
            let decodedMode = ModernThemeMode(rawValue: modeRaw)
        {
            self.mode = decodedMode
        } else {
            let legacy = try decoder.container(keyedBy: LegacyCodingKeys.self)
            let scheme = try? legacy.decodeIfPresent(String.self, forKey: .scheme)
            let darkFlavour = try? legacy.decodeIfPresent(String.self, forKey: .darkFlavour)
            switch scheme {
            case "light":
                self.mode = .light
            case "dark":
                self.mode = darkFlavour?.contains("OLED") == true ? .oled : .dark
            default:
                self.mode = .system
            }
        }

        self.accentIndex = try? container.decodeIfPresent(Int.self, forKey: .accentIndex)
        var decodedCustomAccent = Self.decodeHex(container, forKey: .customAccentHex)
        if decodedCustomAccent == nil, let familyRaw,
            let migratedHex = Self.migratedAccentHex(forRemovedFamily: familyRaw)
        {
            decodedCustomAccent = migratedHex
        }
        self.customAccentHex = decodedCustomAccent
        self.secondaryAccentHex = Self.decodeHex(container, forKey: .secondaryAccentHex)

        let shapeRaw = try? container.decodeIfPresent(String.self, forKey: .bubbleShape)
        self.bubbleShape = shapeRaw.flatMap(ModernBubbleShape.init(rawValue:))

        let fillRaw = try? container.decodeIfPresent(String.self, forKey: .bubbleFill)
        self.bubbleFill = fillRaw.flatMap(ModernBubbleFill.init(rawValue:))

        let iconRaw = try? container.decodeIfPresent(String.self, forKey: .iconStyle)
        self.iconStyle = iconRaw.flatMap(ModernIconStyle.init(rawValue:))

        let fontRaw = try? container.decodeIfPresent(String.self, forKey: .font)
        self.font = fontRaw.flatMap(ModernFontFamily.init(rawValue:))
        self.wallpaperGrain = try? container.decodeIfPresent(Double.self, forKey: .wallpaperGrain)
    }

    func resolvedFlavour(systemIsDark: Bool) -> ModernThemeFlavour {
        switch mode {
        case .system: systemIsDark ? family.darkFlavour : family.lightFlavour
        case .light: family.lightFlavour
        case .dark: family.darkFlavour
        case .oled: family.oledFlavour
        }
    }

    var accentOverrideRGB: UInt32? {
        if let customAccentHex {
            return customAccentHex
        }
        if let accentIndex, family.accents.indices.contains(accentIndex) {
            return family.accents[accentIndex]
        }
        return nil
    }

    func activeAccentHex(for flavour: ModernThemeFlavour) -> UInt32 {
        flavour.resolvedAccentHex(accentRGB: accentOverrideRGB)
    }

    func rawSelectedAccentRGB(for flavour: ModernThemeFlavour) -> UInt32 {
        accentOverrideRGB ?? flavour.palette.defaultAccent
    }

    func selectedAccentIndex(for flavour: ModernThemeFlavour) -> Int {
        if customAccentHex != nil {
            return -1
        }
        if let idx = accentIndex, family.accents.indices.contains(idx) {
            return idx
        }
        if let match = family.accents.firstIndex(of: flavour.palette.defaultAccent) {
            return match
        }
        return 0
    }

    var resolvedAccentRGB: UInt32 {
        if let customAccentHex {
            return customAccentHex
        }
        let accents = family.accents
        if let accentIndex, accents.indices.contains(accentIndex) {
            return accents[accentIndex]
        }
        return accents.first ?? 0xA9309A
    }

    var resolvedFont: ModernFontFamily {
        font ?? family.defaultFont
    }

    var resolvedBubbleShape: ModernBubbleShape {
        bubbleShape ?? family.defaultBubbleShape
    }

    var resolvedBubbleFill: ModernBubbleFill {
        bubbleFill ?? family.defaultBubbleFill
    }

    var resolvedIconStyle: ModernIconStyle {
        iconStyle ?? family.defaultIconStyle
    }

    var resolvedGrain: Double {
        guard let wallpaperGrain, wallpaperGrain.isFinite else { return 0.65 }
        return min(max(wallpaperGrain, 0), 1)
    }

    func resolvedSecondaryAccentHex(for flavour: ModernThemeFlavour) -> UInt32? {
        secondaryAccentHex ?? flavour.palette.defaultSecondaryAccent
    }

    var isCustomized: Bool {
        accentIndex != nil
            || customAccentHex != nil
            || secondaryAccentHex != nil
            || bubbleShape != nil
            || bubbleFill != nil
            || iconStyle != nil
            || font != nil
            || wallpaperGrain != nil
    }

    var preferredColorScheme: ColorScheme? {
        switch mode {
        case .system: nil
        case .light: .light
        case .dark, .oled: .dark
        }
    }
}

struct DiguesThemeDocument: Codable, Identifiable, Equatable, Hashable, Sendable {
    static let currentSchemaVersion = 1

    enum ImportError: LocalizedError, Equatable, Hashable, Sendable {
        case unsupportedVersion(Int)
        case fileTooLarge

        var errorDescription: String? {
            switch self {
            case .unsupportedVersion(let version):
                String(localized: "This theme requires a newer version of Digues (schema v\(version)).")
            case .fileTooLarge:
                String(localized: "This theme file is too large to import.")
            }
        }
    }

    var schemaVersion: Int = 1
    var id: UUID = UUID()
    var name: String
    var author: String?
    var theme: ModernAppearance
    var wallpaperPreset: String?

    init(
        schemaVersion: Int = DiguesThemeDocument.currentSchemaVersion,
        id: UUID = UUID(),
        name: String,
        author: String? = nil,
        theme: ModernAppearance,
        wallpaperPreset: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.author = author
        self.theme = theme
        self.wallpaperPreset = wallpaperPreset
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, id, name, author, theme, wallpaperPreset
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try container.decode(String.self, forKey: .name)
        self.author = try container.decodeIfPresent(String.self, forKey: .author)
        self.theme = try container.decode(ModernAppearance.self, forKey: .theme)
        self.wallpaperPreset = try container.decodeIfPresent(String.self, forKey: .wallpaperPreset)
    }

    func encodeJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    static func decodeJSON(_ data: Data) throws -> DiguesThemeDocument {
        guard data.count <= 16_384 else {
            throw ImportError.fileTooLarge
        }
        var document = try JSONDecoder().decode(DiguesThemeDocument.self, from: data)
        guard document.schemaVersion >= 1, document.schemaVersion <= currentSchemaVersion else {
            throw ImportError.unsupportedVersion(document.schemaVersion)
        }
        document.id = UUID()
        if document.name.count > 64 {
            document.name = String(document.name.prefix(64))
        }
        if let grain = document.theme.wallpaperGrain {
            document.theme.wallpaperGrain = grain.isFinite ? min(max(grain, 0), 1) : 0.65
        }
        return document
    }
}

struct ModernLayout: Codable, Equatable, Hashable, Sendable {
    static let minimumTabCount = 2

    enum TopLeadingButton: String, Codable, CaseIterable, Identifiable, Sendable {
        case profile
        case edit
        case search
        case compose
        case none

        var id: String { rawValue }
    }

    enum TopTrailingButton: String, Codable, CaseIterable, Identifiable, Sendable {
        case compose
        case edit
        case search
        case settings
        case contacts
        case archive
        case offlineMode
        case none

        var id: String { rawValue }
    }

    enum BottomBarStyle: String, Codable, CaseIterable, Identifiable, Sendable {
        case searchPill
        case searchAndCompose
        case tabs
        case none

        var id: String { rawValue }
    }

    enum TabBarTrailingAction: String, Codable, CaseIterable, Identifiable, Sendable {
        case search
        case compose
        case searchAndCompose
        case none

        var id: String { rawValue }
    }

    enum HomeTab: String, Codable, CaseIterable, Identifiable, Sendable {
        case chats
        case contacts
        case settings

        var id: String { rawValue }
    }

    enum FolderBarStyle: String, Codable, CaseIterable, Identifiable, Sendable {
        case pills
        case hidden

        var id: String { rawValue }

        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            switch raw {
            case "capsule":
                self = .pills
            default:
                self = FolderBarStyle(rawValue: raw) ?? .pills
            }
        }
    }

    enum Preset: String, Codable, CaseIterable, Identifiable, Sendable {
        case minimal
        case oneHanded
        case photos
        case focused
        case tabs
        case topSearch

        var id: String { rawValue }
    }

    struct ChatChrome: Codable, Equatable, Hashable, Sendable {
        enum HeaderStyle: String, Codable, CaseIterable, Identifiable, Sendable {
            case capsule
            case centered
            case classic

            var id: String { rawValue }
        }

        enum HeaderAction: String, Codable, CaseIterable, Identifiable, Sendable {
            case audioCall
            case videoCall
            case search
            case mute

            var id: String { rawValue }
        }

        var header: HeaderStyle = .capsule
        var actions: [HeaderAction] = [.audioCall, .videoCall, .search]
        var camera: Bool = true
        var stickers: Bool = true
        var voiceNote: Bool = true

        init(
            header: HeaderStyle = .capsule,
            actions: [HeaderAction] = [.audioCall, .videoCall, .search],
            camera: Bool = true,
            stickers: Bool = true,
            voiceNote: Bool = true
        ) {
            self.header = header
            self.actions = actions
            self.camera = camera
            self.stickers = stickers
            self.voiceNote = voiceNote
        }

        private enum CodingKeys: String, CodingKey {
            case header, actions, camera, stickers, voiceNote
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let headerRaw = try? container.decodeIfPresent(String.self, forKey: .header)
            self.header = headerRaw.flatMap(HeaderStyle.init(rawValue:)) ?? .capsule
            if let raws = try? container.decodeIfPresent([String].self, forKey: .actions) {
                self.actions = raws.compactMap(HeaderAction.init(rawValue:))
            }
            self.camera = (try? container.decodeIfPresent(Bool.self, forKey: .camera)) ?? true
            self.stickers = (try? container.decodeIfPresent(Bool.self, forKey: .stickers)) ?? true
            self.voiceNote = (try? container.decodeIfPresent(Bool.self, forKey: .voiceNote)) ?? true
            self = normalized()
        }

        static func maxActions(for style: HeaderStyle) -> Int {
            style == .classic ? 1 : 2
        }

        func normalized() -> ChatChrome {
            var copy = self
            var unique: [HeaderAction] = []
            for action in actions where !unique.contains(action) {
                unique.append(action)
            }
            copy.actions = unique
            return copy
        }

        func resolvedActions(canCall: Bool, canSearch: Bool, canMute: Bool) -> [HeaderAction] {
            let eligible = normalized().actions.filter { action in
                switch action {
                case .audioCall, .videoCall: canCall
                case .search: canSearch
                case .mute: canMute
                }
            }
            return Array(eligible.prefix(Self.maxActions(for: header)))
        }
    }

    var leading: TopLeadingButton = .profile
    var trailingOverride: TopTrailingButton? = nil
    var bottom: BottomBarStyle = .searchPill
    var tabBarTrailing: TabBarTrailingAction = .search
    var tabs: [HomeTab] = [.chats, .contacts, .settings]
    var folders: FolderBarStyle = .pills
    var chat: ChatChrome = ChatChrome()
    var swipeToSettings: Bool = false

    private var defaultTrailing: TopTrailingButton {
        let bottomHasCompose =
            bottom == .searchAndCompose
            || (bottom == .tabs && (tabBarTrailing == .compose || tabBarTrailing == .searchAndCompose))
        return bottomHasCompose ? (leading == .edit ? .none : .edit) : .compose
    }

    var trailing: TopTrailingButton {
        trailingOverride ?? defaultTrailing
    }

    var hiddenTabs: [HomeTab] {
        HomeTab.allCases.filter { !tabs.contains($0) }
    }

    var showsTabBarSearch: Bool {
        bottom == .tabs && (tabBarTrailing == .search || tabBarTrailing == .searchAndCompose)
    }

    var showsTabBarCompose: Bool {
        bottom == .tabs && (tabBarTrailing == .compose || tabBarTrailing == .searchAndCompose)
    }

    init(
        leading: TopLeadingButton = .profile,
        trailingOverride: TopTrailingButton? = nil,
        bottom: BottomBarStyle = .searchPill,
        tabBarTrailing: TabBarTrailingAction = .search,
        tabs: [HomeTab] = [.chats, .contacts, .settings],
        folders: FolderBarStyle = .pills,
        swipeToSettings: Bool = false,
        chat: ChatChrome = ChatChrome()
    ) {
        self.leading = leading
        self.trailingOverride = trailingOverride
        self.bottom = bottom
        self.tabBarTrailing = tabBarTrailing
        self.tabs = tabs
        self.folders = folders
        self.swipeToSettings = swipeToSettings
        self.chat = chat
    }

    private enum CodingKeys: String, CodingKey {
        case leading, trailingOverride, bottom, tabBarTrailing, tabs, folders, chat, swipeToSettings
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let leadingRaw = try? container.decodeIfPresent(String.self, forKey: .leading)
        self.leading = leadingRaw.flatMap(TopLeadingButton.init(rawValue:)) ?? .profile

        let trailingRaw = try? container.decodeIfPresent(String.self, forKey: .trailingOverride)
        self.trailingOverride = trailingRaw.flatMap(TopTrailingButton.init(rawValue:))

        let bottomRaw = try? container.decodeIfPresent(String.self, forKey: .bottom)
        self.bottom = bottomRaw.flatMap(BottomBarStyle.init(rawValue:)) ?? .searchPill

        let tabBarTrailingRaw = try? container.decodeIfPresent(String.self, forKey: .tabBarTrailing)
        self.tabBarTrailing = tabBarTrailingRaw.flatMap(TabBarTrailingAction.init(rawValue:)) ?? .search

        if let tabRaws = try? container.decodeIfPresent([String].self, forKey: .tabs) {
            let decodedTabs = tabRaws.compactMap(HomeTab.init(rawValue:))
            self.tabs = decodedTabs.isEmpty ? [.chats, .contacts, .settings] : decodedTabs
        } else {
            self.tabs = [.chats, .contacts, .settings]
        }

        self.folders = (try? container.decodeIfPresent(FolderBarStyle.self, forKey: .folders)) ?? .pills
        self.chat = (try? container.decodeIfPresent(ChatChrome.self, forKey: .chat)) ?? ChatChrome()
        self.swipeToSettings = (try? container.decodeIfPresent(Bool.self, forKey: .swipeToSettings)) ?? false
    }

    func normalized() -> ModernLayout {
        var result = self

        var uniqueTabs: [HomeTab] = []
        for tab in result.tabs where !uniqueTabs.contains(tab) {
            uniqueTabs.append(tab)
        }
        if !uniqueTabs.contains(.chats) {
            uniqueTabs.insert(.chats, at: 0)
        }
        for fallback in [HomeTab.contacts, .settings] where uniqueTabs.count < Self.minimumTabCount {
            if !uniqueTabs.contains(fallback) {
                uniqueTabs.append(fallback)
            }
        }
        result.tabs = uniqueTabs
        result.chat = result.chat.normalized()

        if result.bottom != .tabs || !result.tabs.contains(.settings) {
            result.leading = .profile
        }

        return result
    }

    func canHide(_ tab: HomeTab) -> Bool {
        tab != .chats && tabs.contains(tab) && tabs.count > Self.minimumTabCount
    }

    func settingVisible(_ visible: Bool, for tab: HomeTab) -> ModernLayout {
        var next = normalized()
        if visible {
            if !next.tabs.contains(tab) {
                next.tabs.append(tab)
            }
        } else {
            guard next.canHide(tab) else { return next }
            next.tabs.removeAll { $0 == tab }
        }
        return next.normalized()
    }

    func movingTabs(fromOffsets source: IndexSet, toOffset destination: Int) -> ModernLayout {
        var reordered = normalized().tabs
        reordered.move(fromOffsets: source, toOffset: destination)
        var next = self
        next.tabs = reordered
        return next.normalized()
    }

    func movingTab(_ tab: HomeTab, by offset: Int) -> ModernLayout {
        var reordered = normalized().tabs
        guard let index = reordered.firstIndex(of: tab) else { return normalized() }
        let target = index + offset
        guard reordered.indices.contains(target) else { return normalized() }
        reordered.swapAt(index, target)
        var next = self
        next.tabs = reordered
        return next.normalized()
    }

    static func preset(_ preset: Preset) -> ModernLayout {
        var layout = ModernLayout()
        switch preset {
        case .minimal:
            layout.leading = .profile
            layout.trailingOverride = nil
            layout.bottom = .searchPill
            layout.tabBarTrailing = .search
            layout.tabs = [.chats, .contacts, .settings]
            layout.swipeToSettings = false
        case .oneHanded:
            layout.leading = .profile
            layout.trailingOverride = nil
            layout.bottom = .searchAndCompose
            layout.tabBarTrailing = .search
            layout.tabs = [.chats, .contacts, .settings]
            layout.swipeToSettings = false
        case .photos:
            layout.leading = .profile
            layout.trailingOverride = nil
            layout.bottom = .tabs
            layout.tabBarTrailing = .search
            layout.tabs = [.chats, .contacts]
            layout.swipeToSettings = true
        case .focused:
            layout.leading = .profile
            layout.trailingOverride = nil
            layout.bottom = .tabs
            layout.tabBarTrailing = .searchAndCompose
            layout.tabs = [.chats, .contacts]
            layout.swipeToSettings = true
        case .tabs:
            layout.leading = .edit
            layout.trailingOverride = nil
            layout.bottom = .tabs
            layout.tabBarTrailing = .search
            layout.tabs = [.chats, .contacts, .settings]
            layout.swipeToSettings = false
        case .topSearch:
            layout.leading = .profile
            layout.trailingOverride = nil
            layout.bottom = .none
            layout.tabBarTrailing = .search
            layout.tabs = [.chats, .contacts, .settings]
            layout.swipeToSettings = false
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
                && current.tabBarTrailing == target.tabBarTrailing
                && current.tabs == target.tabs
                && current.swipeToSettings == target.swipeToSettings
        }
    }
}
