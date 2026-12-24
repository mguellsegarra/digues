import ImageIO
import SwiftUI

/// User-selected appearance and chat wallpaper preferences stored as JSON in UserDefaults.
/// Resolves into `DiguesTheme` instances for neutral app chrome and per-conversation styling.
struct AppearanceSettings: Codable, Hashable, Sendable {
    static let defaultThemeId = "default"

    var mode: NewDesignMode = .system
    /// `nil` means the theme's paired accent (or Digues Magenta when no theme wallpaper is set).
    var accentId: String?
    var customAccentHex: UInt32?
    /// Optional bottom stop when `customAccentHex` is set, forming a custom two-stop gradient.
    var customAccentGradientBottomHex: UInt32?
    /// Optional angle in degrees (`180` = top to bottom) when a custom two-stop gradient is active.
    var customAccentGradientAngleDegrees: Double?
    /// `nil` follows the default wallpaper (Default).
    var wallpaper: NewDesignWallpaperChoice?
    /// Per-conversation overrides keyed by `chatKey(accountId:chatId:)`. Local to this device.
    var chatStyles: [String: NewDesignChatStyle] = [:]

    static func chatKey(accountId: Int, chatId: Int) -> String { "\(accountId):\(chatId)" }

    init(
        mode: NewDesignMode = .system,
        accentId: String? = nil,
        customAccentHex: UInt32? = nil,
        customAccentGradientBottomHex: UInt32? = nil,
        customAccentGradientAngleDegrees: Double? = nil,
        wallpaper: NewDesignWallpaperChoice? = nil,
        chatStyles: [String: NewDesignChatStyle] = [:]
    ) {
        self.mode = mode
        self.accentId = accentId
        self.customAccentHex = customAccentHex
        self.customAccentGradientBottomHex = customAccentHex != nil ? customAccentGradientBottomHex : nil
        self.customAccentGradientAngleDegrees =
            (customAccentHex != nil && customAccentGradientBottomHex != nil) ? customAccentGradientAngleDegrees : nil
        self.wallpaper = wallpaper
        self.chatStyles = chatStyles
    }

    var colorScheme: ColorScheme? { mode.colorScheme }

    var hasExplicitAccent: Bool {
        explicitAccentPair() != nil
    }

    func resolvedFlavour(systemIsDark: Bool) -> NewDesignThemeFlavour {
        let isDark = mode == .dark || (mode == .system && systemIsDark)
        return isDark ? .dark : .light
    }

    func explicitAccentPair() -> NewDesignAccentPair? {
        if let customAccentHex {
            return NewDesignThemeCatalog.derivedAccentPair(
                from: customAccentHex,
                gradientBottom: customAccentGradientBottomHex,
                gradientAngleDegrees: customAccentGradientAngleDegrees
            )
        }
        if let accentId, let option = NewDesignThemeCatalog.accentOption(id: accentId) {
            return option.pair
        }
        return nil
    }

    /// Effective built-in swatch id when no custom hex is set, so the global grid always highlights the active color.
    var effectiveAccentId: String? {
        guard customAccentHex == nil else { return nil }
        return accentId
            ?? NewDesignWallpaperCatalog.defaultAccentId(for: wallpaper)
            ?? NewDesignThemeCatalog.defaultAccentOption.id
    }

    /// Matches a pill in the global Themes strip by the active accent color.
    var selectedThemeId: String? {
        guard let effectiveAccentId else { return nil }
        if effectiveAccentId == NewDesignThemeCatalog.defaultAccentOption.id {
            return Self.defaultThemeId
        }
        return NewDesignWallpaperCatalog.themes.first { $0.defaultAccentId == effectiveAccentId }?.id
    }

    /// Matches a pill in a chat's Themes strip (`"default"` when inheriting from the app, else by active accent).
    func selectedChatThemeId(for chatStyle: NewDesignChatStyle?) -> String? {
        guard let chatStyle else { return Self.defaultThemeId }
        guard chatStyle.customAccentHex == nil else { return nil }
        let chatAccentId =
            chatStyle.accentId
            ?? NewDesignWallpaperCatalog.defaultAccentId(for: chatStyle.wallpaper)
        guard let chatAccentId else { return Self.defaultThemeId }
        return NewDesignWallpaperCatalog.themes.first { $0.defaultAccentId == chatAccentId }?.id
    }

    /// Selecting a theme in the hero strip applies its accent and resets the chat wallpaper to Default (`nil`).
    mutating func selectTheme(_ themeId: String?) {
        accentId = themeId.flatMap { NewDesignWallpaperCatalog.preset(id: $0)?.defaultAccentId }
        customAccentHex = nil
        customAccentGradientBottomHex = nil
        customAccentGradientAngleDegrees = nil
        wallpaper = nil
    }

    /// Selecting a wallpaper in the Wallpaper picker changes ONLY the wallpaper, keeping the current accent.
    mutating func selectWallpaperOnly(_ choice: NewDesignWallpaperChoice) {
        let previousWallpaper = wallpaper
        if accentId == nil, customAccentHex == nil {
            if let previousAccent = NewDesignWallpaperCatalog.defaultAccentId(for: previousWallpaper) {
                accentId = previousAccent
            } else if NewDesignWallpaperCatalog.defaultAccentId(for: choice) != nil {
                accentId = NewDesignThemeCatalog.defaultAccentOption.id
            }
        }
        wallpaper = choice
        if let paired = NewDesignWallpaperCatalog.defaultAccentId(for: choice),
            accentId == paired, customAccentHex == nil
        {
            accentId = nil
        }
    }

    mutating func selectAccent(_ option: NewDesignAccentOption) {
        let isUnpairedDefault =
            option.id == NewDesignThemeCatalog.defaultAccentOption.id
            && NewDesignWallpaperCatalog.defaultAccentId(for: wallpaper) == nil
        accentId = isUnpairedDefault ? nil : option.id
        customAccentHex = nil
        customAccentGradientBottomHex = nil
        customAccentGradientAngleDegrees = nil
    }

    mutating func selectCustomAccent(
        _ topHex: UInt32,
        gradientBottom: UInt32? = nil,
        gradientAngleDegrees: Double? = nil
    ) {
        accentId = nil
        customAccentHex = topHex
        customAccentGradientBottomHex = gradientBottom
        customAccentGradientAngleDegrees = gradientBottom != nil ? gradientAngleDegrees : nil
    }

    /// What `Automatic` resolves to globally (fixed wallpaper match, else Digues Magenta).
    func globalAutoAccentPair() -> NewDesignAccentPair {
        if let id = NewDesignWallpaperCatalog.defaultAccentId(for: wallpaper),
            let option = NewDesignThemeCatalog.accentOption(id: id)
        {
            return option.pair
        }
        return NewDesignThemeCatalog.defaultAccentPair
    }

    /// Effective global accent (explicit pick, else global `Automatic`).
    func resolvedAccentPair() -> NewDesignAccentPair {
        explicitAccentPair() ?? globalAutoAccentPair()
    }

    /// What `Automatic` resolves to for a chat: chat fixed wallpaper match, else the global effective accent.
    func chatAutoAccentPair(for chat: NewDesignChatStyle?) -> NewDesignAccentPair {
        if let id = NewDesignWallpaperCatalog.defaultAccentId(for: chat?.wallpaper),
            let option = NewDesignThemeCatalog.accentOption(id: id)
        {
            return option.pair
        }
        return resolvedAccentPair()
    }

    /// Priority: chat explicit -> chat fixed wallpaper -> global explicit -> global fixed wallpaper -> Digues Magenta.
    func resolvedChatAccentPair(for chat: NewDesignChatStyle?) -> NewDesignAccentPair {
        chat?.explicitAccentPair() ?? chatAutoAccentPair(for: chat)
    }

    /// Neutral app chrome tinted solely with the global accent pair so wallpapers stay scoped to chats.
    func appTheme(isDark: Bool) -> DiguesTheme {
        let effectiveIsDark = mode == .dark || (mode == .system && isDark)
        return NewDesignThemeFlavour.appChromeTheme(
            isDark: effectiveIsDark,
            accentPair: resolvedAccentPair()
        )
    }

    func chatTheme(
        isDark: Bool,
        chat: String? = nil,
        photo: (String) -> WallpaperImage? = { _ in nil }
    ) -> DiguesTheme {
        let flavour = resolvedFlavour(systemIsDark: isDark)
        let style = chat.flatMap { chatStyles[$0] }
        let accentPair = resolvedChatAccentPair(for: style)
        let wallpaperChoice = style?.wallpaper ?? wallpaper

        let resolvedWallpaper: DiguesTheme.WallpaperPalette
        switch wallpaperChoice {
        case nil:
            resolvedWallpaper = NewDesignWallpaperCatalog.palette(forId: nil, flavour: flavour, accentDeep: accentPair.deep)
        case .plain:
            resolvedWallpaper = NewDesignWallpaperCatalog.palette(
                forId: NewDesignWallpaperCatalog.noneId, flavour: flavour, accentDeep: accentPair.deep)
        case .preset(let id):
            resolvedWallpaper = NewDesignWallpaperCatalog.palette(forId: id, flavour: flavour, accentDeep: accentPair.deep)
        case .photo(let file, let blurred, let dimmed):
            if let image = photo(file) {
                resolvedWallpaper = .init(
                    kind: .photo(image, blurred: blurred, dimmed: dimmed),
                    baseBackground: Color(hex: flavour.palette.canvas),
                    meshColors: [],
                    patternIntensity: 0,
                    patternId: "")
            } else {
                resolvedWallpaper = NewDesignWallpaperCatalog.palette(
                    forId: nil, flavour: flavour, accentDeep: accentPair.deep)
            }
        }
        return flavour.theme(accentPair: accentPair, wallpaper: resolvedWallpaper)
    }

    func theme(
        isDark: Bool,
        chat: String? = nil,
        photo: (String) -> WallpaperImage? = { _ in nil }
    ) -> DiguesTheme {
        if let chat {
            return chatTheme(isDark: isDark, chat: chat, photo: photo)
        }
        return appTheme(isDark: isDark)
    }

    /// A removed profile takes its conversation styles; the store then prunes photos nothing else uses.
    mutating func forget(accountId: Int) {
        let prefix = "\(accountId):"
        chatStyles = chatStyles.filter { !$0.key.hasPrefix(prefix) }
    }

    fileprivate var wallpaperFiles: Set<String> {
        var files: [String] = []
        if case .photo(let file, _, _) = wallpaper {
            files.append(file)
        }
        for style in chatStyles.values {
            if case .photo(let file, _, _) = style.wallpaper {
                files.append(file)
            }
        }
        return Set(files)
    }

    // MARK: - Codable & Legacy Migrations

    private enum CodingKeys: String, CodingKey {
        // Clean schema
        case mode, pureBlack, accentId, customAccentHex, customAccentGradientBottomHex,
            customAccentGradientAngleDegrees, wallpaper, chatStyles
        // Pre-cleanup New Design schema
        case designMode, newDesign, newDesignChats, newDesignCustomColors
        // Legacy Classic schema
        case followsSystem, lightTheme, darkTheme, fixedTheme
        case accents, backgrounds, chats, selectedStyle, savedStyles, messageColors
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        let hasCleanRootKey =
            container.contains(.mode)
            || container.contains(.pureBlack)
            || container.contains(.accentId)
            || container.contains(.customAccentHex)
            || container.contains(.wallpaper)
            || container.contains(.chatStyles)

        if hasCleanRootKey {
            let modeRaw = try? container.decodeIfPresent(String.self, forKey: .mode)
            let pureBlack = (try? container.decodeIfPresent(Bool.self, forKey: .pureBlack)) ?? false
            if modeRaw == "oled" {
                self.mode = .dark
            } else {
                self.mode = modeRaw.flatMap(NewDesignMode.init(rawValue:)) ?? .system
            }
            if let rawAccent = try? container.decodeIfPresent(String.self, forKey: .accentId) {
                self.accentId = NewDesignThemeCatalog.migratedAccentId(fromLegacyId: rawAccent)
            } else {
                self.accentId = nil
            }
            self.customAccentHex =
                self.accentId == nil ? (try? container.decodeIfPresent(UInt32.self, forKey: .customAccentHex)) : nil
            self.customAccentGradientBottomHex =
                self.customAccentHex != nil
                ? (try? container.decodeIfPresent(UInt32.self, forKey: .customAccentGradientBottomHex)) : nil
            self.customAccentGradientAngleDegrees =
                (self.customAccentHex != nil && self.customAccentGradientBottomHex != nil)
                ? (try? container.decodeIfPresent(Double.self, forKey: .customAccentGradientAngleDegrees)) : nil
            let decodedWallpaper = try? container.decodeIfPresent(NewDesignWallpaperChoice.self, forKey: .wallpaper)
            if decodedWallpaper == nil, modeRaw == "oled" || pureBlack {
                self.wallpaper = .preset(NewDesignWallpaperCatalog.pureBlackId)
            } else {
                self.wallpaper = decodedWallpaper
            }
            self.chatStyles = (try? container.decodeIfPresent([String: NewDesignChatStyle].self, forKey: .chatStyles)) ?? [:]
            return
        }

        let designModeRaw = try? container.decodeIfPresent(String.self, forKey: .designMode)
        let customColorMap = Self.decodeCustomColorMap(from: container)
        let legacyNewDesign = try? container.decodeIfPresent(LegacyNewDesignAppearance.self, forKey: .newDesign)
        let legacyNewDesignChats = try? container.decodeIfPresent(
            [String: LegacyNewDesignChatStyle].self, forKey: .newDesignChats)
        let legacyClassicChats = try? container.decodeIfPresent([String: LegacyClassicChatStyle].self, forKey: .chats)

        if designModeRaw != "classic", legacyNewDesign != nil || legacyNewDesignChats != nil {
            let nd = legacyNewDesign ?? LegacyNewDesignAppearance()
            self.mode = nd.mode
            let resolvedColor = Self.resolveLegacyNewDesignColor(
                chatColor: nd.chatColor,
                inlineCustomColor: nd.inlineCustomColor,
                accentId: nd.accentId,
                customAccentHex: nd.customAccentHex,
                accentHex: nd.accentHex,
                legacyFamily: nd.legacyFamily,
                includeDiguesDefault: false,
                customColorMap: customColorMap
            )
            self.accentId = resolvedColor.accentId
            self.customAccentHex = resolvedColor.customAccentHex
            self.customAccentGradientBottomHex = resolvedColor.customAccentGradientBottomHex
            self.customAccentGradientAngleDegrees = resolvedColor.customAccentGradientAngleDegrees
            if nd.wallpaper == nil, nd.pureBlack {
                self.wallpaper = .preset(NewDesignWallpaperCatalog.pureBlackId)
            } else {
                self.wallpaper = nd.wallpaper
            }

            var styles: [String: NewDesignChatStyle] = [:]
            for (key, raw) in legacyNewDesignChats ?? [:] {
                let chatColor = Self.resolveLegacyNewDesignColor(
                    chatColor: raw.chatColor,
                    inlineCustomColor: raw.inlineCustomColor,
                    accentId: raw.accentId,
                    customAccentHex: raw.customAccentHex,
                    accentHex: raw.accentHex,
                    legacyFamily: raw.legacyFamily,
                    includeDiguesDefault: true,
                    customColorMap: customColorMap
                )
                let migrated = NewDesignChatStyle(
                    accentId: chatColor.accentId,
                    customAccentHex: chatColor.customAccentHex,
                    customAccentGradientBottomHex: chatColor.customAccentGradientBottomHex,
                    customAccentGradientAngleDegrees: chatColor.customAccentGradientAngleDegrees,
                    wallpaper: raw.wallpaper
                )
                if migrated != NewDesignChatStyle() {
                    styles[key] = migrated
                }
            }
            // Merge Classic per-chat overrides for any chat without a New Design override.
            Self.mergeClassicChats(legacyClassicChats, into: &styles)
            self.chatStyles = styles
            return
        }

        // Classic schema migration (preserves custom photo wallpapers, built-in/custom themes, accents, and chat styles).
        let followsSystem = (try? container.decodeIfPresent(Bool.self, forKey: .followsSystem)) ?? true
        let lightTheme = (try? container.decodeIfPresent(String.self, forKey: .lightTheme)) ?? "classic"
        let darkTheme = (try? container.decodeIfPresent(String.self, forKey: .darkTheme)) ?? "night"
        let fixedTheme = (try? container.decodeIfPresent(String.self, forKey: .fixedTheme)) ?? "classic"
        let accents = (try? container.decodeIfPresent([String: UInt32].self, forKey: .accents)) ?? [:]
        let backgrounds = (try? container.decodeIfPresent([String: LegacyChatBackground].self, forKey: .backgrounds)) ?? [:]
        let messageColors = (try? container.decodeIfPresent([String: [UInt32]].self, forKey: .messageColors)) ?? [:]
        let selectedStyle = try? container.decodeIfPresent(String.self, forKey: .selectedStyle)
        let savedStyles = (try? container.decodeIfPresent([LegacySavedStyle].self, forKey: .savedStyles)) ?? []

        if !followsSystem {
            self.mode = (fixedTheme == "night" || fixedTheme == "nightBlue") ? .dark : .light
        } else {
            self.mode = .system
        }

        let currentStyleID = selectedStyle ?? "home"
        let baseStyle = savedStyles.first { $0.id == currentStyleID }?.base ?? currentStyleID
        let prefix = currentStyleID == "home" ? "" : "\(currentStyleID)/"

        var presetOrder: [String] = []
        let candidates =
            followsSystem
            ? [lightTheme, darkTheme, "classic", "day", "night", "nightBlue"]
            : [fixedTheme, lightTheme, darkTheme, "classic", "day", "night", "nightBlue"]
        for preset in candidates where !presetOrder.contains(preset) {
            presetOrder.append(preset)
        }

        // Global wallpaper: scan active preset keys for a custom photo first so it is never lost.
        var migratedWallpaper: NewDesignWallpaperChoice?
        for preset in presetOrder {
            if case .photo(let file, let blurred, let dimmed) = backgrounds[prefix + preset] {
                migratedWallpaper = .photo(file: file, blurred: blurred, dimmed: dimmed)
                break
            }
        }
        if migratedWallpaper == nil {
            for preset in presetOrder {
                if let bg = backgrounds[prefix + preset], let mapped = bg.migratedWallpaper() {
                    migratedWallpaper = mapped
                    break
                }
            }
        }
        if migratedWallpaper == nil, baseStyle != "home" {
            migratedWallpaper = Self.defaultWallpaper(forClassicStyle: baseStyle)
        }
        self.wallpaper = migratedWallpaper

        // Global accent / custom theme color priority: messageColors -> accents -> built-in baseStyle.
        var migratedAccentId: String?
        var migratedCustomHex: UInt32?
        var migratedCustomBottomHex: UInt32?
        let wallpaperHasPairedAccent = NewDesignWallpaperCatalog.defaultAccentId(for: migratedWallpaper) != nil
        if let colors = presetOrder.lazy.compactMap({ messageColors[prefix + $0] }).first(where: { !$0.isEmpty }) {
            if colors.count >= 2, let top = colors.first, let bottom = colors.last, top != bottom {
                migratedCustomHex = top
                migratedCustomBottomHex = bottom
            } else {
                let target = colors[0]
                if target == 0xA9309A || target == 0xD860C4 {
                    if wallpaperHasPairedAccent {
                        migratedAccentId = NewDesignThemeCatalog.defaultAccentOption.id
                    }
                } else if let matched = NewDesignThemeCatalog.classicAccentId(forHex: target)
                    ?? NewDesignThemeCatalog.matchingAccentId(forLegacyHex: target)
                {
                    migratedAccentId = matched
                } else {
                    migratedCustomHex = target
                }
            }
        } else if let hex = presetOrder.lazy.compactMap({ accents[prefix + $0] }).first {
            if hex == 0xA9309A || hex == 0xD860C4 {
                if wallpaperHasPairedAccent {
                    migratedAccentId = NewDesignThemeCatalog.defaultAccentOption.id
                }
            } else if let matched = NewDesignThemeCatalog.classicAccentId(forHex: hex)
                ?? NewDesignThemeCatalog.matchingAccentId(forLegacyHex: hex)
            {
                migratedAccentId = matched
            } else {
                migratedCustomHex = hex
            }
        } else if baseStyle == "studio" || baseStyle == "arcade" || !wallpaperHasPairedAccent {
            migratedAccentId = Self.defaultAccent(forClassicStyle: baseStyle)
        }
        self.accentId = migratedAccentId
        self.customAccentHex = migratedCustomHex
        self.customAccentGradientBottomHex = migratedCustomBottomHex

        var styles: [String: NewDesignChatStyle] = [:]
        Self.mergeClassicChats(legacyClassicChats, into: &styles)
        self.chatStyles = styles
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(mode, forKey: .mode)
        try container.encodeIfPresent(accentId, forKey: .accentId)
        try container.encodeIfPresent(customAccentHex, forKey: .customAccentHex)
        if customAccentHex != nil {
            try container.encodeIfPresent(customAccentGradientBottomHex, forKey: .customAccentGradientBottomHex)
            if customAccentGradientBottomHex != nil {
                try container.encodeIfPresent(
                    customAccentGradientAngleDegrees, forKey: .customAccentGradientAngleDegrees)
            }
        }
        try container.encodeIfPresent(wallpaper, forKey: .wallpaper)
        if !chatStyles.isEmpty {
            try container.encode(chatStyles, forKey: .chatStyles)
        }
    }

    private static func defaultWallpaper(forClassicStyle baseStyle: String) -> NewDesignWallpaperChoice? {
        switch baseStyle {
        case "spring": .preset("sage-dust")
        case "snow": .preset("ocean-mist")
        case "gem": .preset("synthwave-dusk")
        case "studio": .preset("ocean-mist")
        case "tulip": .preset("terracotta-dust")
        case "heart": .preset("plum-dust")
        case "forest": .preset("ochre-dust")
        case "arcade": .preset("rose-dust")
        default: nil
        }
    }

    private static func defaultAccent(forClassicStyle baseStyle: String) -> String? {
        switch baseStyle {
        case "spring": "gradient-sage"
        case "snow": "gradient-ocean"
        case "gem": "gradient-synthwave"
        case "studio": "teal"
        case "tulip": "gradient-terracotta"
        case "heart": "gradient-plum"
        case "forest": "amber"
        case "arcade": "purple"
        default: nil
        }
    }

    private static func mergeClassicChats(
        _ legacyChats: [String: LegacyClassicChatStyle]?,
        into styles: inout [String: NewDesignChatStyle]
    ) {
        guard let legacyChats else { return }
        for (key, style) in legacyChats where styles[key] == nil {
            let accentId = style.accent.flatMap(NewDesignThemeCatalog.migratedAccentId(fromLegacyId:))
            let wallpaper = style.background?.migratedWallpaper()
            let migrated = NewDesignChatStyle(accentId: accentId, customAccentHex: nil, wallpaper: wallpaper)
            if migrated != NewDesignChatStyle() {
                styles[key] = migrated
            }
        }
    }

    private struct ResolvedLegacyColor {
        var accentId: String?
        var customAccentHex: UInt32?
        var customAccentGradientBottomHex: UInt32?
        var customAccentGradientAngleDegrees: Double?

        init(
            accentId: String? = nil,
            customAccentHex: UInt32? = nil,
            customAccentGradientBottomHex: UInt32? = nil,
            customAccentGradientAngleDegrees: Double? = nil
        ) {
            self.accentId = accentId
            self.customAccentHex = customAccentHex
            self.customAccentGradientBottomHex = customAccentHex != nil ? customAccentGradientBottomHex : nil
            self.customAccentGradientAngleDegrees =
                (customAccentHex != nil && customAccentGradientBottomHex != nil) ? customAccentGradientAngleDegrees : nil
        }

        init(from setting: LegacyColorOrGradientSetting) {
            switch setting {
            case .solidColor(let hex):
                self.init(customAccentHex: hex)
            case .gradient(let c1, let c2, let angleRadians):
                if c1 == c2 {
                    self.init(customAccentHex: c1)
                } else {
                    let degrees = angleRadians == 0 ? nil : (angleRadians * 180.0 / .pi)
                    self.init(
                        customAccentHex: c1,
                        customAccentGradientBottomHex: c2,
                        customAccentGradientAngleDegrees: degrees
                    )
                }
            }
        }
    }

    private static func decodeCustomColorMap(
        from container: KeyedDecodingContainer<CodingKeys>
    ) -> [String: LegacyColorOrGradientSetting] {
        guard let customColors = try? container.decodeIfPresent([LegacyCustomChatColor].self, forKey: .newDesignCustomColors)
        else { return [:] }
        var map: [String: LegacyColorOrGradientSetting] = [:]
        for item in customColors {
            map[item.id] = item.setting
        }
        return map
    }

    private static func resolveLegacyNewDesignColor(
        chatColor: LegacyChatColorSetting?,
        inlineCustomColor: LegacyColorOrGradientSetting?,
        accentId: String?,
        customAccentHex: UInt32?,
        accentHex: UInt32?,
        legacyFamily: String?,
        includeDiguesDefault: Bool,
        customColorMap: [String: LegacyColorOrGradientSetting]
    ) -> ResolvedLegacyColor {
        if let chatColor {
            switch chatColor {
            case .auto:
                if let inlineCustomColor {
                    return ResolvedLegacyColor(from: inlineCustomColor)
                }
            case .builtIn(let id):
                if let mapped = NewDesignThemeCatalog.migratedAccentId(fromLegacyId: id) {
                    return ResolvedLegacyColor(accentId: mapped)
                }
            case .custom(let id):
                if let setting = customColorMap[id] {
                    return ResolvedLegacyColor(from: setting)
                }
            }
        }
        if let inlineCustomColor {
            return ResolvedLegacyColor(from: inlineCustomColor)
        }
        if let accentId, let mapped = NewDesignThemeCatalog.migratedAccentId(fromLegacyId: accentId) {
            return ResolvedLegacyColor(accentId: mapped)
        }
        if let customAccentHex {
            return ResolvedLegacyColor(customAccentHex: customAccentHex)
        }
        if let accentHex {
            if accentHex == 0xA9309A || accentHex == 0xD860C4 {
                return ResolvedLegacyColor(accentId: includeDiguesDefault ? "magenta" : nil)
            }
            if let matched = NewDesignThemeCatalog.classicAccentId(forHex: accentHex)
                ?? NewDesignThemeCatalog.matchingAccentId(forLegacyHex: accentHex)
            {
                return ResolvedLegacyColor(accentId: matched)
            }
            return ResolvedLegacyColor(customAccentHex: accentHex)
        }
        if let legacyFamily {
            let mapped: String? =
                switch legacyFamily {
                case "tokyoNight": "blue"
                case "catppuccin": "purple"
                case "gruvbox": "amber"
                case "monokai", "cyberpunk": "rose"
                case "digues": includeDiguesDefault ? "magenta" : nil
                default: nil
                }
            return ResolvedLegacyColor(accentId: mapped)
        }
        return ResolvedLegacyColor()
    }
}

enum NewDesignWallpaperChoice: Codable, Hashable, Sendable {
    case plain
    case preset(String)
    case photo(file: String, blurred: Bool, dimmed: Bool)

    private enum CodingKeys: String, CodingKey {
        case plain, preset, photo
    }

    private enum PresetKeys: String, CodingKey { case _0 }
    private enum PhotoKeys: String, CodingKey { case file, blurred, dimmed }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.plain) {
            self = .plain
        } else if let nested = try? container.nestedContainer(keyedBy: PresetKeys.self, forKey: .preset),
            let id = try? nested.decode(String.self, forKey: ._0)
        {
            let canonical = NewDesignWallpaperCatalog.canonicalId(id)
            if canonical == NewDesignWallpaperCatalog.noneId || !NewDesignWallpaperCatalog.isKnownPresetId(canonical) {
                self = .plain
            } else {
                self = .preset(canonical)
            }
        } else if let nested = try? container.nestedContainer(keyedBy: PhotoKeys.self, forKey: .photo),
            let file = try? nested.decode(String.self, forKey: .file)
        {
            let blurred = (try? nested.decode(Bool.self, forKey: .blurred)) ?? false
            let dimmed = (try? nested.decode(Bool.self, forKey: .dimmed)) ?? false
            self = .photo(file: file, blurred: blurred, dimmed: dimmed)
        } else {
            self = .plain
        }
    }
}

struct NewDesignChatStyle: Codable, Hashable, Sendable {
    var accentId: String?
    var customAccentHex: UInt32?
    var customAccentGradientBottomHex: UInt32?
    var customAccentGradientAngleDegrees: Double?
    var wallpaper: NewDesignWallpaperChoice?

    var hasExplicitAccent: Bool {
        explicitAccentPair() != nil
    }

    func explicitAccentPair() -> NewDesignAccentPair? {
        if let customAccentHex {
            return NewDesignThemeCatalog.derivedAccentPair(
                from: customAccentHex,
                gradientBottom: customAccentGradientBottomHex,
                gradientAngleDegrees: customAccentGradientAngleDegrees
            )
        }
        if let accentId, let option = NewDesignThemeCatalog.accentOption(id: accentId) {
            return option.pair
        }
        return nil
    }

    mutating func selectTheme(_ themeId: String?) {
        accentId = themeId.flatMap { NewDesignWallpaperCatalog.preset(id: $0)?.defaultAccentId }
        customAccentHex = nil
        customAccentGradientBottomHex = nil
        customAccentGradientAngleDegrees = nil
        wallpaper = themeId == nil ? nil : .plain
    }

    mutating func selectWallpaperOnly(
        _ choice: NewDesignWallpaperChoice,
        fallbackAccentId: String?,
        fallbackCustomHex: UInt32?,
        fallbackCustomBottomHex: UInt32? = nil,
        fallbackCustomAngleDegrees: Double? = nil
    ) {
        let previousWallpaper = wallpaper
        if accentId == nil, customAccentHex == nil {
            if let previousAccent = NewDesignWallpaperCatalog.defaultAccentId(for: previousWallpaper) {
                accentId = previousAccent
            } else if NewDesignWallpaperCatalog.defaultAccentId(for: choice) != nil {
                accentId = fallbackAccentId
                customAccentHex = fallbackCustomHex
                customAccentGradientBottomHex = fallbackCustomHex != nil ? fallbackCustomBottomHex : nil
                customAccentGradientAngleDegrees =
                    (fallbackCustomHex != nil && fallbackCustomBottomHex != nil) ? fallbackCustomAngleDegrees : nil
            }
        }
        wallpaper = choice
        if let paired = NewDesignWallpaperCatalog.defaultAccentId(for: choice),
            accentId == paired, customAccentHex == nil
        {
            accentId = nil
        }
    }

    mutating func selectAccent(_ option: NewDesignAccentOption) {
        accentId = option.id
        customAccentHex = nil
        customAccentGradientBottomHex = nil
        customAccentGradientAngleDegrees = nil
    }

    mutating func selectCustomAccent(
        _ topHex: UInt32,
        gradientBottom: UInt32? = nil,
        gradientAngleDegrees: Double? = nil
    ) {
        accentId = nil
        customAccentHex = topHex
        customAccentGradientBottomHex = gradientBottom
        customAccentGradientAngleDegrees = gradientBottom != nil ? gradientAngleDegrees : nil
    }
}

// MARK: - Legacy Decoders (Migration Only)

private struct LegacySavedStyle: Decodable {
    let id: String
    let base: String
}

private struct LegacyClassicChatStyle: Decodable {
    let accent: String?
    let background: LegacyChatBackground?
}

private enum LegacyChatBackground: Decodable {
    case scenery(String, blurred: Bool, dimmed: Bool)
    case pattern(id: String, colors: [UInt32], intensity: Double)
    case gradient(colors: [UInt32])
    case solid(UInt32)
    case photo(file: String, blurred: Bool, dimmed: Bool)

    private enum CodingKeys: String, CodingKey {
        case scenery, pattern, gradient, solid, photo
    }
    private enum SceneryKeys: String, CodingKey { case _0, blurred, dimmed }
    private enum PatternKeys: String, CodingKey { case id, colors, intensity }
    private enum GradientKeys: String, CodingKey { case colors }
    private enum SolidKeys: String, CodingKey { case _0 }
    private enum PhotoKeys: String, CodingKey { case file, blurred, dimmed }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let nested = try? container.nestedContainer(keyedBy: PhotoKeys.self, forKey: .photo),
            let file = try? nested.decode(String.self, forKey: .file)
        {
            self = .photo(
                file: file,
                blurred: (try? nested.decode(Bool.self, forKey: .blurred)) ?? false,
                dimmed: (try? nested.decode(Bool.self, forKey: .dimmed)) ?? false
            )
        } else if let nested = try? container.nestedContainer(keyedBy: SceneryKeys.self, forKey: .scenery),
            let scene = try? nested.decode(String.self, forKey: ._0)
        {
            self = .scenery(
                scene,
                blurred: (try? nested.decode(Bool.self, forKey: .blurred)) ?? false,
                dimmed: (try? nested.decode(Bool.self, forKey: .dimmed)) ?? false
            )
        } else if let nested = try? container.nestedContainer(keyedBy: SolidKeys.self, forKey: .solid),
            let hex = try? nested.decode(UInt32.self, forKey: ._0)
        {
            self = .solid(hex)
        } else if let nested = try? container.nestedContainer(keyedBy: GradientKeys.self, forKey: .gradient),
            let colors = try? nested.decode([UInt32].self, forKey: .colors)
        {
            self = .gradient(colors: colors)
        } else if let nested = try? container.nestedContainer(keyedBy: PatternKeys.self, forKey: .pattern),
            let id = try? nested.decode(String.self, forKey: .id),
            let colors = try? nested.decode([UInt32].self, forKey: .colors)
        {
            self = .pattern(id: id, colors: colors, intensity: (try? nested.decode(Double.self, forKey: .intensity)) ?? 0)
        } else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Unknown legacy background"))
        }
    }

    func migratedWallpaper() -> NewDesignWallpaperChoice? {
        switch self {
        case .photo(let file, let blurred, let dimmed):
            .photo(file: file, blurred: blurred, dimmed: dimmed)
        case .scenery(let scene, _, _):
            switch scene {
            case "nebula": .preset("synthwave-dusk")
            case "forest": .preset("sage-dust")
            case "coffee": .preset("warm-sand")
            default: nil
            }
        case .solid(let hex):
            if hex == 0xFFFFFF {
                .plain
            } else if hex == 0x000000 {
                .preset(NewDesignWallpaperCatalog.pureBlackId)
            } else {
                .preset(NewDesignWallpaperCatalog.nearestFixedWallpaperId(to: hex))
            }
        case .gradient(let colors), .pattern(_, let colors, _):
            colors.isEmpty ? nil : .preset(NewDesignWallpaperCatalog.nearestFixedWallpaperId(toAverageOf: colors))
        }
    }
}

private enum LegacyColorOrGradientSetting: Decodable {
    case solidColor(UInt32)
    case gradient(color1: UInt32, color2: UInt32, angleRadians: Double)

    private enum CodingKeys: String, CodingKey {
        case solidColor, gradient
    }
    private enum SolidKeys: String, CodingKey { case _0 }
    private enum GradientKeys: String, CodingKey { case color1, color2, angleRadians }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let nested = try? container.nestedContainer(keyedBy: SolidKeys.self, forKey: .solidColor),
            let hex = try? nested.decode(UInt32.self, forKey: ._0)
        {
            self = .solidColor(hex)
        } else if let nested = try? container.nestedContainer(keyedBy: GradientKeys.self, forKey: .gradient),
            let c1 = try? nested.decode(UInt32.self, forKey: .color1),
            let c2 = try? nested.decode(UInt32.self, forKey: .color2)
        {
            self = .gradient(
                color1: c1, color2: c2, angleRadians: (try? nested.decode(Double.self, forKey: .angleRadians)) ?? 0)
        } else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Unknown color setting"))
        }
    }
}

private struct LegacyCustomChatColor: Decodable {
    let id: String
    let setting: LegacyColorOrGradientSetting
}

private enum LegacyChatColorSetting: Decodable {
    case auto
    case builtIn(String)
    case custom(String)

    private enum CodingKeys: String, CodingKey { case type, id }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try? container.decode(String.self, forKey: .type)
        let id = try? container.decodeIfPresent(String.self, forKey: .id)
        switch type {
        case "builtIn":
            if let id, !id.isEmpty { self = .builtIn(id) } else { self = .auto }
        case "custom":
            if let id, !id.isEmpty { self = .custom(id) } else { self = .auto }
        default:
            self = .auto
        }
    }
}

private struct LegacyNewDesignAppearance: Decodable {
    var mode: NewDesignMode = .system
    var pureBlack = false
    var chatColor: LegacyChatColorSetting?
    var inlineCustomColor: LegacyColorOrGradientSetting?
    var accentId: String?
    var customAccentHex: UInt32?
    var accentHex: UInt32?
    var legacyFamily: String?
    var wallpaper: NewDesignWallpaperChoice?

    private enum CodingKeys: String, CodingKey {
        case family, mode, pureBlack, chatColor, inlineCustomColor, accentId, customAccentHex, accentHex, wallpaper, wallpaperId
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        legacyFamily = try? container.decodeIfPresent(String.self, forKey: .family)
        let modeRaw = try? container.decodeIfPresent(String.self, forKey: .mode)
        if modeRaw == "oled" {
            mode = .dark
            pureBlack = true
        } else {
            mode = modeRaw.flatMap(NewDesignMode.init(rawValue:)) ?? .system
            pureBlack = (try? container.decodeIfPresent(Bool.self, forKey: .pureBlack)) ?? false
        }
        chatColor = try? container.decodeIfPresent(LegacyChatColorSetting.self, forKey: .chatColor)
        inlineCustomColor = try? container.decodeIfPresent(LegacyColorOrGradientSetting.self, forKey: .inlineCustomColor)
        accentId = try? container.decodeIfPresent(String.self, forKey: .accentId)
        customAccentHex = try? container.decodeIfPresent(UInt32.self, forKey: .customAccentHex)
        accentHex = try? container.decodeIfPresent(UInt32.self, forKey: .accentHex)

        if let decodedWallpaper = try? container.decodeIfPresent(NewDesignWallpaperChoice.self, forKey: .wallpaper) {
            wallpaper = decodedWallpaper
        } else if let legacyWallpaperId = try? container.decodeIfPresent(String.self, forKey: .wallpaperId) {
            let canonical = NewDesignWallpaperCatalog.canonicalId(legacyWallpaperId)
            wallpaper =
                (canonical == NewDesignWallpaperCatalog.noneId || !NewDesignWallpaperCatalog.isKnownPresetId(canonical))
                ? .plain
                : .preset(canonical)
        } else {
            wallpaper = nil
        }
    }
}

private struct LegacyNewDesignChatStyle: Decodable {
    var chatColor: LegacyChatColorSetting?
    var inlineCustomColor: LegacyColorOrGradientSetting?
    var accentId: String?
    var customAccentHex: UInt32?
    var accentHex: UInt32?
    var legacyFamily: String?
    var wallpaper: NewDesignWallpaperChoice?

    private enum CodingKeys: String, CodingKey {
        case family, chatColor, inlineCustomColor, accentId, customAccentHex, accentHex, wallpaper
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        legacyFamily = try? container.decodeIfPresent(String.self, forKey: .family)
        chatColor = try? container.decodeIfPresent(LegacyChatColorSetting.self, forKey: .chatColor)
        inlineCustomColor = try? container.decodeIfPresent(LegacyColorOrGradientSetting.self, forKey: .inlineCustomColor)
        accentId = try? container.decodeIfPresent(String.self, forKey: .accentId)
        customAccentHex = try? container.decodeIfPresent(UInt32.self, forKey: .customAccentHex)
        accentHex = try? container.decodeIfPresent(UInt32.self, forKey: .accentHex)
        wallpaper = try? container.decodeIfPresent(NewDesignWallpaperChoice.self, forKey: .wallpaper)
    }
}

// MARK: - Store

/// Owns the persisted `AppearanceSettings` and the photos chat backgrounds use.
@MainActor @Observable
final class AppearanceStore {
    #if os(macOS)
        static let shared = AppearanceStore()
    #endif
    static let defaultsKey = "appearance"
    static let photoDirectory = URL.applicationSupportDirectory.appending(path: "Wallpapers", directoryHint: .isDirectory)

    var settings: AppearanceSettings {
        didSet {
            guard settings != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(settings), forKey: Self.defaultsKey)
            if settings.wallpaper != oldValue.wallpaper || settings.chatStyles != oldValue.chatStyles {
                discardPhotos(oldValue.wallpaperFiles.subtracting(settings.wallpaperFiles))
            }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    /// Pruning deletes unknown files here, so tests pass their own directory.
    @ObservationIgnored private let photoDirectory: URL
    @ObservationIgnored private var photos: [String: WallpaperImage] = [:]
    @ObservationIgnored private var draftPhotos: [String: Data] = [:]

    init(defaults: UserDefaults = .standard, photoDirectory: URL = AppearanceStore.photoDirectory) {
        self.defaults = defaults
        self.photoDirectory = photoDirectory
        settings =
            defaults.data(forKey: Self.defaultsKey)
            .flatMap { try? JSONDecoder().decode(AppearanceSettings.self, from: $0) } ?? AppearanceSettings()
    }

    func update(_ change: (inout AppearanceSettings) -> Void) {
        var next = settings
        change(&next)
        settings = next
    }

    func updateChat(_ chat: String, _ change: (inout NewDesignChatStyle) -> Void) {
        var style = settings.chatStyles[chat] ?? NewDesignChatStyle()
        change(&style)
        settings.chatStyles[chat] = style == NewDesignChatStyle() ? nil : style
    }

    func theme(isDark: Bool, chat: String? = nil) -> DiguesTheme {
        settings.theme(isDark: isDark, chat: chat, photo: photo(named:))
    }

    func appTheme(isDark: Bool) -> DiguesTheme {
        settings.appTheme(isDark: isDark)
    }

    func chatTheme(isDark: Bool, chat: String? = nil) -> DiguesTheme {
        settings.chatTheme(isDark: isDark, chat: chat, photo: photo(named:))
    }

    func photo(named file: String) -> WallpaperImage? { photos[file] }

    /// Keep persisted photo handles ready before a chat or theme tile asks for its first frame.
    func prepareWallpapers() async {
        let needed = settings.wallpaperFiles.subtracting(photos.keys)
        guard !needed.isEmpty else { return }
        let loaded = await Self.readPhotos(needed, directory: photoDirectory)
        guard !Task.isCancelled else { return }
        let current = settings.wallpaperFiles
        for (file, image) in loaded where current.contains(file) { photos[file] = image }
    }

    @concurrent private static func readPhotos(_ files: Set<String>, directory: URL) async -> [String: WallpaperImage] {
        var images: [String: WallpaperImage] = [:]
        for file in files where !Task.isCancelled && isFileName(file) {
            images[file] = WallpaperImage.readWallpaper(at: directory.appending(path: file))
        }
        return images
    }

    func importPhoto(_ data: Data) async throws -> String {
        let (image, jpeg) = try await Self.preparePhoto(data)
        try Task.checkCancellation()
        let file = "\(UUID().uuidString).jpg"
        photos[file] = image
        draftPhotos[file] = jpeg
        return file
    }

    /// The draft stays in memory until Apply, so cancelling or quitting leaves no private photo on disk.
    func persistPhoto(file: String) async throws {
        guard Self.isFileName(file), let data = draftPhotos[file] else { return }
        try await Self.writePhoto(data, file: file, directory: photoDirectory)
        draftPhotos[file] = nil
        guard !Task.isCancelled else {
            discardPhotos([file])
            throw CancellationError()
        }
    }

    @concurrent private static func preparePhoto(_ data: Data) async throws -> (WallpaperImage, Data) {
        try Task.checkCancellation()
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let pixels = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }
        let image = WallpaperImage.fromWallpaperPixels(pixels)
        guard let jpeg = image.jpegData(compressionQuality: 0.85) else { throw CocoaError(.fileWriteUnknown) }
        try Task.checkCancellation()
        return (image, jpeg)
    }

    @concurrent private static func writePhoto(_ data: Data, file: String, directory: URL) async throws {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appending(path: file), options: .atomic)
    }

    func discardPhotos(_ candidates: Set<String>) {
        var files = candidates.subtracting(settings.wallpaperFiles).filter(Self.isFileName)
        for file in files {
            photos[file] = nil
            if draftPhotos.removeValue(forKey: file) != nil { files.remove(file) }
        }
        guard !files.isEmpty else { return }
        Task { [photoDirectory] in await Self.removePhotos(files, directory: photoDirectory) }
    }

    @concurrent private static func removePhotos(_ files: Set<String>, directory: URL) async {
        for file in files {
            try? FileManager.default.removeItem(at: directory.appending(path: file))
        }
    }

    private nonisolated static func isFileName(_ value: String) -> Bool {
        !value.isEmpty && value != "." && value != ".." && value == (value as NSString).lastPathComponent
    }
}
