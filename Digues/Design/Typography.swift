import SwiftUI
import UIKit

/// Returns system UIFonts and SwiftUI Fonts with optional italic and monospaced-digit traits.
enum DiguesSystemFont {
    nonisolated static func uiFont(
        size: CGFloat,
        weight: UIFont.Weight = .regular,
        italic: Bool = false,
        monospacedDigit: Bool = false
    ) -> UIFont {
        var base: UIFont =
            monospacedDigit
            ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            : UIFont.systemFont(ofSize: size, weight: weight)
        if italic {
            let traits = base.fontDescriptor.symbolicTraits.union(.traitItalic)
            if let descriptor = base.fontDescriptor.withSymbolicTraits(traits) {
                base = UIFont(descriptor: descriptor, size: size)
            }
        }
        return base
    }

    nonisolated static func font(
        size: CGFloat,
        weight: Font.Weight = .regular,
        italic: Bool = false,
        monospacedDigit: Bool = false
    ) -> Font {
        var font = Font.system(size: size, weight: weight)
        if italic { font = font.italic() }
        if monospacedDigit { font = font.monospacedDigit() }
        return font
    }

    nonisolated static func uiWeight(_ weight: Font.Weight) -> UIFont.Weight {
        switch weight {
        case .ultraLight: .ultraLight
        case .thin: .thin
        case .light: .light
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        case .black: .black
        default: .regular
        }
    }
}

/// The text steps (`regular` = 17pt default) the system text size maps to.
public enum DiguesFontScale: CGFloat, CaseIterable, Sendable, Hashable, Identifiable {
    case extraSmall = 14
    case small = 15
    case medium = 16
    case regular = 17
    case large = 19
    case extraLarge = 23
    case extraLargeX2 = 26

    public var id: CGFloat { rawValue }
    public var pointSize: CGFloat { rawValue }
}

/// A design point size that follows Dynamic Type along its nearest text style. At the default text size
/// (`.large`) it resolves to exactly `size`, so the default layout stays as designed.
public struct DiguesFont: Sendable {
    public let size: CGFloat
    public var weight: Font.Weight = .regular
    public var design: Font.Design = .default
    public var italic = false
    public var monospacedDigit = false
    public var scalesWithDynamicType = true

    public func pointSize(for dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        scalesWithDynamicType ? DiguesTypography.scaled(size, for: dynamicTypeSize) : size
    }

    public func font(for dynamicTypeSize: DynamicTypeSize) -> Font {
        let scaled = pointSize(for: dynamicTypeSize)
        var font = Font.system(size: scaled, weight: weight, design: design)
        if italic { font = font.italic() }
        if monospacedDigit { font = font.monospacedDigit() }
        return font
    }

    func uiFont(for dynamicTypeSize: DynamicTypeSize) -> UIFont {
        let scaled = pointSize(for: dynamicTypeSize)
        let resolvedWeight = Self.uiWeight(weight)
        guard design == .default else {
            var font: UIFont =
                switch design {
                case .monospaced:
                    .monospacedSystemFont(ofSize: scaled, weight: resolvedWeight)
                case .rounded:
                    UIFont.systemFont(ofSize: scaled, weight: resolvedWeight).fontDescriptor.withDesign(.rounded)
                        .map { UIFont(descriptor: $0, size: scaled) } ?? .systemFont(ofSize: scaled, weight: resolvedWeight)
                case .serif:
                    UIFont.systemFont(ofSize: scaled, weight: resolvedWeight).fontDescriptor.withDesign(.serif)
                        .map { UIFont(descriptor: $0, size: scaled) } ?? .systemFont(ofSize: scaled, weight: resolvedWeight)
                default:
                    .systemFont(ofSize: scaled, weight: resolvedWeight)
                }
            if italic,
                let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic))
            {
                font = UIFont(descriptor: descriptor, size: scaled)
            }
            if monospacedDigit, design != .monospaced {
                let descriptor = font.fontDescriptor.addingAttributes([
                    .featureSettings: [
                        [
                            UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                            UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
                        ]
                    ]
                ])
                font = UIFont(descriptor: descriptor, size: scaled)
            }
            return font
        }
        return DiguesSystemFont.uiFont(
            size: scaled,
            weight: resolvedWeight,
            italic: italic,
            monospacedDigit: monospacedDigit
        )
    }

    private static func uiWeight(_ weight: Font.Weight) -> UIFont.Weight {
        DiguesSystemFont.uiWeight(weight)
    }
}

private struct DiguesFontModifier: ViewModifier {
    let token: DiguesFont
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        content.font(token.font(for: dynamicTypeSize))
    }
}

public extension View {
    /// Applies a typography token at the environment's Dynamic Type size.
    func font(_ token: DiguesFont) -> some View { modifier(DiguesFontModifier(token: token)) }
}

/// Design-system typography tokens derived from the UI spec. `DiguesFont` tokens follow the system text size;
/// `Font` tokens are pixel-locked chrome (navigation and tab bars, badges, pills with a fixed height).
public enum DiguesTypography {
    public static let defaultBaseSize: CGFloat = DiguesFontScale.regular.pointSize

    // MARK: Dynamic Type

    /// `size` scaled by the text step of the system text size, the same value SwiftUI text and UIKit measurement use.
    public static func scaled(_ size: CGFloat, for dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        scaled(size, compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(dynamicTypeSize)))
    }

    public static func scaled(_ size: CGFloat, compatibleWith traits: UITraitCollection) -> CGFloat {
        size * step(for: traits.preferredContentSizeCategory).pointSize / defaultBaseSize
    }

    /// The step nearest to the system body size. The accessibility sizes stop at the largest step, so bars, pills and
    /// bubbles keep room for their text instead of growing without end.
    static func step(for category: UIContentSizeCategory) -> DiguesFontScale {
        let body = UIFont.preferredFont(
            forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: category)
        ).pointSize
        return DiguesFontScale.allCases.min { abs($0.pointSize - body) < abs($1.pointSize - body) } ?? .regular
    }

    // MARK: Chat Messages

    public static func messageBody(base: CGFloat = defaultBaseSize) -> DiguesFont {
        DiguesFont(size: base)
    }

    /// Extra leading between message lines (0 matches native font metrics).
    static func messageLineSpacing(for font: UIFont) -> CGFloat { 0 }

    static func messageLineSpacing(size: CGFloat) -> CGFloat {
        messageLineSpacing(for: .systemFont(ofSize: size))
    }

    public static func messageBold(base: CGFloat = defaultBaseSize) -> DiguesFont {
        DiguesFont(size: base, weight: .bold)
    }

    public static func messageItalic(base: CGFloat = defaultBaseSize) -> DiguesFont {
        DiguesFont(size: base, italic: true)
    }

    public static func messageBoldItalic(base: CGFloat = defaultBaseSize) -> DiguesFont {
        DiguesFont(size: base, weight: .semibold, italic: true)
    }

    public static func messageCode(base: CGFloat = defaultBaseSize) -> DiguesFont {
        DiguesFont(size: base, design: .monospaced)
    }

    public static func messageBlockQuote(base: CGFloat = defaultBaseSize) -> DiguesFont {
        DiguesFont(size: max(12, base - 1))
    }

    static func standaloneEmoji(count: Int) -> Font {
        .system(size: count == 1 ? 94 : count == 2 ? 78 : 64)
    }
    public static let bubbleGroupAuthor = DiguesFont(size: 14, weight: .semibold)

    public static func bubbleTimestamp(base: CGFloat = defaultBaseSize) -> DiguesFont {
        DiguesFont(size: bubbleTimestampSize(base: base))
    }

    static func bubbleTimestampSize(base: CGFloat) -> CGFloat { (base * 12 / 17).rounded() }

    public static let datePill: Font = DiguesSystemFont.font(size: 13, weight: .semibold)
    public static let servicePill = DiguesFont(size: 13)
    public static let unreadBanner: Font = DiguesSystemFont.font(size: 13, weight: .regular)
    public static let replyAuthor = DiguesFont(size: 13, weight: .semibold)
    public static let replySnippet = DiguesFont(size: 15)
    public static let forwardPrefix = DiguesFont(size: 14)
    public static let forwardSender = DiguesFont(size: 14, weight: .medium)
    /// The composer panel's section titles, tabs and emoji: it takes the keyboard's place, so it keeps its size.
    public static let panelSectionHeader: Font = DiguesSystemFont.font(size: 13, weight: .medium)
    public static let panelTab: Font = DiguesSystemFont.font(size: 14, weight: .medium)
    public static let panelEmoji: Font = .system(size: 32)
    public static let stickerCatalogTitle = DiguesFont(size: 16, weight: .bold)
    /// Fixed 28pt pill button in the sticker catalog.
    public static let stickerCatalogButton: Font = DiguesSystemFont.font(size: 13, weight: .semibold)

    // MARK: Navigation & Tabs

    public static let navTitle: Font = DiguesSystemFont.font(size: 17, weight: .semibold)
    public static let navSubtitle: Font = DiguesSystemFont.font(size: 13, weight: .regular)
    public static let navButton: Font = DiguesSystemFont.font(size: 17, weight: .medium)
    public static let navButtonPrimary: Font = DiguesSystemFont.font(size: 17, weight: .bold)
    public static let tabLabel: Font = DiguesSystemFont.font(size: 10, weight: .medium)
    public static let tabLabelSelected: Font = DiguesSystemFont.font(size: 10, weight: .semibold)
    public static let tabBadge: Font = DiguesSystemFont.font(size: 12, weight: .medium)

    // MARK: Chat List

    public static let chatListTitle = DiguesFont(size: 16, weight: .semibold)
    public static let chatListSenderPrefix = DiguesFont(size: 15)
    public static let chatListPreview = DiguesFont(size: 15)
    public static let chatListServicePreview = DiguesFont(size: 15, italic: true)
    public static let chatListTimestamp = DiguesFont(size: 14)
    public static let unreadBadge: Font = DiguesSystemFont.font(size: 12, weight: .semibold)
    public static let scrollBadge: Font = DiguesSystemFont.font(size: 13, weight: .regular)
    public static let swipeActionLabel: Font = DiguesSystemFont.font(size: 11, weight: .regular)

    // MARK: Lists, Settings, Contacts & Onboarding

    public static let listRowTitle = DiguesFont(size: 17)
    public static let listRowDetail = DiguesFont(size: 17)
    public static let listSectionHeader = DiguesFont(size: 13)
    public static let listSectionHeaderBold = DiguesFont(size: 13, weight: .semibold)
    public static let listSectionFooter = DiguesFont(size: 14)
    public static let themePillLabel = DiguesFont(size: 15, weight: .medium)
    public static let contactName = DiguesFont(size: 17, weight: .medium)
    public static let contactSubtitle = DiguesFont(size: 13)
    public static let peerInfoName = DiguesFont(size: 28, weight: .medium)
    public static let peerInfoSubtitle = DiguesFont(size: 17)
    public static let primaryButton = DiguesFont(size: 17, weight: .semibold)
    public static let compactButton = DiguesFont(size: 16, weight: .semibold)
    public static let onboardingTitle = DiguesFont(size: 28, weight: .bold)
    public static let onboardingSubtitle = DiguesFont(size: 16)
    public static let stageTitle = DiguesFont(size: 20, weight: .semibold)
    public static let recoveryKey = DiguesFont(size: 20, weight: .medium, design: .monospaced)

    // MARK: Calls

    public static let callName = DiguesFont(size: 28, weight: .semibold)
    public static let callBubbleTitle = DiguesFont(size: 16, weight: .medium)
    public static let callBubbleSubtitle = DiguesFont(size: 13)
    public static let callStatus = DiguesFont(size: 17, monospacedDigit: true)
    /// Under the fixed 64pt call buttons.
    public static let callButtonLabel: Font = DiguesSystemFont.font(size: 12, weight: .medium)

    // MARK: Composer & Avatars

    public static func composerInput(base: CGFloat = defaultBaseSize) -> DiguesFont {
        DiguesFont(size: base)
    }

    public static let composerTimer: Font = DiguesSystemFont.font(size: 15, weight: .regular, monospacedDigit: true)

    public static func avatarInitials(diameter: CGFloat) -> Font {
        // 26pt on a 60pt avatar. Chat avatars beside group bubbles use a larger fixed size than the ratio gives.
        let size = diameter == DiguesMetrics.Bubble.groupAvatarSize ? 16 : max(8, (diameter * 26 / 60).rounded(.down))
        return DiguesSystemFont.font(size: size, weight: .bold)
    }
}
