import ImageIO
import SwiftUI

/// How the iPhone home chat list is presented, selected in Appearance settings.
enum HomeDisplayMode: String, Codable, Hashable, CaseIterable, Identifiable {
    case classic
    case modern

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: String(localized: "Classic")
        case .modern: String(localized: "Modern")
        }
    }
}

/// Wallpaper selection in Modern mode: inherited (per-chat), plain canvas, a catalog preset, or a photo.
enum ModernWallpaperChoice: Equatable, Hashable, Sendable {
    case inherit
    case none
    case preset(String)
    case photo(ChatBackground)
}

/// What the user picked on the Appearance screen. Stored as JSON in UserDefaults and resolved into the
/// `DiguesTheme` the root view puts in the environment.
struct AppearanceSettings: Codable, Hashable {
    /// On: `lightTheme` / `darkTheme` follow the system appearance. Off: `fixedTheme` everywhere.
    var followsSystem = true
    var lightTheme = DiguesThemePreset.classic
    var darkTheme = DiguesThemePreset.night
    var fixedTheme = DiguesThemePreset.classic
    /// Accent per theme as `0xRRGGBB`, keyed by preset raw value. A missing entry keeps the theme's own.
    var accents: [String: UInt32] = [:]
    /// Chat background per theme, keyed by preset raw value. A missing entry is the theme's own wallpaper.
    var backgrounds: [String: ChatBackground] = [:]
    /// Per-conversation overrides, keyed by `chatKey(accountId:chatId:)`. Only on this device.
    var chats: [String: ChatStyle] = [:]

    /// Optional so preferences saved before the theme gallery still decode.
    var selectedStyle: String?
    var savedStyles: [SavedChatTheme]? {
        didSet {
            // A deleted style takes its wallpaper gallery with it, so its photos can be pruned.
            for id in Set((oldValue ?? []).map(\.id)).subtracting((savedStyles ?? []).map(\.id)) {
                for preset in DiguesThemePreset.allCases { wallpaperGallery?["\(id)/\(preset.rawValue)"] = nil }
            }
        }
    }
    /// Applied custom wallpapers kept for reuse, newest first, keyed by chat key or theme key.
    var wallpaperGallery: [String: [ChatBackground]]?
    var messageColors: [String: [UInt32]]?
    var nightRule: NightRule?
    /// An explicit preset replaces the desktop's initial system palette, even when its name is the default.
    var selectedMacPresets: Set<DiguesThemePreset>?
    /// Optional so preferences saved before the Modern home mode still decode.
    var homeMode: HomeDisplayMode?
    var modern: ModernAppearance?
    var modernWallpaperId: String?
    var layout: ModernLayout?

    var resolvedHomeMode: HomeDisplayMode { homeMode ?? .classic }
    var resolvedModern: ModernAppearance { modern ?? ModernAppearance() }
    var resolvedLayout: ModernLayout { (layout ?? ModernLayout()).normalized() }

    static func chatKey(accountId: Int, chatId: Int) -> String { "\(accountId):\(chatId)" }

    /// A removed profile takes its conversation styles and their wallpaper galleries; the store then prunes
    /// the photos nothing else uses.
    mutating func forget(accountId: Int) {
        let prefix = "\(accountId):"
        chats = chats.filter { !$0.key.hasPrefix(prefix) }
        if let gallery = wallpaperGallery?.filter({ !$0.key.hasPrefix(prefix) }) {
            wallpaperGallery = gallery.isEmpty ? nil : gallery
        }
    }

    /// The stored background for a theme, or for one chat when `chat` is set.
    func background(_ preset: DiguesThemePreset, chat: String?) -> ChatBackground? {
        if let chat { return chats[chat]?.background }
        return backgrounds[themeKey(preset)]
    }

    mutating func setBackground(_ background: ChatBackground?, _ preset: DiguesThemePreset, chat: String?) {
        if let chat {
            chats[chat, default: ChatStyle()].background = background
        } else {
            backgrounds[themeKey(preset)] = background
        }
        if let chat, chats[chat] == ChatStyle() { chats[chat] = nil }
    }

    func savedWallpapers(_ preset: DiguesThemePreset, chat: String?) -> [ChatBackground] {
        wallpaperGallery?[chat ?? themeKey(preset)] ?? []
    }

    mutating func setSavedWallpapers(_ wallpapers: [ChatBackground], _ preset: DiguesThemePreset, chat: String?) {
        var gallery = wallpaperGallery ?? [:]
        gallery[chat ?? themeKey(preset)] = wallpapers.isEmpty ? nil : wallpapers
        wallpaperGallery = gallery.isEmpty ? nil : gallery
    }

    mutating func setChatAccent(_ id: String?, chat: String) {
        chats[chat, default: ChatStyle()].accent = id
        if chats[chat] == ChatStyle() { chats[chat] = nil }
    }

    mutating func setChatModernTheme(
        family: ModernThemeFamily?,
        accentIndex: Int?,
        customAccentHex: UInt32? = nil,
        chat: String
    ) {
        chats[chat, default: ChatStyle()].modernFamily = family
        chats[chat, default: ChatStyle()].modernAccentIndex = accentIndex
        chats[chat, default: ChatStyle()].modernCustomAccentHex = customAccentHex
        if chats[chat] == ChatStyle() { chats[chat] = nil }
    }

    func modernWallpaperChoice(forChat chat: String?) -> ModernWallpaperChoice {
        if let chat {
            let style = chats[chat]
            if let background = style?.background {
                return .photo(background)
            }
            if let wallpaperId = style?.modernWallpaperId {
                if wallpaperId == ModernWallpaperCatalog.noneId { return .none }
                return .preset(
                    ModernWallpaperCatalog.preset(id: wallpaperId) != nil
                        ? wallpaperId : ModernWallpaperCatalog.themeGrainId)
            }
            return .inherit
        }
        if let wallpaperId = modernWallpaperId {
            if wallpaperId == ModernWallpaperCatalog.noneId { return .none }
            return .preset(
                ModernWallpaperCatalog.preset(id: wallpaperId) != nil
                    ? wallpaperId : ModernWallpaperCatalog.themeGrainId)
        }
        let defaultId = resolvedModern.family.defaultWallpaperId
        if defaultId == ModernWallpaperCatalog.noneId { return .none }
        return .preset(defaultId)
    }

    mutating func setModernWallpaperChoice(_ choice: ModernWallpaperChoice, chat: String?) {
        if let chat {
            switch choice {
            case .inherit:
                chats[chat]?.background = nil
                chats[chat]?.modernWallpaperId = nil
            case .none:
                chats[chat, default: ChatStyle()].background = nil
                chats[chat, default: ChatStyle()].modernWallpaperId = ModernWallpaperCatalog.noneId
            case .preset(let id):
                chats[chat, default: ChatStyle()].background = nil
                chats[chat, default: ChatStyle()].modernWallpaperId = id
            case .photo(let background):
                chats[chat, default: ChatStyle()].background = background
                chats[chat, default: ChatStyle()].modernWallpaperId = nil
            }
            if chats[chat] == ChatStyle() { chats[chat] = nil }
        } else {
            switch choice {
            case .inherit:
                modernWallpaperId = nil
            case .none:
                modernWallpaperId = ModernWallpaperCatalog.noneId
            case .preset(let id):
                modernWallpaperId = id == resolvedModern.family.defaultWallpaperId ? nil : id
            case .photo:
                break
            }
        }
    }

    mutating func setModernWallpaper(_ id: String?, chat: String?) {
        if let id {
            setModernWallpaperChoice(id == ModernWallpaperCatalog.noneId ? .none : .preset(id), chat: chat)
        } else {
            setModernWallpaperChoice(.inherit, chat: chat)
        }
    }

    func resolvedModern(forChat chat: String?) -> ModernAppearance {
        var effective = resolvedModern
        if let style = chat.flatMap({ chats[$0] }) {
            if let family = style.modernFamily, family != effective.family {
                effective.family = family
                effective.accentIndex = style.modernAccentIndex
                effective.customAccentHex = style.modernCustomAccentHex
                effective.secondaryAccentHex = nil
                effective.bubbleShape = nil
                effective.bubbleFill = nil
                effective.iconStyle = nil
                effective.font = nil
            } else if let custom = style.modernCustomAccentHex {
                effective.customAccentHex = custom
                effective.accentIndex = nil
            } else if let idx = style.modernAccentIndex {
                effective.accentIndex = idx
                effective.customAccentHex = nil
            }
        }
        return effective
    }

    /// The theme shown for a system appearance.
    func preset(isDark: Bool) -> DiguesThemePreset {
        followsSystem ? (isDark ? darkTheme : lightTheme) : fixedTheme
    }

    /// Forced appearance for a fixed theme, so system controls match it; nil follows the system.
    var colorScheme: ColorScheme? {
        if resolvedHomeMode == .modern {
            return resolvedModern.preferredColorScheme
        }
        return followsSystem ? nil : (fixedTheme.isDark ? .dark : .light)
    }

    /// Selects a theme the way tapping its thumbnail does. While following the system, a theme for the
    /// other appearance can't show, so it becomes the fixed theme instead.
    mutating func select(_ preset: DiguesThemePreset, currentlyDark: Bool) {
        if followsSystem, preset.isDark == currentlyDark {
            if preset.isDark { darkTheme = preset } else { lightTheme = preset }
        } else {
            followsSystem = false
            fixedTheme = preset
        }
    }

    /// Switches following the system on or off, keeping the theme on screen where it can.
    mutating func setFollowsSystem(_ on: Bool, currentlyDark: Bool) {
        guard on != followsSystem else { return }
        if on {
            if fixedTheme.isDark { darkTheme = fixedTheme } else { lightTheme = fixedTheme }
        } else {
            fixedTheme = preset(isDark: currentlyDark)
        }
        followsSystem = on
    }

    /// `preset` with the accent override and its chat background applied.
    func theme(
        _ preset: DiguesThemePreset, chat: String? = nil,
        photo: (String) -> WallpaperImage? = { _ in nil }
    ) -> DiguesTheme {
        if resolvedHomeMode == .modern {
            let effective = resolvedModern(forChat: chat)
            let flavour = effective.resolvedFlavour(systemIsDark: preset.isDark)
            var theme = ModernThemeCatalog.theme(for: effective, isDark: preset.isDark)
            let style = chat.flatMap { chats[$0] }
            theme.wallpaper = resolvedModernWallpaper(
                style: style,
                flavour: flavour,
                accentRGB: effective.accentOverrideRGB,
                grainScale: effective.resolvedGrain,
                over: theme.wallpaper,
                photo: photo
            )
            if let harmonized = ModernWallpaperCatalog.harmonizedIncomingBubble(
                for: theme.wallpaper, flavour: flavour, accentRGB: effective.accentOverrideRGB
            ) {
                theme.bubbles.incomingFill = harmonized.fill
                theme.bubbles.incomingHighlightedFill = harmonized.highlightedFill
                theme.bubbles.incomingStroke = harmonized.stroke
            }
            return theme
        }
        var theme = preset.theme
        baseStyle(for: currentStyleID).apply(to: &theme)
        let key = themeKey(preset)
        let style = chat.flatMap { chats[$0] }
        let chatAccent = style?.accent.flatMap { id in AccentChoice.all.first { $0.id == id } }
        if let accent = chatAccent?.hex(isDark: preset.isDark) ?? accents[key] {
            theme.applyAccent(Color(hex: accent))
            // Pattern wallpapers take the accent's colours and pattern; plain ones (Day) stay as they are.
            if let choice = AccentChoice.all.first(where: { $0.hex(isDark: preset.isDark) == accent }),
                theme.wallpaper.kind == .meshWithPattern
            {
                theme.wallpaper.meshColors = choice.mesh(isDark: preset.isDark).map { Color(hex: $0) }
                theme.wallpaper.patternId = WallpaperPattern.resolvedId(choice.pattern)
            }
        }
        if chatAccent == nil, let colors = messageColors?[key] {
            theme.setMessageColors(colors.map { Color(hex: $0) })
        }
        if let palette = (style?.background ?? backgrounds[key])?.palette(over: theme.wallpaper, photo: photo) {
            theme.wallpaper = palette
        }
        return theme
    }
}

/// What one conversation overrides; nil fields follow the global settings.
struct ChatStyle: Codable, Hashable {
    /// `AccentChoice.id`, so the shade follows light and dark.
    var accent: String?
    /// One background for both appearances.
    var background: ChatBackground?
    /// Per-chat Modern theme family override; nil inherits the global Modern family.
    var modernFamily: ModernThemeFamily?
    /// Per-chat Modern accent index override; nil inherits the family's default (or global when family is nil).
    var modernAccentIndex: Int?
    /// Per-chat custom Modern accent RGB override (`0xRRGGBB`); takes precedence over `modernAccentIndex`.
    var modernCustomAccentHex: UInt32?
    /// Per-chat bundled Modern wallpaper id; nil inherits the global Modern wallpaper.
    var modernWallpaperId: String?

    init(
        accent: String? = nil,
        background: ChatBackground? = nil,
        modernFamily: ModernThemeFamily? = nil,
        modernAccentIndex: Int? = nil,
        modernCustomAccentHex: UInt32? = nil,
        modernWallpaperId: String? = nil
    ) {
        self.accent = accent
        self.background = background
        self.modernFamily = modernFamily
        self.modernAccentIndex = modernAccentIndex
        self.modernCustomAccentHex = modernCustomAccentHex
        self.modernWallpaperId = modernWallpaperId
    }

    private enum CodingKeys: String, CodingKey {
        case accent, background, modernFamily, modernAccentIndex, modernCustomAccentHex, modernWallpaperId
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.accent = try container.decodeIfPresent(String.self, forKey: .accent)
        self.background = try container.decodeIfPresent(ChatBackground.self, forKey: .background)
        self.modernAccentIndex = try container.decodeIfPresent(Int.self, forKey: .modernAccentIndex)
        self.modernCustomAccentHex =
            (try? container.decodeIfPresent(UInt32.self, forKey: .modernCustomAccentHex))
            ?? (try? container.decodeIfPresent(String.self, forKey: .modernCustomAccentHex))
            .flatMap(ModernAppearance.decodeHexColor)
        self.modernWallpaperId = try container.decodeIfPresent(String.self, forKey: .modernWallpaperId)

        if let familyRaw = try container.decodeIfPresent(String.self, forKey: .modernFamily) {
            if let decoded = ModernThemeFamily(rawValue: familyRaw) {
                self.modernFamily = decoded
            } else if let migratedHex = ModernAppearance.migratedAccentHex(forRemovedFamily: familyRaw) {
                self.modernFamily = .digues
                if self.modernCustomAccentHex == nil {
                    self.modernCustomAccentHex = migratedHex
                }
            } else {
                self.modernFamily = nil
            }
        } else {
            self.modernFamily = nil
        }
    }
}

/// A chat background as the user configured it. Colours are `0xRRGGBB`.
enum ChatBackground: Codable, Hashable, Sendable {
    enum Scenery: String, Codable, CaseIterable, Sendable {
        case nebula, forest, coffee

        var name: LocalizedStringResource {
            switch self {
            case .nebula: "Nebula"
            case .forest: "Forest"
            case .coffee: "Coffee"
            }
        }
    }

    case scenery(Scenery, blurred: Bool, dimmed: Bool)
    /// Pattern over a 1–4 colour gradient. Intensity is -1…1 like `WallpaperPalette.patternIntensity`.
    case pattern(id: String, colors: [UInt32], intensity: Double)
    case gradient(colors: [UInt32])
    case solid(UInt32)
    /// `file` lives in `AppearanceStore.photoDirectory`.
    case photo(file: String, blurred: Bool, dimmed: Bool)

    /// The background a theme ships with.
    init(_ palette: DiguesTheme.WallpaperPalette) {
        let colors = palette.meshColors.map(\.rgbHex)
        switch palette.kind {
        case .meshWithPattern:
            self = .pattern(id: palette.patternId, colors: colors, intensity: palette.patternIntensity)
        case .gradient:
            self = .gradient(colors: colors)
        case .solid, .photo:
            self = .solid(palette.baseBackground.rgbHex)
        }
    }

    /// The palette to draw, built over the theme's own one; nil when it can't be drawn (no colours,
    /// missing photo), so the theme's wallpaper stays.
    func palette(
        over base: DiguesTheme.WallpaperPalette,
        photo: (String) -> WallpaperImage?
    ) -> DiguesTheme.WallpaperPalette? {
        switch self {
        case .pattern(let id, let hexes, let intensity):
            guard let first = hexes.first else { return nil }
            // Lines lit by the gradient need a dark base: the theme's own when it has one.
            let darkBase = base.kind == .meshWithPattern && base.patternIntensity < 0 ? base.baseBackground : .black
            return .init(
                kind: .meshWithPattern, baseBackground: intensity < 0 ? darkBase : Color(hex: first),
                meshColors: hexes.map { Color(hex: $0) }, patternIntensity: max(-1, min(1, intensity)),
                patternId: WallpaperPattern.resolvedId(id))
        case .gradient(let hexes):
            guard let first = hexes.first else { return nil }
            return .init(
                kind: .gradient, baseBackground: Color(hex: first), meshColors: hexes.map { Color(hex: $0) },
                patternIntensity: 0)
        case .solid(let hex):
            return .init(kind: .solid, baseBackground: Color(hex: hex), meshColors: [Color(hex: hex)], patternIntensity: 0)
        case .scenery(let scene, let blurred, let dimmed):
            guard let image = WallpaperImage.namedWallpaper("WallpaperPhoto-\(scene.rawValue)") else { return nil }
            return .init(
                kind: .photo(image, blurred: blurred, dimmed: dimmed), baseBackground: base.baseBackground,
                meshColors: base.meshColors, patternIntensity: 0)
        case .photo(let file, let blurred, let dimmed):
            guard let image = photo(file) else { return nil }
            return .init(
                kind: .photo(image, blurred: blurred, dimmed: dimmed), baseBackground: base.baseBackground,
                meshColors: base.meshColors, patternIntensity: 0)
        }
    }
}

/// One accent circle on the Appearance screen: a light and a dark shade of the same hue, each with the
/// wallpaper colours that go with it, plus the pattern it brings along.
struct AccentChoice: Identifiable {
    let id: String
    let name: LocalizedStringResource
    let light: UInt32
    let dark: UInt32
    let lightMesh: [UInt32]
    let darkMesh: [UInt32]
    let pattern: String

    func hex(isDark: Bool) -> UInt32 { isDark ? dark : light }
    func mesh(isDark: Bool) -> [UInt32] { isDark ? darkMesh : lightMesh }

    static let all: [AccentChoice] = [
        .init(
            id: "blue", name: "Blue", light: 0x007AFF, dark: 0x3E88F7,
            lightMesh: [0xC6E2FF, 0xA3C9F9, 0xD8D2FF, 0x9DB8F0], darkMesh: [0x68AF9D, 0x8388CA, 0xA678BB, 0x6496C0],
            pattern: "travel"),
        .init(
            id: "teal", name: "Teal", light: 0x156370, dark: 0x88CFC2,
            lightMesh: [0xD4EDE5, 0xA8D0D5, 0xEDE6C9, 0xBEDDCB], darkMesh: [0x3A9CA8, 0x5988B0, 0x6DB5A6, 0x427A99],
            pattern: "ocean"),
        .init(
            id: "green", name: "Green", light: 0x3B6048, dark: 0x7FC08F,
            lightMesh: [0xD4E2B6, 0xB8CDC4, 0xF4E9C8, 0xCBDAB2], darkMesh: [0x78986A, 0x8AAB94, 0x919B60, 0x597F74],
            pattern: "botanical"),
        .init(
            id: "terracotta", name: "Terracotta", light: 0x914630, dark: 0xECB982,
            lightMesh: [0xF5D6BF, 0xE9BBB2, 0xF6E7CE, 0xE5C9A9], darkMesh: [0xCF895E, 0xB86564, 0xD6A271, 0x996C75],
            pattern: "food"),
        .init(
            id: "rose", name: "Rose", light: 0xC2456F, dark: 0xF08DB4,
            lightMesh: [0xF5E2D7, 0xE8C6CA, 0xF4DFDE, 0xD7C4D3], darkMesh: [0xA46880, 0xC28B93, 0xAB657C, 0x865677],
            pattern: "cats"),
        .init(
            id: "violet", name: "Violet", light: 0x694D87, dark: 0xB3B7FE,
            lightMesh: [0xE4D9F3, 0xCFCCEA, 0xF0DDD6, 0xD9CCE9], darkMesh: [0x8893EC, 0x866DA4, 0x5CA7BC, 0xA19BC6],
            pattern: "space"),
        .init(
            id: "graphite", name: "Graphite", light: 0x4E5966, dark: 0xD3D9E4,
            lightMesh: [0xE2EAF2, 0xBFD8E3, 0xEDE8DF, 0xCFDBEE], darkMesh: [0x8A9AAB, 0x849195, 0x9D9DAF, 0x718A98],
            pattern: "geometric"),
    ]
}

private extension Color {
    /// Same hue, with saturation mapped through `saturation` and a fixed brightness.
    func withHSB(saturation: (Double) -> Double, brightness: Double) -> Color {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        PlatformColor(self).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Color(hue: h, saturation: saturation(s), brightness: brightness)
    }
}

extension DiguesTheme {
    static func textColor(over colors: [Color]) -> Color {
        func linear(_ byte: UInt32) -> Double {
            let c = Double(byte & 0xFF) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let luminances = colors.map { color in
            let hex = color.rgbHex
            return 0.2126 * linear(hex >> 16) + 0.7152 * linear(hex >> 8) + 0.0722 * linear(hex)
        }
        let blackContrast = ((luminances.min() ?? 0) + 0.05) / 0.05
        let whiteContrast = 1.05 / ((luminances.max() ?? 1) + 0.05)
        return blackContrast > whiteContrast ? .black : .white
    }

    /// Custom bubble fills keep legible text and timestamps at either end of the colour picker.
    mutating func setMessageColors(_ colors: [Color]) {
        guard let color = colors.last else { return }
        let ink = Self.textColor(over: colors)
        bubbles.outgoingFillColors = colors
        bubbles.outgoingHighlightedFill = color.mix(with: ink, by: 0.15)
        bubbles.outgoingText = ink
        bubbles.outgoingSecondaryText = ink.opacity(0.75)
        bubbles.outgoingCheckmark = ink
        bubbles.outgoingAccentText = ink
        bubbles.outgoingAccentControl = ink
        bubbles.outgoingFileTitle = ink
        bubbles.outgoingFileDescription = ink.opacity(0.75)
        bubbles.outgoingReaction = .init(
            inactiveBackground: ink.opacity(0.12), inactiveForeground: ink,
            activeBackground: ink, activeForeground: color)
    }

    /// Swaps every token that used the theme's accent. Light themes also tint the outgoing bubble from it;
    /// dark themes keep their bubbles.
    mutating func applyAccent(_ new: Color) {
        let old = accent
        func swap(_ color: inout Color) { if color == old { color = new } }
        accent = new
        swap(&chrome.tabBarIconSelected)
        swap(&chrome.tabBarLabelSelected)
        swap(&list.switchOn)
        swap(&chatList.checkmark)
        swap(&chatList.verifiedSystemBlue)
        swap(&chatList.unreadBadgeActiveBackground)
        swap(&chatList.swipeUnread)
        swap(&bubbles.incomingAccentText)
        swap(&bubbles.incomingFileTitle)
        swap(&bubbles.incomingReaction.activeBackground)
        swap(&composer.sendButtonBackground)
        guard !isDark else {
            // Dark themes: a deep shade of the accent's hue under their white text.
            let bubble = new.withHSB(saturation: { min(max($0, 0.3), 0.6) }, brightness: 0.52)
            bubbles.outgoingFillColors = [bubble]
            bubbles.outgoingHighlightedFill = bubble.mix(with: .black, by: 0.25)
            return
        }

        chatList.selectedBackground = new.mix(with: .white, by: 0.9)
        bubbles.incomingHighlightedFill = new.mix(with: .white, by: 0.85)
        bubbles.incomingReaction = .init(
            inactiveBackground: bubbles.incomingAccentText.opacity(0.1),
            inactiveForeground: bubbles.incomingAccentText,
            activeBackground: bubbles.incomingAccentText, activeForeground: nil)
        if bubbles.outgoingText == Color(hex: 0xFFFFFF) {
            // Filled bubble with white text: the accent itself, lit from the top.
            bubbles.outgoingFillColors = [new.mix(with: .white, by: 0.12), new.mix(with: .black, by: 0.08)]
            bubbles.outgoingHighlightedFill = new.mix(with: .black, by: 0.25)
        } else {
            // Pale bubble with dark text: a light wash of the accent, details in a deeper shade.
            let deep = new.mix(with: .black, by: 0.15)
            // Hue-based, not a white mix: dark accents would otherwise wash out to grey.
            let pale = new.withHSB(saturation: { min(max($0 * 0.3, 0.12), 0.3) }, brightness: 0.96)
            bubbles.outgoingFillColors = [pale]
            bubbles.outgoingHighlightedFill = pale.mix(with: new, by: 0.2)
            bubbles.outgoingSecondaryText = deep.opacity(0.8)
            bubbles.outgoingAccentText = deep
            bubbles.outgoingCheckmark = new
            bubbles.outgoingAccentControl = new
            bubbles.outgoingFileTitle = deep
            bubbles.outgoingFileDescription = deep.opacity(0.7)
            bubbles.outgoingReaction = .init(
                inactiveBackground: new.opacity(0.12), inactiveForeground: new,
                activeBackground: new, activeForeground: nil)
        }
    }
}

/// Owns the persisted `AppearanceSettings` and the photos chat backgrounds use.
@MainActor @Observable
final class AppearanceStore {
    #if os(macOS)
        /// The iPhone app owns its instance in `DiguesApp`.
        static let shared = AppearanceStore()
    #endif
    static let defaultsKey = "appearance"
    static let photoDirectory = URL.applicationSupportDirectory.appending(path: "Wallpapers", directoryHint: .isDirectory)

    var settings: AppearanceSettings {
        didSet {
            guard settings != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(settings), forKey: Self.defaultsKey)
            if settings.backgrounds != oldValue.backgrounds || settings.chats != oldValue.chats
                || settings.wallpaperGallery != oldValue.wallpaperGallery
            {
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

    func theme(_ preset: DiguesThemePreset, chat: String? = nil) -> DiguesTheme {
        settings.theme(preset, chat: chat, photo: photo(named:))
    }

    /// The theme with `background` applied, without saving it: for previews of a background not picked yet.
    func previewTheme(_ preset: DiguesThemePreset, chat: String?, background: ChatBackground) -> DiguesTheme {
        var draft = settings
        draft.setBackground(background, preset, chat: chat)
        return draft.theme(preset, chat: chat, photo: photo(named:))
    }

    func theme(isDark: Bool, chat: String? = nil) -> DiguesTheme {
        if settings.resolvedHomeMode == .modern {
            let effective = settings.resolvedModern(forChat: chat)
            let effectiveIsDark = effective.resolvedFlavour(systemIsDark: isDark).isDark
            return settings.theme(effectiveIsDark ? .night : .day, chat: chat, photo: photo(named:))
        }
        return theme(settings.preset(isDark: isDark), chat: chat)
    }

    func setChatModernTheme(
        family: ModernThemeFamily?,
        accentIndex: Int?,
        customAccentHex: UInt32? = nil,
        chat: String
    ) {
        settings.setChatModernTheme(
            family: family,
            accentIndex: accentIndex,
            customAccentHex: customAccentHex,
            chat: chat
        )
    }

    func setModernWallpaperChoice(_ choice: ModernWallpaperChoice, chat: String?) {
        settings.setModernWallpaperChoice(choice, chat: chat)
    }

    func setModernWallpaper(_ id: String?, chat: String?) {
        settings.setModernWallpaper(id, chat: chat)
    }

    func updateModern(_ change: (inout ModernAppearance) -> Void) {
        var next = settings.resolvedModern
        change(&next)
        settings.modern = next
    }

    func updateLayout(_ change: (inout ModernLayout) -> Void) {
        var next = settings.resolvedLayout
        change(&next)
        settings.layout = next.normalized()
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
    func persistPhoto(in background: ChatBackground) async throws {
        guard case .photo(let name, _, _) = background, let data = draftPhotos[name] else { return }
        try await Self.writePhoto(data, file: name, directory: photoDirectory)
        draftPhotos[name] = nil
        guard !Task.isCancelled else {
            discardPhotos([name])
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

private extension AppearanceSettings {
    func resolvedModernWallpaper(
        style: ChatStyle?,
        flavour: ModernThemeFlavour,
        accentRGB: UInt32?,
        grainScale: Double,
        over base: DiguesTheme.WallpaperPalette,
        photo: (String) -> WallpaperImage?
    ) -> DiguesTheme.WallpaperPalette {
        if let bg = style?.background, let palette = bg.palette(over: base, photo: photo) {
            return palette
        }
        if let wallpaperId = style?.modernWallpaperId {
            return ModernWallpaperCatalog.palette(
                forId: wallpaperId, flavour: flavour, accentRGB: accentRGB, grainScale: grainScale)
        }
        if let chatFamily = style?.modernFamily, chatFamily != resolvedModern.family {
            return ModernWallpaperCatalog.palette(
                forId: flavour.family.defaultWallpaperId, flavour: flavour, accentRGB: accentRGB, grainScale: grainScale)
        }
        return ModernWallpaperCatalog.palette(
            forId: modernWallpaperId ?? flavour.family.defaultWallpaperId,
            flavour: flavour,
            accentRGB: accentRGB,
            grainScale: grainScale)
    }

    var wallpaperFiles: Set<String> {
        let used = Array(backgrounds.values) + chats.values.compactMap(\.background)
        let saved = (wallpaperGallery ?? [:]).values.joined()
        return Set(
            (used + saved).compactMap { background in
                if case .photo(let file, _, _) = background { return file }
                return nil
            })
    }
}
