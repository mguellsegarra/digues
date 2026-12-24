import SwiftUI

// MARK: - Theme Presets

public enum DiguesThemePreset: String, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case classic
    case day
    case night
    case nightBlue

    public var id: String { rawValue }

    public var isDark: Bool {
        switch self {
        case .classic, .day:
            false
        case .night, .nightBlue:
            true
        }
    }

    public var displayName: String {
        switch self {
        case .classic:
            String(localized: "Classic", comment: "Theme name")
        case .day:
            String(localized: "Day", comment: "Theme name")
        case .night:
            String(localized: "Night", comment: "Theme name")
        case .nightBlue:
            String(localized: "Night Blue", comment: "Theme name")
        }
    }

    public var theme: DiguesTheme {
        switch self {
        case .classic:
            .classic
        case .day:
            .day
        case .night:
            .night
        case .nightBlue:
            .nightBlue
        }
    }
}

// MARK: - DiguesTheme

public struct DiguesTheme: Sendable, Hashable {
    public var preset: DiguesThemePreset
    public var isDark: Bool
    public var accent: Color
    /// Deep fill variant of `accent` with high contrast under white text and icons.
    public var accentFill: Color
    public var chrome: Chrome
    public var list: ListColors
    public var chatList: ChatListColors
    public var bubbles: BubbleColors
    public var composer: ComposerColors
    public var contextMenu: ContextMenuColors
    public var wallpaper: WallpaperPalette

    public init(
        preset: DiguesThemePreset,
        isDark: Bool,
        accent: Color,
        accentFill: Color? = nil,
        chrome: Chrome,
        list: ListColors,
        chatList: ChatListColors,
        bubbles: BubbleColors,
        composer: ComposerColors,
        contextMenu: ContextMenuColors,
        wallpaper: WallpaperPalette
    ) {
        self.preset = preset
        self.isDark = isDark
        self.accent = accent
        self.accentFill = accentFill ?? accent
        self.chrome = chrome
        self.list = list
        self.chatList = chatList
        self.bubbles = bubbles
        self.composer = composer
        self.contextMenu = contextMenu
        self.wallpaper = wallpaper
    }
}

// MARK: - Token Groups

public extension DiguesTheme {
    struct Chrome: Sendable, Hashable {
        public var navBarBackground: Color
        public var navBarPrimaryText: Color
        public var navBarSecondaryText: Color
        public var navBarDisabledText: Color
        public var navBarSeparator: Color
        public var tabBarBackground: Color
        public var tabBarSeparator: Color
        public var tabBarIconUnselected: Color
        public var tabBarIconSelected: Color
        public var tabBarLabelUnselected: Color
        public var tabBarLabelSelected: Color
        public var tabBadgeBackground: Color
        public var tabBadgeText: Color
        public var searchInputFill: Color
        public var searchPlaceholder: Color
        public var glassPanelTint: Color?
        public var glassClearTint: Color?

        public init(
            navBarBackground: Color,
            navBarPrimaryText: Color,
            navBarSecondaryText: Color,
            navBarDisabledText: Color,
            navBarSeparator: Color,
            tabBarBackground: Color,
            tabBarSeparator: Color,
            tabBarIconUnselected: Color,
            tabBarIconSelected: Color,
            tabBarLabelUnselected: Color,
            tabBarLabelSelected: Color,
            tabBadgeBackground: Color,
            tabBadgeText: Color,
            searchInputFill: Color,
            searchPlaceholder: Color,
            glassPanelTint: Color?,
            glassClearTint: Color?
        ) {
            self.navBarBackground = navBarBackground
            self.navBarPrimaryText = navBarPrimaryText
            self.navBarSecondaryText = navBarSecondaryText
            self.navBarDisabledText = navBarDisabledText
            self.navBarSeparator = navBarSeparator
            self.tabBarBackground = tabBarBackground
            self.tabBarSeparator = tabBarSeparator
            self.tabBarIconUnselected = tabBarIconUnselected
            self.tabBarIconSelected = tabBarIconSelected
            self.tabBarLabelUnselected = tabBarLabelUnselected
            self.tabBarLabelSelected = tabBarLabelSelected
            self.tabBadgeBackground = tabBadgeBackground
            self.tabBadgeText = tabBadgeText
            self.searchInputFill = searchInputFill
            self.searchPlaceholder = searchPlaceholder
            self.glassPanelTint = glassPanelTint
            self.glassClearTint = glassClearTint
        }
    }

    struct ListColors: Sendable, Hashable {
        public var plainBackground: Color
        public var blocksBackground: Color
        public var blockCardBackground: Color
        public var modalCardBackground: Color
        public var highlightedBackground: Color
        public var separator: Color
        public var primaryText: Color
        public var secondaryText: Color
        public var sectionHeaderText: Color
        public var disclosureChevron: Color
        public var destructive: Color
        public var switchOn: Color
        public var switchOff: Color

        public init(
            plainBackground: Color,
            blocksBackground: Color,
            blockCardBackground: Color,
            modalCardBackground: Color,
            highlightedBackground: Color,
            separator: Color,
            primaryText: Color,
            secondaryText: Color,
            sectionHeaderText: Color,
            disclosureChevron: Color,
            destructive: Color,
            switchOn: Color,
            switchOff: Color
        ) {
            self.plainBackground = plainBackground
            self.blocksBackground = blocksBackground
            self.blockCardBackground = blockCardBackground
            self.modalCardBackground = modalCardBackground
            self.highlightedBackground = highlightedBackground
            self.separator = separator
            self.primaryText = primaryText
            self.secondaryText = secondaryText
            self.sectionHeaderText = sectionHeaderText
            self.disclosureChevron = disclosureChevron
            self.destructive = destructive
            self.switchOn = switchOn
            self.switchOff = switchOff
        }
    }

    struct ChatListColors: Sendable, Hashable {
        public var background: Color
        public var pinnedBackground: Color
        public var selectedBackground: Color
        /// A row while it is pressed or swiped open, plain and pinned.
        public var highlightedBackground: Color
        public var pinnedHighlightedBackground: Color
        public var titleText: Color
        public var authorPrefixText: Color
        public var previewText: Color
        public var timestampText: Color
        public var checkmark: Color
        public var secretGreen: Color
        public var verifiedSystemBlue: Color
        public var mutedIcon: Color
        public var pinnedIcon: Color
        public var draftText: Color
        public var reactionHeart: Color
        public var onlineDot: Color
        public var unreadBadgeActiveBackground: Color
        public var unreadBadgeMutedBackground: Color
        public var unreadBadgeText: Color
        public var swipeUnread: Color
        public var swipePin: Color
        public var swipeMute: Color
        public var swipeDelete: Color
        public var swipeArchive: Color

        public init(
            background: Color,
            pinnedBackground: Color,
            selectedBackground: Color,
            highlightedBackground: Color,
            pinnedHighlightedBackground: Color,
            titleText: Color,
            authorPrefixText: Color,
            previewText: Color,
            timestampText: Color,
            checkmark: Color,
            secretGreen: Color,
            verifiedSystemBlue: Color,
            mutedIcon: Color,
            pinnedIcon: Color,
            draftText: Color,
            reactionHeart: Color,
            onlineDot: Color,
            unreadBadgeActiveBackground: Color,
            unreadBadgeMutedBackground: Color,
            unreadBadgeText: Color,
            swipeUnread: Color,
            swipePin: Color,
            swipeMute: Color,
            swipeDelete: Color,
            swipeArchive: Color
        ) {
            self.background = background
            self.pinnedBackground = pinnedBackground
            self.selectedBackground = selectedBackground
            self.highlightedBackground = highlightedBackground
            self.pinnedHighlightedBackground = pinnedHighlightedBackground
            self.titleText = titleText
            self.authorPrefixText = authorPrefixText
            self.previewText = previewText
            self.timestampText = timestampText
            self.checkmark = checkmark
            self.secretGreen = secretGreen
            self.verifiedSystemBlue = verifiedSystemBlue
            self.mutedIcon = mutedIcon
            self.pinnedIcon = pinnedIcon
            self.draftText = draftText
            self.reactionHeart = reactionHeart
            self.onlineDot = onlineDot
            self.unreadBadgeActiveBackground = unreadBadgeActiveBackground
            self.unreadBadgeMutedBackground = unreadBadgeMutedBackground
            self.unreadBadgeText = unreadBadgeText
            self.swipeUnread = swipeUnread
            self.swipePin = swipePin
            self.swipeMute = swipeMute
            self.swipeDelete = swipeDelete
            self.swipeArchive = swipeArchive
        }
    }

    struct BubbleColors: Sendable, Hashable {
        public var incomingFill: Color
        public var incomingStroke: Color?
        public var incomingHighlightedFill: Color
        public var incomingText: Color
        public var incomingSecondaryText: Color
        public var incomingAccentText: Color

        /// Top-to-bottom fill colors for outgoing bubbles (1 color for solid, 2+ for gradient).
        public var outgoingFillColors: [Color]
        /// Gradient direction in degrees (`180` = top to bottom, `168`/`192` = subtle diagonal).
        public var outgoingGradientAngleDegrees: Double
        public var outgoingStroke: Color?
        public var outgoingHighlightedFill: Color
        public var outgoingText: Color
        public var outgoingSecondaryText: Color
        public var outgoingAccentText: Color
        public var outgoingCheckmark: Color
        public var outgoingAccentControl: Color

        public var failedIndicator: Color
        public var unencryptedWarning: Color
        public var mediaOverlayPillBackground: Color
        public var mediaOverlayPillText: Color
        public var datePillBackground: Color
        public var servicePillBackground: Color
        public var pillText: Color
        public var unreadBannerBackground: Color
        public var unreadBannerStroke: Color?
        public var unreadBannerText: Color
        public var groupAuthorPalette: [Color]
        public var incomingReaction: ReactionColors
        public var outgoingReaction: ReactionColors
        /// Document name and size line colours.
        public var incomingFileTitle: Color
        public var incomingFileDescription: Color
        public var outgoingFileTitle: Color
        public var outgoingFileDescription: Color

        /// Reaction button colours (inactive/active background and foreground).
        public struct ReactionColors: Sendable, Hashable {
            public var inactiveBackground: Color
            public var inactiveForeground: Color
            public var activeBackground: Color
            /// nil means clear: the count is cut out of the pill and shows the bubble.
            public var activeForeground: Color?
        }

        public var outgoingFill: Color {
            outgoingFillColors.last ?? Color(hex: 0xA9309A)
        }

        /// Unit-square start/end points for a linear gradient at `angleDegrees` (`180` = top→bottom, `168`/`192` = diagonal).
        public nonisolated static func gradientUnitPoints(angleDegrees: Double) -> (start: CGPoint, end: CGPoint) {
            let radians = ((angleDegrees - 180.0) / 180.0) * Double.pi
            let vx = sin(radians)
            let vy = -cos(radians)
            let axisMax = max(abs(vx), abs(vy))
            let scale = axisMax > 0 ? 0.5 / axisMax : 0.5
            return (
                CGPoint(x: 0.5 + vx * scale, y: 0.5 + vy * scale),
                CGPoint(x: 0.5 - vx * scale, y: 0.5 - vy * scale)
            )
        }

        /// Deterministic 7-color group sender name color for any peer identifier.
        public func groupAuthorColor(for id: Int) -> Color {
            guard !groupAuthorPalette.isEmpty else { return incomingAccentText }
            let index = Int(id.magnitude % UInt(groupAuthorPalette.count))
            return groupAuthorPalette[index]
        }

        public init(
            incomingFill: Color,
            incomingStroke: Color?,
            incomingHighlightedFill: Color,
            incomingText: Color,
            incomingSecondaryText: Color,
            incomingAccentText: Color,
            outgoingFillColors: [Color],
            outgoingGradientAngleDegrees: Double = 180,
            outgoingStroke: Color?,
            outgoingHighlightedFill: Color,
            outgoingText: Color,
            outgoingSecondaryText: Color,
            outgoingAccentText: Color,
            outgoingCheckmark: Color,
            outgoingAccentControl: Color,
            failedIndicator: Color,
            unencryptedWarning: Color,
            mediaOverlayPillBackground: Color,
            mediaOverlayPillText: Color,
            datePillBackground: Color,
            servicePillBackground: Color,
            pillText: Color,
            unreadBannerBackground: Color,
            unreadBannerStroke: Color?,
            unreadBannerText: Color,
            groupAuthorPalette: [Color] = BubbleColors.defaultGroupAuthorPalette,
            incomingReaction: ReactionColors? = nil,
            outgoingReaction: ReactionColors? = nil,
            incomingFileTitle: Color? = nil,
            incomingFileDescription: Color? = nil,
            outgoingFileTitle: Color? = nil,
            outgoingFileDescription: Color? = nil
        ) {
            self.incomingFill = incomingFill
            self.incomingStroke = incomingStroke
            self.incomingHighlightedFill = incomingHighlightedFill
            self.incomingText = incomingText
            self.incomingSecondaryText = incomingSecondaryText
            self.incomingAccentText = incomingAccentText
            self.outgoingFillColors = outgoingFillColors
            self.outgoingGradientAngleDegrees = outgoingGradientAngleDegrees
            self.outgoingStroke = outgoingStroke
            self.outgoingHighlightedFill = outgoingHighlightedFill
            self.outgoingText = outgoingText
            self.outgoingSecondaryText = outgoingSecondaryText
            self.outgoingAccentText = outgoingAccentText
            self.outgoingCheckmark = outgoingCheckmark
            self.outgoingAccentControl = outgoingAccentControl
            self.failedIndicator = failedIndicator
            self.unencryptedWarning = unencryptedWarning
            self.mediaOverlayPillBackground = mediaOverlayPillBackground
            self.mediaOverlayPillText = mediaOverlayPillText
            self.datePillBackground = datePillBackground
            self.servicePillBackground = servicePillBackground
            self.pillText = pillText
            self.unreadBannerBackground = unreadBannerBackground
            self.unreadBannerStroke = unreadBannerStroke
            self.unreadBannerText = unreadBannerText
            self.groupAuthorPalette = groupAuthorPalette
            // Day themes derive reactions from the side's control colour (10% / 12% inactive tint).
            self.incomingReaction =
                incomingReaction
                ?? ReactionColors(
                    inactiveBackground: incomingAccentText.opacity(0.1), inactiveForeground: incomingAccentText,
                    activeBackground: incomingAccentText, activeForeground: nil)
            self.outgoingReaction =
                outgoingReaction
                ?? ReactionColors(
                    inactiveBackground: outgoingAccentControl.opacity(0.12), inactiveForeground: outgoingAccentControl,
                    activeBackground: outgoingAccentControl, activeForeground: nil)
            self.incomingFileTitle = incomingFileTitle ?? incomingAccentText
            self.incomingFileDescription = incomingFileDescription ?? incomingSecondaryText
            self.outgoingFileTitle = outgoingFileTitle ?? outgoingText
            self.outgoingFileDescription = outgoingFileDescription ?? outgoingSecondaryText
        }

        public static let defaultGroupAuthorPalette: [Color] = [
            Color(hex: 0xFC5C51),
            Color(hex: 0xFA790F),
            Color(hex: 0x895DD5),
            Color(hex: 0x0FB297),
            Color(hex: 0x00C0C2),
            Color(hex: 0x3CA5EC),
            Color(hex: 0x3D72ED),
        ]
    }

    struct ComposerColors: Sendable, Hashable {
        public var inputFill: Color
        public var inputStroke: Color
        public var placeholderText: Color
        public var inputText: Color
        public var buttonTint: Color
        public var sendButtonBackground: Color
        public var sendButtonIcon: Color
        public var recordingDot: Color

        public init(
            inputFill: Color,
            inputStroke: Color,
            placeholderText: Color,
            inputText: Color,
            buttonTint: Color,
            sendButtonBackground: Color,
            sendButtonIcon: Color,
            recordingDot: Color
        ) {
            self.inputFill = inputFill
            self.inputStroke = inputStroke
            self.placeholderText = placeholderText
            self.inputText = inputText
            self.buttonTint = buttonTint
            self.sendButtonBackground = sendButtonBackground
            self.sendButtonIcon = sendButtonIcon
            self.recordingDot = recordingDot
        }
    }

    struct ContextMenuColors: Sendable, Hashable {
        public var dimBackdrop: Color
        public var cardBackground: Color
        public var separator: Color
        public var groupDivider: Color
        public var itemText: Color
        public var destructiveText: Color

        public init(
            dimBackdrop: Color,
            cardBackground: Color,
            separator: Color,
            groupDivider: Color,
            itemText: Color,
            destructiveText: Color
        ) {
            self.dimBackdrop = dimBackdrop
            self.cardBackground = cardBackground
            self.separator = separator
            self.groupDivider = groupDivider
            self.itemText = itemText
            self.destructiveText = destructiveText
        }
    }

    struct WallpaperPalette: Sendable, Hashable {
        public enum Kind: Sendable, Hashable {
            case meshWithPattern
            case solid
            /// The mesh alone, no pattern.
            case gradient
            /// A photo from the library filling the chat.
            case photo(WallpaperImage, blurred: Bool, dimmed: Bool)
        }

        public var kind: Kind
        public var baseBackground: Color
        /// One to four colours for the chat wallpaper `MeshGradient`.
        public var meshColors: [Color]
        /// Positive values draw translucent dark line-art over the mesh (Classic: `0.50`);
        /// negative values shine the mesh through line-art over `baseBackground` (Night: `-0.34`, Night Blue: `-0.40`).
        public var patternIntensity: Double
        /// `WallpaperPattern` id drawn by `.meshWithPattern`.
        public var patternId: String

        public var hasWallpaper: Bool {
            kind != .solid
        }

        public init(
            kind: Kind,
            baseBackground: Color,
            meshColors: [Color],
            patternIntensity: Double,
            patternId: String = WallpaperPattern.defaultId
        ) {
            self.kind = kind
            self.baseBackground = baseBackground
            self.meshColors = meshColors
            self.patternIntensity = patternIntensity
            self.patternId = patternId
        }
    }
}

// MARK: - Built-in Theme Definitions

public extension DiguesTheme {
    /// Default light theme: green `#E1FFC7` outgoing bubbles, crisp white incoming bubbles,
    /// and a 4-color sage/cream mesh wallpaper with positive line-art pattern.
    static let classic = DiguesTheme(
        preset: .classic,
        isDark: false,
        accent: Color(hex: 0xA9309A),
        chrome: Chrome(
            navBarBackground: Color(hex: 0xF2F2F2, alpha: 0.90),
            navBarPrimaryText: Color(hex: 0x000000),
            navBarSecondaryText: Color(hex: 0x787878),
            navBarDisabledText: Color(hex: 0xD0D0D0),
            navBarSeparator: Color(hex: 0xC8C7CC),
            tabBarBackground: Color(hex: 0xF2F2F2, alpha: 0.90),
            tabBarSeparator: Color(hex: 0xB2B2B2),
            tabBarIconUnselected: Color(hex: 0x959595),
            tabBarIconSelected: Color(hex: 0xA9309A),
            tabBarLabelUnselected: Color(hex: 0x000000, alpha: 0.80),
            tabBarLabelSelected: Color(hex: 0xA9309A),
            tabBadgeBackground: Color(hex: 0xFF383C),
            tabBadgeText: Color(hex: 0xFFFFFF),
            searchInputFill: Color(hex: 0x000000, alpha: 0.06),
            searchPlaceholder: Color(hex: 0x8E8E93),
            glassPanelTint: Color(hex: 0xFFFFFF, alpha: 0.10),
            glassClearTint: nil
        ),
        list: ListColors(
            plainBackground: Color(hex: 0xFFFFFF),
            blocksBackground: Color(hex: 0xEFEFF4),
            blockCardBackground: Color(hex: 0xFFFFFF),
            modalCardBackground: Color(hex: 0xFFFFFF),
            highlightedBackground: Color(hex: 0xE5E5EA),
            separator: Color(hex: 0xC8C7CC),
            primaryText: Color(hex: 0x000000),
            secondaryText: Color(hex: 0x8E8E93),
            sectionHeaderText: Color(hex: 0x6D6D72),
            disclosureChevron: Color(hex: 0xBAB9BE),
            destructive: Color(hex: 0xFF3B30),
            switchOn: Color(hex: 0x35C759),
            switchOff: Color(hex: 0xE9E9EA)
        ),
        chatList: ChatListColors(
            background: Color(hex: 0xFFFFFF),
            pinnedBackground: Color(hex: 0xF7F7F7),
            selectedBackground: Color(hex: 0xF6ECF4),
            highlightedBackground: Color(hex: 0xE5E5EA),
            pinnedHighlightedBackground: Color(hex: 0xE5E5EA),
            titleText: Color(hex: 0x000000),
            authorPrefixText: Color(hex: 0x000000),
            previewText: Color(hex: 0x8E8E93),
            timestampText: Color(hex: 0x8E8E93),
            checkmark: Color(hex: 0x21C004),
            secretGreen: Color(hex: 0x00B12C),
            verifiedSystemBlue: Color(hex: 0xA9309A),
            mutedIcon: Color(hex: 0xA7A7AD),
            pinnedIcon: Color(hex: 0xB6B6BB),
            draftText: Color(hex: 0xDD4B39),
            reactionHeart: Color(hex: 0xFF2D55),
            onlineDot: Color(hex: 0x4CC91F),
            unreadBadgeActiveBackground: Color(hex: 0xA9309A),
            unreadBadgeMutedBackground: Color(hex: 0xB6B6BB),
            unreadBadgeText: Color(hex: 0xFFFFFF),
            swipeUnread: Color(hex: 0xA9309A),
            swipePin: Color(hex: 0x00C900),
            swipeMute: Color(hex: 0xF09A37),
            swipeDelete: Color(hex: 0xFF3824),
            swipeArchive: Color(hex: 0xBCBCC3)
        ),
        bubbles: BubbleColors(
            incomingFill: Color(hex: 0xFFFFFF),
            incomingStroke: Color(hex: 0x000000, alpha: 0.20),
            incomingHighlightedFill: Color(hex: 0xF5E3F2),
            incomingText: Color(hex: 0x000000),
            incomingSecondaryText: Color(hex: 0x77828C),
            incomingAccentText: Color(hex: 0xA9309A),
            outgoingFillColors: [Color(hex: 0xE1FFC7)],
            outgoingStroke: Color(hex: 0x000000, alpha: 0.20),
            outgoingHighlightedFill: Color(hex: 0xBAFF93),
            outgoingText: Color(hex: 0x000000),
            outgoingSecondaryText: Color(hex: 0x008C09, alpha: 0.80),
            outgoingAccentText: Color(hex: 0x00A700),
            outgoingCheckmark: Color(hex: 0x19C700),
            outgoingAccentControl: Color(hex: 0x3FC33B),
            failedIndicator: Color(hex: 0xFF3B30),
            unencryptedWarning: Color(hex: 0xF09A37),
            mediaOverlayPillBackground: Color(hex: 0x000000, alpha: 0.30),
            mediaOverlayPillText: Color(hex: 0xFFFFFF),
            datePillBackground: Color(hex: 0x000000, alpha: 0.20),
            servicePillBackground: Color(hex: 0x000000, alpha: 0.20),
            pillText: Color(hex: 0xFFFFFF),
            unreadBannerBackground: Color(hex: 0xFFFFFF, alpha: 0.90),
            unreadBannerStroke: Color(hex: 0x000000, alpha: 0.20),
            unreadBannerText: Color(hex: 0x86868D),
            incomingFileTitle: Color(hex: 0xA9309A),
            incomingFileDescription: Color(hex: 0x999999),
            outgoingFileTitle: Color(hex: 0x3FAA3C),
            outgoingFileDescription: Color(hex: 0x6FB26A)
        ),
        composer: ComposerColors(
            inputFill: Color(hex: 0xFFFFFF, alpha: 0.80),
            inputStroke: Color(hex: 0x000000, alpha: 0.10),
            placeholderText: Color(hex: 0x000000, alpha: 0.40),
            inputText: Color(hex: 0x000000),
            buttonTint: Color(hex: 0x787878),
            sendButtonBackground: Color(hex: 0xA9309A),
            sendButtonIcon: Color(hex: 0xFFFFFF),
            recordingDot: Color(hex: 0xED2521)
        ),
        contextMenu: ContextMenuColors(
            dimBackdrop: Color(hex: 0x000A26, alpha: 0.20),
            cardBackground: Color(hex: 0xF9F9F9, alpha: 0.78),
            separator: Color(hex: 0x3C3C43, alpha: 0.20),
            groupDivider: Color(hex: 0x8A8A8A, alpha: 0.20),
            itemText: Color(hex: 0x000000),
            destructiveText: Color(hex: 0xFF3B30)
        ),
        wallpaper: WallpaperPalette(
            kind: .meshWithPattern,
            baseBackground: Color(hex: 0x88B884),
            meshColors: [
                Color(hex: 0xDBDDBB),
                Color(hex: 0x6BA587),
                Color(hex: 0xD5D88D),
                Color(hex: 0x88B884),
            ],
            patternIntensity: 0.50
        )
    )

    /// Modern light preset: solid white canvas, soft gray incoming bubbles, plum gradient outgoing bubbles.
    static let day = DiguesTheme(
        preset: .day,
        isDark: false,
        accent: Color(hex: 0xA9309A),
        chrome: classic.chrome,
        list: classic.list,
        chatList: ChatListColors(
            background: Color(hex: 0xFFFFFF),
            pinnedBackground: Color(hex: 0xF7F7F7),
            selectedBackground: Color(hex: 0xF6ECF4),
            highlightedBackground: Color(hex: 0xE5E5EA),
            pinnedHighlightedBackground: Color(hex: 0xE5E5EA),
            titleText: Color(hex: 0x000000),
            authorPrefixText: Color(hex: 0x000000),
            previewText: Color(hex: 0x8E8E93),
            timestampText: Color(hex: 0x8E8E93),
            checkmark: Color(hex: 0xA9309A),
            secretGreen: Color(hex: 0x00B12C),
            verifiedSystemBlue: Color(hex: 0xA9309A),
            mutedIcon: Color(hex: 0xA7A7AD),
            pinnedIcon: Color(hex: 0xB6B6BB),
            draftText: Color(hex: 0xDD4B39),
            reactionHeart: Color(hex: 0xFF2D55),
            onlineDot: Color(hex: 0x4CC91F),
            unreadBadgeActiveBackground: Color(hex: 0xA9309A),
            unreadBadgeMutedBackground: Color(hex: 0xB6B6BB),
            unreadBadgeText: Color(hex: 0xFFFFFF),
            swipeUnread: Color(hex: 0xA9309A),
            swipePin: Color(hex: 0x00C900),
            swipeMute: Color(hex: 0xF09A37),
            swipeDelete: Color(hex: 0xFF3824),
            swipeArchive: Color(hex: 0xBCBCC3)
        ),
        bubbles: BubbleColors(
            incomingFill: Color(hex: 0xF1F1F4),
            incomingStroke: nil,
            incomingHighlightedFill: Color(hex: 0xDADADE),
            incomingText: Color(hex: 0x000000),
            incomingSecondaryText: Color(hex: 0x525252, alpha: 0.60),
            incomingAccentText: Color(hex: 0xA9309A),
            outgoingFillColors: [Color(hex: 0x9A4AD6), Color(hex: 0xB5309A)],
            outgoingStroke: nil,
            outgoingHighlightedFill: Color(hex: 0x8A2577),
            outgoingText: Color(hex: 0xFFFFFF),
            outgoingSecondaryText: Color(hex: 0xFFFFFF, alpha: 0.65),
            outgoingAccentText: Color(hex: 0xFFFFFF),
            outgoingCheckmark: Color(hex: 0xFFFFFF),
            outgoingAccentControl: Color(hex: 0xFFFFFF),
            failedIndicator: Color(hex: 0xFF3B30),
            unencryptedWarning: Color(hex: 0xF09A37),
            mediaOverlayPillBackground: Color(hex: 0x000000, alpha: 0.30),
            mediaOverlayPillText: Color(hex: 0xFFFFFF),
            datePillBackground: Color(hex: 0x939FAB, alpha: 0.50),
            servicePillBackground: Color(hex: 0x939FAB, alpha: 0.50),
            pillText: Color(hex: 0xFFFFFF),
            unreadBannerBackground: Color(hex: 0xFFFFFF),
            unreadBannerStroke: nil,
            unreadBannerText: Color(hex: 0x8D8E93),
            incomingFileDescription: Color(hex: 0x999999)
        ),
        composer: classic.composer,
        contextMenu: classic.contextMenu,
        wallpaper: WallpaperPalette(
            kind: .solid,
            baseBackground: Color(hex: 0xFFFFFF),
            meshColors: [
                Color(hex: 0xFFFFFF),
                Color(hex: 0xFFFFFF),
                Color(hex: 0xFFFFFF),
                Color(hex: 0xFFFFFF),
            ],
            patternIntensity: 0.0
        )
    )

    /// Default dark theme: true black canvas with negative luminous 4-color line-art pattern.
    static let night = DiguesTheme(
        preset: .night,
        isDark: true,
        accent: Color(hex: 0xD860C4),
        chrome: Chrome(
            navBarBackground: Color(hex: 0x1D1D1D, alpha: 0.90),
            navBarPrimaryText: Color(hex: 0xFFFFFF),
            navBarSecondaryText: Color(hex: 0xFFFFFF, alpha: 0.50),
            navBarDisabledText: Color(hex: 0x525252),
            navBarSeparator: Color(hex: 0x545458, alpha: 0.55),
            tabBarBackground: Color(hex: 0x1D1D1D, alpha: 0.90),
            tabBarSeparator: Color(hex: 0x545458, alpha: 0.55),
            tabBarIconUnselected: Color(hex: 0x828282),
            tabBarIconSelected: Color(hex: 0xD860C4),
            tabBarLabelUnselected: Color(hex: 0xFFFFFF, alpha: 0.80),
            tabBarLabelSelected: Color(hex: 0xFFFFFF),
            tabBadgeBackground: Color(hex: 0xFF4245),
            tabBadgeText: Color(hex: 0xFFFFFF),
            searchInputFill: Color(hex: 0xFFFFFF, alpha: 0.12),
            searchPlaceholder: Color(hex: 0x8E8E93),
            glassPanelTint: Color(hex: 0xFFFFFF, alpha: 0.025),
            glassClearTint: Color(hex: 0x000000, alpha: 0.28)
        ),
        list: ListColors(
            plainBackground: Color(hex: 0x000000),
            blocksBackground: Color(hex: 0x000000),
            blockCardBackground: Color(hex: 0x1C1C1D),
            modalCardBackground: Color(hex: 0x2C2C2E),
            highlightedBackground: Color(hex: 0x313135),
            separator: Color(hex: 0x545458, alpha: 0.55),
            primaryText: Color(hex: 0xFFFFFF),
            secondaryText: Color(hex: 0x98989E),
            sectionHeaderText: Color(hex: 0x8D8E93),
            disclosureChevron: Color(hex: 0x5A5A5E),
            destructive: Color(hex: 0xEB5545),
            switchOn: Color(hex: 0x67CE67),
            switchOff: Color(hex: 0x39393D)
        ),
        chatList: ChatListColors(
            background: Color(hex: 0x000000),
            pinnedBackground: Color(hex: 0x1C1C1D),
            selectedBackground: Color(hex: 0x1C1C1D),
            highlightedBackground: Color(hex: 0x121212),
            pinnedHighlightedBackground: Color(hex: 0x2B2B2C),
            titleText: Color(hex: 0xFFFFFF),
            authorPrefixText: Color(hex: 0xFFFFFF),
            previewText: Color(hex: 0x8D8E93),
            timestampText: Color(hex: 0x8D8E93),
            checkmark: Color(hex: 0xD860C4),
            secretGreen: Color(hex: 0x00B12C),
            verifiedSystemBlue: Color(hex: 0xD860C4),
            mutedIcon: Color(hex: 0x8D8E93),
            pinnedIcon: Color(hex: 0x767677),
            draftText: Color(hex: 0xDD4B39),
            reactionHeart: Color(hex: 0xFF2D55),
            onlineDot: Color(hex: 0x4CC91F),
            unreadBadgeActiveBackground: Color(hex: 0xD860C4),
            unreadBadgeMutedBackground: Color(hex: 0x666666),
            unreadBadgeText: Color(hex: 0xFFFFFF),
            swipeUnread: Color(hex: 0xD860C4),
            swipePin: Color(hex: 0x08A723),
            swipeMute: Color(hex: 0xCD7800),
            swipeDelete: Color(hex: 0xC70C0C),
            swipeArchive: Color(hex: 0x666666)
        ),
        bubbles: BubbleColors(
            incomingFill: Color(hex: 0x1D1D1D, alpha: 0.90),
            incomingStroke: nil,
            incomingHighlightedFill: Color(hex: 0xFFFFFF, alpha: 0.35),
            incomingText: Color(hex: 0xFFFFFF),
            incomingSecondaryText: Color(hex: 0xFFFFFF, alpha: 0.50),
            incomingAccentText: Color(hex: 0xD860C4),
            outgoingFillColors: [Color(hex: 0x8F45D0), Color(hex: 0xA02C8A)],
            outgoingStroke: nil,
            outgoingHighlightedFill: Color(hex: 0xB05BD8),
            outgoingText: Color(hex: 0xFFFFFF),
            outgoingSecondaryText: Color(hex: 0xFFFFFF, alpha: 0.50),
            outgoingAccentText: Color(hex: 0xFFFFFF),
            outgoingCheckmark: Color(hex: 0xFFFFFF),
            outgoingAccentControl: Color(hex: 0xFFFFFF),
            failedIndicator: Color(hex: 0xEB5545),
            unencryptedWarning: Color(hex: 0xF09A37),
            mediaOverlayPillBackground: Color(hex: 0x000000, alpha: 0.30),
            mediaOverlayPillText: Color(hex: 0xFFFFFF),
            datePillBackground: Color(hex: 0x000000, alpha: 0.20),
            servicePillBackground: Color(hex: 0x1F1F1F),
            pillText: Color(hex: 0xFFFFFF),
            unreadBannerBackground: Color(hex: 0x1B1B1B),
            unreadBannerStroke: nil,
            unreadBannerText: Color(hex: 0xFFFFFF),
            incomingReaction: .init(
                inactiveBackground: Color(hex: 0xFFFFFF, alpha: 0.07), inactiveForeground: Color(hex: 0xFFFFFF),
                activeBackground: Color(hex: 0xD860C4), activeForeground: Color(hex: 0xFFFFFF)),
            outgoingReaction: .init(
                inactiveBackground: Color(hex: 0xFFFFFF, alpha: 0.10), inactiveForeground: Color(hex: 0xFFFFFF),
                activeBackground: Color(hex: 0xFFFFFF), activeForeground: nil),
            incomingFileTitle: Color(hex: 0xFFFFFF)
        ),
        composer: ComposerColors(
            inputFill: Color(hex: 0xFFFFFF, alpha: 0.14),
            inputStroke: Color(hex: 0xFFFFFF, alpha: 0.10),
            placeholderText: Color(hex: 0xFFFFFF, alpha: 0.48),
            inputText: Color(hex: 0xFFFFFF),
            buttonTint: Color(hex: 0xFFFFFF, alpha: 0.75),
            sendButtonBackground: Color(hex: 0xD860C4),
            sendButtonIcon: Color(hex: 0xFFFFFF),
            recordingDot: Color(hex: 0xEB5545)
        ),
        contextMenu: ContextMenuColors(
            dimBackdrop: Color(hex: 0x000000, alpha: 0.60),
            cardBackground: Color(hex: 0x252525, alpha: 0.78),
            separator: Color(hex: 0xFFFFFF, alpha: 0.15),
            groupDivider: Color(hex: 0x8A8A8A, alpha: 0.20),
            itemText: Color(hex: 0xFFFFFF),
            destructiveText: Color(hex: 0xEB5545)
        ),
        wallpaper: WallpaperPalette(
            kind: .meshWithPattern,
            baseBackground: Color(hex: 0x000000),
            meshColors: [
                Color(hex: 0x954A86),
                Color(hex: 0x7A5EEF),
                Color(hex: 0xD67CFF),
                Color(hex: 0xF38B58),
            ],
            patternIntensity: -0.34
        )
    )

    /// Dark tinted preset: deep plum-tinted chrome and bubbles with negative pattern.
    static let nightBlue = DiguesTheme(
        preset: .nightBlue,
        isDark: true,
        accent: Color(hex: 0xD860C4),
        chrome: Chrome(
            navBarBackground: Color(hex: 0x221821, alpha: 0.90),
            navBarPrimaryText: Color(hex: 0xFFFFFF),
            navBarSecondaryText: Color(hex: 0xA892A5),
            navBarDisabledText: Color(hex: 0x6B5468),
            navBarSeparator: Color(hex: 0x3D2A3B),
            tabBarBackground: Color(hex: 0x221821, alpha: 0.90),
            tabBarSeparator: Color(hex: 0x3D2A3B),
            tabBarIconUnselected: Color(hex: 0x9C8499),
            tabBarIconSelected: Color(hex: 0xD860C4),
            tabBarLabelUnselected: Color(hex: 0x9C8499),
            tabBarLabelSelected: Color(hex: 0xD860C4),
            tabBadgeBackground: Color(hex: 0xFF4245),
            tabBadgeText: Color(hex: 0xFFFFFF),
            searchInputFill: Color(hex: 0xFFFFFF, alpha: 0.10),
            searchPlaceholder: Color(hex: 0x9C8499),
            glassPanelTint: Color(hex: 0xFFFFFF, alpha: 0.025),
            glassClearTint: Color(hex: 0x000000, alpha: 0.28)
        ),
        list: ListColors(
            plainBackground: Color(hex: 0x1B131A),
            blocksBackground: Color(hex: 0x150E14),
            blockCardBackground: Color(hex: 0x221821),
            modalCardBackground: Color(hex: 0x2C1F2B),
            highlightedBackground: Color(hex: 0x322330),
            separator: Color(hex: 0x362634),
            primaryText: Color(hex: 0xFFFFFF),
            secondaryText: Color(hex: 0x9C8499),
            sectionHeaderText: Color(hex: 0x9C8499),
            disclosureChevron: Color(hex: 0x6B5468),
            destructive: Color(hex: 0xEB5545),
            switchOn: Color(hex: 0xD860C4),
            switchOff: Color(hex: 0x3E2C3C)
        ),
        chatList: ChatListColors(
            background: Color(hex: 0x1B131A),
            pinnedBackground: Color(hex: 0x221821),
            selectedBackground: Color(hex: 0x2E202C),
            highlightedBackground: Color(hex: 0x2E202C),
            pinnedHighlightedBackground: Color(hex: 0x2E202C),
            titleText: Color(hex: 0xFFFFFF),
            authorPrefixText: Color(hex: 0xFFFFFF),
            previewText: Color(hex: 0x9C8499),
            timestampText: Color(hex: 0x9C8499),
            checkmark: Color(hex: 0xD860C4),
            secretGreen: Color(hex: 0x4CC91F),
            verifiedSystemBlue: Color(hex: 0xD860C4),
            mutedIcon: Color(hex: 0x6B5468),
            pinnedIcon: Color(hex: 0x6B5468),
            draftText: Color(hex: 0xEB5545),
            reactionHeart: Color(hex: 0xFF2D55),
            onlineDot: Color(hex: 0x4CC91F),
            unreadBadgeActiveBackground: Color(hex: 0xD860C4),
            unreadBadgeMutedBackground: Color(hex: 0x5E475B),
            unreadBadgeText: Color(hex: 0xFFFFFF),
            swipeUnread: Color(hex: 0xD860C4),
            swipePin: Color(hex: 0x08A723),
            swipeMute: Color(hex: 0xCD7800),
            swipeDelete: Color(hex: 0xC70C0C),
            swipeArchive: Color(hex: 0x5E475B)
        ),
        bubbles: BubbleColors(
            incomingFill: Color(hex: 0x2C1E2B),
            incomingStroke: nil,
            incomingHighlightedFill: Color(hex: 0x3D2A3B),
            incomingText: Color(hex: 0xFFFFFF),
            incomingSecondaryText: Color(hex: 0x9C8499),
            incomingAccentText: Color(hex: 0xD860C4),
            outgoingFillColors: [Color(hex: 0x7A396F), Color(hex: 0x5D2754)],
            outgoingStroke: nil,
            outgoingHighlightedFill: Color(hex: 0x8A437E),
            outgoingText: Color(hex: 0xFFFFFF),
            outgoingSecondaryText: Color(hex: 0xE2B8DC),
            outgoingAccentText: Color(hex: 0xDF96D3),
            outgoingCheckmark: Color(hex: 0xDF96D3),
            outgoingAccentControl: Color(hex: 0xDF96D3),
            failedIndicator: Color(hex: 0xEB5545),
            unencryptedWarning: Color(hex: 0xF09A37),
            mediaOverlayPillBackground: Color(hex: 0x000000, alpha: 0.30),
            mediaOverlayPillText: Color(hex: 0xFFFFFF),
            datePillBackground: Color(hex: 0x221821, alpha: 0.70),
            servicePillBackground: Color(hex: 0x221821, alpha: 0.70),
            pillText: Color(hex: 0xFFFFFF),
            unreadBannerBackground: Color(hex: 0x221821),
            unreadBannerStroke: nil,
            unreadBannerText: Color(hex: 0xFFFFFF),
            incomingReaction: .init(
                inactiveBackground: Color(hex: 0xFFFFFF, alpha: 0.07), inactiveForeground: Color(hex: 0xFFFFFF),
                activeBackground: Color(hex: 0xD860C4), activeForeground: Color(hex: 0xFFFFFF)),
            outgoingReaction: .init(
                inactiveBackground: Color(hex: 0xFFFFFF, alpha: 0.10), inactiveForeground: Color(hex: 0xFFFFFF),
                activeBackground: Color(hex: 0xFFFFFF), activeForeground: nil)
        ),
        composer: ComposerColors(
            inputFill: Color(hex: 0x221821),
            inputStroke: Color(hex: 0xFFFFFF, alpha: 0.08),
            placeholderText: Color(hex: 0x9C8499),
            inputText: Color(hex: 0xFFFFFF),
            buttonTint: Color(hex: 0x9C8499),
            sendButtonBackground: Color(hex: 0xD860C4),
            sendButtonIcon: Color(hex: 0xFFFFFF),
            recordingDot: Color(hex: 0xEB5545)
        ),
        contextMenu: ContextMenuColors(
            dimBackdrop: Color(hex: 0x000000, alpha: 0.60),
            cardBackground: Color(hex: 0x281C27, alpha: 0.85),
            separator: Color(hex: 0xFFFFFF, alpha: 0.12),
            groupDivider: Color(hex: 0x8A8A8A, alpha: 0.20),
            itemText: Color(hex: 0xFFFFFF),
            destructiveText: Color(hex: 0xEB5545)
        ),
        wallpaper: WallpaperPalette(
            kind: .meshWithPattern,
            baseBackground: Color(hex: 0x181117),
            meshColors: [
                Color(hex: 0x542B4E),
                Color(hex: 0x2B1929),
                Color(hex: 0x3E213A),
                Color(hex: 0x241522),
            ],
            patternIntensity: -0.40
        )
    )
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

    func voiceActive(outgoing: Bool) -> Color {
        if preset == .night { return .white }
        return outgoing ? bubbles.outgoingAccentControl : bubbles.incomingAccentText
    }

    func voiceInactive(outgoing: Bool) -> Color {
        switch preset {
        case .classic: Color(hex: outgoing ? 0x93D987 : 0xCACACA)
        case .day: outgoing ? .white.opacity(0.65) : Color(hex: 0xCACACA)
        case .night: .white.opacity(outgoing ? 0.5 : 0.4)
        case .nightBlue: outgoing ? bubbles.outgoingSecondaryText : accent.opacity(0.5)
        }
    }
}
