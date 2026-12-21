import SwiftUI
import UIKit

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

    func font(for dynamicTypeSize: DynamicTypeSize, family: ModernFontFamily? = nil) -> Font {
        let scaled = pointSize(for: dynamicTypeSize)
        guard let family else {
            var font = Font.system(size: scaled, weight: weight, design: design)
            if italic { font = font.italic() }
            if monospacedDigit { font = font.monospacedDigit() }
            return font
        }
        let resolvedFamily: ModernFontFamily = design == .monospaced ? .monospaced : family
        let resolved = ModernFont.uiFont(
            size: scaled, weight: Self.uiWeight(weight), family: resolvedFamily,
            italic: italic, monospacedDigit: monospacedDigit)
        return Font(resolved)
    }

    func uiFont(for dynamicTypeSize: DynamicTypeSize, family: ModernFontFamily? = nil) -> UIFont {
        let scaled = pointSize(for: dynamicTypeSize)
        let resolvedWeight = Self.uiWeight(weight)
        guard let family else {
            var font: UIFont =
                switch design {
                case .monospaced:
                    .monospacedSystemFont(ofSize: scaled, weight: resolvedWeight)
                case .rounded:
                    {
                        let base = UIFont.systemFont(ofSize: scaled, weight: resolvedWeight)
                        return base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: scaled) }
                            ?? base
                    }()
                case .serif:
                    {
                        let base = UIFont.systemFont(ofSize: scaled, weight: resolvedWeight)
                        return base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: scaled) }
                            ?? base
                    }()
                default:
                    .systemFont(ofSize: scaled, weight: resolvedWeight)
                }
            if italic,
                let descriptor = font.fontDescriptor.withSymbolicTraits(
                    font.fontDescriptor.symbolicTraits.union(.traitItalic))
            {
                font = UIFont(descriptor: descriptor, size: scaled)
            }
            if monospacedDigit, design != .monospaced {
                font = ModernFont.withMonospacedDigits(font, size: scaled)
            }
            return font
        }
        let resolvedFamily: ModernFontFamily = design == .monospaced ? .monospaced : family
        return ModernFont.uiFont(
            size: scaled, weight: resolvedWeight, family: resolvedFamily,
            italic: italic, monospacedDigit: monospacedDigit)
    }

    private static func uiWeight(_ weight: Font.Weight) -> UIFont.Weight {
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

extension EnvironmentValues {
    /// Active font family in Modern mode; `nil` in Classic mode so system typography stays pixel-identical.
    @Entry var modernFontFamily: ModernFontFamily? = nil
}

private struct DiguesFontModifier: ViewModifier {
    let token: DiguesFont
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.modernFontFamily) private var modernFontFamily

    func body(content: Content) -> some View {
        content.font(token.font(for: dynamicTypeSize, family: modernFontFamily))
    }
}

public extension View {
    /// Applies a typography token at the environment's Dynamic Type size.
    nonisolated func font(_ token: DiguesFont) -> some View { modifier(DiguesFontModifier(token: token)) }

    /// Applies consistent section header typography (uppercase bold with subtle tracking in monospaced mode).
    nonisolated func diguesSectionHeaderStyle() -> some View { modifier(DiguesSectionHeaderModifier()) }

    /// Applies consistent section footer typography following the active Modern font family.
    nonisolated func diguesSectionFooterStyle() -> some View { modifier(DiguesSectionFooterModifier()) }
}

private struct DiguesSectionHeaderModifier: ViewModifier {
    @Environment(\.modernFontFamily) private var modernFontFamily

    @ViewBuilder
    func body(content: Content) -> some View {
        if let modernFontFamily {
            if modernFontFamily == .monospaced {
                content
                    .font(DiguesTypography.listSectionHeaderMono)
                    .textCase(.uppercase)
                    .tracking(0.6)
            } else {
                content
                    .font(DiguesTypography.listSectionHeader)
            }
        } else {
            content
        }
    }
}

private struct DiguesSectionFooterModifier: ViewModifier {
    @Environment(\.modernFontFamily) private var modernFontFamily

    @ViewBuilder
    func body(content: Content) -> some View {
        if modernFontFamily != nil {
            content.font(DiguesFont(size: 13))
        } else {
            content
        }
    }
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

    /// Extra leading between message lines and below the last one, where the date sits.
    static func messageLineSpacing(for font: UIFont) -> CGFloat {
        (font.ascender - font.descender) * 0.12
    }

    static func messageLineSpacing(for size: CGFloat, family: ModernFontFamily? = nil) -> CGFloat {
        let font: UIFont =
            if let family {
                ModernFont.uiFont(size: size, weight: .regular, family: family)
            } else {
                .systemFont(ofSize: size)
            }
        return messageLineSpacing(for: font)
    }

    static func messageLineSpacing(size: CGFloat, family: ModernFontFamily? = nil) -> CGFloat {
        messageLineSpacing(for: size, family: family)
    }

    static let messageBodyLineSpacing = messageLineSpacing(for: .systemFont(ofSize: defaultBaseSize))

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

    static func bubbleTimestampSize(base: CGFloat) -> CGFloat { (base * 11 / 17).rounded() }

    public static let datePill = DiguesFont(size: 13, weight: .medium, scalesWithDynamicType: false)
    public static let servicePill = DiguesFont(size: 13)
    public static let unreadBanner = DiguesFont(size: 13, weight: .regular, scalesWithDynamicType: false)
    public static let replyAuthor = DiguesFont(size: 14, weight: .semibold)
    public static let replySnippet = DiguesFont(size: 14)
    public static let forwardPrefix = DiguesFont(size: 14)
    public static let forwardSender = DiguesFont(size: 14, weight: .medium)
    public static let reactionCount = DiguesFont(size: 11, weight: .medium, scalesWithDynamicType: false)
    /// The composer panel's section titles, tabs and emoji: it takes the keyboard's place, so it keeps its size.
    public static let panelSectionHeader = DiguesFont(size: 13, weight: .medium, scalesWithDynamicType: false)
    public static let panelTab = DiguesFont(size: 14, weight: .medium, scalesWithDynamicType: false)
    public static let panelEmoji: Font = .system(size: 32)
    public static let stickerCatalogTitle = DiguesFont(size: 16, weight: .bold)
    /// Fixed 28pt pill button in the sticker catalog.
    public static let stickerCatalogButton = DiguesFont(size: 13, weight: .semibold, scalesWithDynamicType: false)

    // MARK: Navigation & Tabs

    public static let navTitle = DiguesFont(size: 17, weight: .semibold, scalesWithDynamicType: false)
    public static let navSubtitle = DiguesFont(size: 13, weight: .regular, scalesWithDynamicType: false)
    public static let navSubtitleMedium = DiguesFont(size: 13, weight: .medium, scalesWithDynamicType: false)
    public static let navButton = DiguesFont(size: 17, weight: .medium, scalesWithDynamicType: false)
    public static let navButtonPrimary = DiguesFont(size: 17, weight: .bold, scalesWithDynamicType: false)
    public static let tabLabel = DiguesFont(size: 10, weight: .medium, scalesWithDynamicType: false)
    public static let tabLabelSelected = DiguesFont(size: 10, weight: .semibold, scalesWithDynamicType: false)
    public static let tabBadge = DiguesFont(size: 12, weight: .medium, scalesWithDynamicType: false)

    // MARK: Chat List

    public static let chatListTitle = DiguesFont(size: 16, weight: .semibold)
    public static let chatListSenderPrefix = DiguesFont(size: 15)
    public static let chatListPreview = DiguesFont(size: 15)
    public static let chatListServicePreview = DiguesFont(size: 15, italic: true)
    public static let chatListTimestamp = DiguesFont(size: 14)
    public static let unreadBadge = DiguesFont(
        size: 12, weight: .semibold, monospacedDigit: true, scalesWithDynamicType: false)
    public static let scrollBadge = DiguesFont(
        size: 13, weight: .regular, monospacedDigit: true, scalesWithDynamicType: false)
    public static let swipeActionLabel = DiguesFont(size: 11, weight: .regular, scalesWithDynamicType: false)

    // MARK: Lists, Settings, Contacts & Onboarding

    public static let listRowTitle = DiguesFont(size: 17)
    public static let listRowDetail = DiguesFont(size: 17)
    public static let listSectionHeader = DiguesFont(size: 13)
    public static let listSectionHeaderBold = DiguesFont(size: 13, weight: .semibold)
    public static let listSectionHeaderMono = DiguesFont(size: 13, weight: .bold)
    public static let listSectionFooter = DiguesFont(size: 14)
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
    public static let callButtonLabel = DiguesFont(size: 12, weight: .medium, scalesWithDynamicType: false)

    // MARK: Composer & Avatars

    public static func composerInput(base: CGFloat = defaultBaseSize) -> DiguesFont {
        DiguesFont(size: base)
    }

    public static let composerTimer = DiguesFont(size: 15, weight: .regular, design: .monospaced, scalesWithDynamicType: false)

    public static func avatarInitials(diameter: CGFloat) -> Font {
        // 26pt on a 60pt avatar. Chat avatars beside group bubbles use a larger fixed size than the ratio gives.
        let size = diameter == DiguesMetrics.Bubble.groupAvatarSize ? 16 : max(8, (diameter * 26 / 60).rounded(.down))
        return .system(size: size, weight: .bold, design: .rounded)
    }
}
