import Chatmail
import SwiftUI
import UIKit

enum ThemeStudioTab: String, CaseIterable, Identifiable, Sendable {
    case chat
    case home

    var id: String { rawValue }
}

/// Live preview canvas for the Modern Theme Studio and Settings preview card.
struct ThemeShowcaseCanvas: View {
    let tab: ThemeStudioTab
    let flavour: ModernThemeFlavour
    let accentHex: UInt32
    let fontFamily: ModernFontFamily
    let wallpaper: DiguesTheme.WallpaperPalette
    var bottomPadding: CGFloat = 0
    var compact: Bool = false
    var secondaryAccentHex: UInt32? = nil
    var bubbleShape: ModernBubbleShape = .rounded
    var bubbleFill: ModernBubbleFill = .solid

    @State private var chatActions: ChatActions = {
        let actions = ChatActions()
        actions.accountId = -1
        return actions
    }()
    @State private var didSeedPreview = false
    @State private var compactWidth: CGFloat = 358

    private static let previewURL = URL(string: "https://digues.cat/themes")!
    private static let fullItems = makeChatItems(compact: false)
    private static let compactItems = makeChatItems(compact: true)

    private var activePalette: ModernFlavourPalette {
        flavour.resolvedPalette(accentRGB: accentHex)
    }

    private var previewTheme: DiguesTheme {
        var resolved = flavour.theme(
            accentRGB: accentHex,
            secondaryAccentRGB: secondaryAccentHex,
            bubbleFill: bubbleFill
        )
        resolved.wallpaper = wallpaper
        if let harmonized = ModernWallpaperCatalog.harmonizedIncomingBubble(
            for: resolved.wallpaper, flavour: flavour, accentRGB: accentHex
        ) {
            resolved.bubbles.incomingFill = harmonized.fill
            resolved.bubbles.incomingHighlightedFill = harmonized.highlightedFill
            resolved.bubbles.incomingStroke = harmonized.stroke
        }
        return resolved
    }

    private var previewMessageAppearance: MessageAppearance {
        var appearance = MessageAppearanceStore.shared.appearance
        appearance.modern = true
        appearance.fontFamily = fontFamily
        appearance.bubbleShape = bubbleShape
        appearance.bubbleFill = bubbleFill
        return appearance
    }

    var body: some View {
        Group {
            switch tab {
            case .chat:
                chatPreview
            case .home:
                homePreview
            }
        }
        .environment(\.diguesTheme, previewTheme)
        .environment(\.colorScheme, flavour.isDark ? .dark : .light)
        .onAppear {
            ModernFont.registerIfNeeded()
            seedLinkPreviewIfNeeded()
        }
    }

    // MARK: - Chat Preview

    @ViewBuilder private var chatPreview: some View {
        if compact {
            compactChatPreview
        } else {
            fullChatPreview
        }
    }

    private var compactChatPreview: some View {
        let items = Self.compactItems
        let lastOutgoingId = lastOutgoingRowId(in: items)

        return VStack(spacing: 0) {
            ForEach(items) { item in
                HistoryRow(
                    item: item,
                    width: compactWidth,
                    isLastOutgoing: item.id == lastOutgoingId
                )
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: { width in
            if width > 0 {
                compactWidth = width
            }
        }
        .background {
            ChatWallpaperView(wallpaper: wallpaper)
        }
        .clipped()
        .messageAppearance(previewMessageAppearance)
        .environment(\.modernFontFamily, fontFamily)
        .environment(\.chatActions, chatActions)
        .environment(\.forceShowLinkPreviews, true)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Theme preview")
    }

    private var fullChatPreview: some View {
        let items = Self.fullItems
        let lastOutgoingId = lastOutgoingRowId(in: items)

        return GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        HistoryRow(
                            item: item,
                            width: geometry.size.width,
                            isLastOutgoing: item.id == lastOutgoingId
                        )
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .bottom)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Theme preview")
            }
            .defaultScrollAnchor(.bottom)
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                ComposerPreviewBar()
                    .padding(.top, 4)
                    .padding(.bottom, bottomPadding > 0 ? bottomPadding + 10 : 12)
            }
        }
        .background {
            ChatWallpaperView(wallpaper: wallpaper)
                .ignoresSafeArea()
        }
        .messageAppearance(previewMessageAppearance)
        .environment(\.modernFontFamily, fontFamily)
        .environment(\.chatActions, chatActions)
        .environment(\.forceShowLinkPreviews, true)
    }

    // MARK: - Home Preview

    @ViewBuilder private var homePreview: some View {
        let rows = compact ? Array(HomePreviewRow.samples.prefix(3)) : HomePreviewRow.samples

        if compact {
            homeContent(rows: rows)
                .padding(.vertical, 10)
                .background(Color(hex: activePalette.canvas))
                .clipped()
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Theme preview")
        } else {
            ScrollView {
                homeContent(rows: rows)
                    .padding(.top, 8)
                    .padding(.bottom, bottomPadding > 0 ? bottomPadding + 16 : 16)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Color(hex: activePalette.canvas).ignoresSafeArea())
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Theme preview")
        }
    }

    private func homeContent(rows: [HomePreviewRow]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HomePreviewFilterBar(
                palette: activePalette,
                fontFamily: fontFamily
            )
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    HomePreviewChatRow(
                        row: row,
                        palette: activePalette,
                        accentHex: resolvedAccentHex,
                        fontFamily: fontFamily
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var resolvedAccentHex: UInt32 {
        flavour.resolvedAccentHex(accentRGB: accentHex)
    }

    private func seedLinkPreviewIfNeeded() {
        guard !didSeedPreview else { return }
        didSeedPreview = true
        LinkPreviewStore.seedMemory(
            LinkPreview(
                url: Self.previewURL,
                site: "digues.cat",
                title: String(localized: "Digues Themes"),
                description: String(localized: "Private messaging with curated themes and calm wallpapers."),
                imageFile: nil,
                imageWidth: 0,
                imageHeight: 0
            )
        )
        let pollIcon = Bundle.main.path(forResource: "showcase-poll-icon", ofType: "png")
            .flatMap { UIImage(contentsOfFile: $0) }
        WebxdcStore.shared.seedMemory(
            accountId: -1,
            messageId: 8,
            info: WebxdcInfo(
                name: "Poll",
                icon: "icon.png",
                document: String(localized: "Dinner on Friday"),
                summary: String(localized: "3 votes · Digues Poll"),
                sourceCodeUrl: nil,
                internetAccess: false,
                selfAddr: "me@example.org",
                isAppSender: false,
                isBroadcast: false,
                sendUpdateInterval: 1000,
                sendUpdateMaxSize: 65_536
            ),
            icon: pollIcon
        )
    }

    private func lastOutgoingRowId(in items: [HistoryItem]) -> String? {
        items.last { item in
            guard case .message(let message, _, _, _, _, _, _, _, _) = item else { return false }
            return message.isOutgoing
        }?.id
    }

    // MARK: - Sample Conversation Fixture

    private static func makeChatItems(compact: Bool, now: Date = .now, calendar: Calendar = .current) -> [HistoryItem] {
        let todayStart = calendar.startOfDay(for: now)
        let yesterdayDate = calendar.date(byAdding: .hour, value: -3, to: todayStart) ?? now.addingTimeInterval(-36_000)
        let todayBase =
            calendar.date(bySettingHour: 10, minute: 40, second: 0, of: now)
            ?? todayStart.addingTimeInterval(10 * 3600 + 40 * 60)

        let yesterdayTS = Int64(yesterdayDate.timeIntervalSince1970)
        let todayTS = Int64(todayBase.timeIntervalSince1970)

        let annaName = "Anna"
        let annaStyledText = String(localized: "Love how **bold**, _italic_, and `code` look in these themes!")
        let vallsCaption = String(localized: "Look at the light on the Campanar de Valls today!")
        let vallsPath = Bundle.main.path(forResource: "campanar-valls", ofType: "jpg")
        let stickerPath =
            Bundle.main.path(forResource: "Minai__🔥__15-fire", ofType: "webp")
            ?? Bundle.main.urls(forResourcesWithExtension: "webp", subdirectory: nil)?.first?.path

        let markdownWithCode = """
            \(annaStyledText)

            > \(String(localized: "Contrast stays above 4.5:1 everywhere."))

            ```swift
            let mode = ModernThemeMode.oled
            ```
            """

        let tableMarkdown = """
            | Theme | Mode | WCAG |
            | --- | --- | --- |
            | Monokai | Dark | AAA |
            | Cyberpunk | Dark | AA |
            | Tokyo Night | OLED | AAA |
            """

        var fullRows: [[String: Any]] = [
            [
                "id": 1,
                "fromId": 2,
                "state": 16,
                "timestamp": yesterdayTS,
                "viewType": "Text",
                "text": String(localized: "Are you free tomorrow to review the new palette?"),
                "sender": ["id": 2, "displayName": annaName, "address": "anna@example.org", "color": "#876492"],
            ],
            [
                "id": 2,
                "fromId": 2,
                "state": 16,
                "timestamp": todayTS,
                "viewType": "Text",
                "isInfo": true,
                "text": String(localized: "Messages are end-to-end encrypted."),
                "sender": ["id": 2, "displayName": annaName, "address": "anna@example.org", "color": "#876492"],
            ],
        ]

        if let vallsPath {
            fullRows.append([
                "id": 3,
                "fromId": 2,
                "state": 16,
                "timestamp": todayTS + 45,
                "viewType": "Image",
                "file": vallsPath,
                "dimensionsWidth": 675,
                "dimensionsHeight": 900,
                "text": vallsCaption,
                "sender": ["id": 2, "displayName": annaName, "address": "anna@example.org", "color": "#876492"],
                "reactions": [
                    "reactions": [
                        ["emoji": "❤️", "count": 2, "isFromSelf": false],
                        ["emoji": "🔥", "count": 1, "isFromSelf": true],
                    ]
                ],
            ])
        }

        var quoteDict: [String: Any] = [
            "kind": "WithMessage",
            "text": vallsPath != nil ? vallsCaption : annaStyledText,
            "messageId": 3,
            "chatId": 10,
            "authorDisplayName": annaName,
            "authorDisplayColor": "#876492",
        ]
        if let vallsPath {
            quoteDict["image"] = vallsPath
        }

        fullRows.append(contentsOf: [
            [
                "id": 4,
                "fromId": 1,
                "state": 28,
                "timestamp": todayTS + 95,
                "viewType": "Text",
                "text": String(localized: "What a shot! That blue sky is unreal."),
                "sender": ["id": 1, "displayName": "Me", "address": "me@example.org", "color": "#000000"],
                "quote": quoteDict,
            ],
            [
                "id": 5,
                "fromId": 2,
                "state": 16,
                "timestamp": todayTS + 150,
                "viewType": "Text",
                "text": markdownWithCode,
                "sender": ["id": 2, "displayName": annaName, "address": "anna@example.org", "color": "#876492"],
                "reactions": [
                    "reactions": [
                        ["emoji": "👍", "count": 1, "isFromSelf": true]
                    ]
                ],
            ],
            [
                "id": 6,
                "fromId": 1,
                "state": 28,
                "timestamp": todayTS + 210,
                "viewType": "Text",
                "text": tableMarkdown,
                "sender": ["id": 1, "displayName": "Me", "address": "me@example.org", "color": "#000000"],
            ],
        ])

        if let stickerPath {
            fullRows.append([
                "id": 7,
                "fromId": 2,
                "state": 16,
                "timestamp": todayTS + 260,
                "viewType": "Sticker",
                "file": stickerPath,
                "dimensionsWidth": 512,
                "dimensionsHeight": 512,
                "text": "",
                "sender": ["id": 2, "displayName": annaName, "address": "anna@example.org", "color": "#876492"],
            ])
        }

        fullRows.append(contentsOf: [
            [
                "id": 8,
                "fromId": 2,
                "state": 16,
                "timestamp": todayTS + 310,
                "viewType": "Webxdc",
                "fileName": "poll.xdc",
                "downloadState": "Done",
                "text": "",
                "sender": ["id": 2, "displayName": annaName, "address": "anna@example.org", "color": "#876492"],
            ],
            [
                "id": 9,
                "fromId": 2,
                "state": 16,
                "timestamp": todayTS + 360,
                "viewType": "File",
                "fileName": "Design-Tokens.pdf",
                "fileBytes": 248_000,
                "downloadState": "Done",
                "text": "",
                "sender": ["id": 2, "displayName": annaName, "address": "anna@example.org", "color": "#876492"],
            ],
            [
                "id": 10,
                "fromId": 1,
                "state": 28,
                "timestamp": todayTS + 425,
                "viewType": "Text",
                "text": String(localized: "Everything stays super readable across light, dark, and OLED."),
                "sender": ["id": 1, "displayName": "Me", "address": "me@example.org", "color": "#000000"],
            ],
            [
                "id": 11,
                "fromId": 1,
                "state": 28,
                "timestamp": todayTS + 445,
                "viewType": "Text",
                "text": String(localized: "Take a look: https://digues.cat/themes"),
                "sender": ["id": 1, "displayName": "Me", "address": "me@example.org", "color": "#000000"],
            ],
            [
                "id": 12,
                "fromId": 2,
                "state": 16,
                "timestamp": todayTS + 510,
                "viewType": "Text",
                "text": String(localized: "Looks awesome, shipping it!"),
                "sender": ["id": 2, "displayName": annaName, "address": "anna@example.org", "color": "#876492"],
            ],
            [
                "id": 13,
                "fromId": 1,
                "state": 26,
                "timestamp": todayTS + 560,
                "viewType": "Text",
                "text": String(localized: "Ready whenever you are."),
                "sender": ["id": 1, "displayName": "Me", "address": "me@example.org", "color": "#000000"],
            ],
        ])

        let compactRows: [[String: Any]] = [
            [
                "id": 3,
                "fromId": 2,
                "state": 16,
                "timestamp": todayTS + 60,
                "viewType": "Text",
                "text": annaStyledText,
                "sender": ["id": 2, "displayName": annaName, "address": "anna@example.org", "color": "#876492"],
                "reactions": [
                    "reactions": [
                        ["emoji": "🔥", "count": 2, "isFromSelf": false],
                        ["emoji": "👍", "count": 1, "isFromSelf": true],
                    ]
                ],
            ],
            [
                "id": 4,
                "fromId": 1,
                "state": 28,
                "timestamp": todayTS + 125,
                "viewType": "Text",
                "text": String(localized: "Everything stays super readable across light, dark, and OLED."),
                "sender": ["id": 1, "displayName": "Me", "address": "me@example.org", "color": "#000000"],
                "quote": [
                    "kind": "WithMessage",
                    "text": annaStyledText,
                    "messageId": 3,
                    "chatId": 10,
                    "authorDisplayName": annaName,
                    "authorDisplayColor": "#876492",
                ],
            ],
        ]

        let selectedRows = compact ? compactRows : fullRows
        let messages = selectedRows.compactMap { row -> ChatMessage? in
            let timestamp = row["timestamp"] ?? todayTS
            let defaults: [String: Any] = [
                "chatId": 10,
                "sortTimestamp": timestamp,
                "receivedTimestamp": timestamp,
                "dimensionsWidth": 0,
                "dimensionsHeight": 0,
                "isInfo": false,
                "systemMessageType": "Unknown",
            ]
            let json = row.merging(defaults) { own, _ in own }
            guard let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
            return try? JSONDecoder().decode(ChatMessage.self, from: data)
        }
        return HistoryItem.build(messages, isGroup: false, calendar: calendar)
    }
}

// MARK: - Composer Preview Bar

private struct ComposerPreviewBar: View {
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        GlassEffectContainer(spacing: DiguesMetrics.Composer.elementGap) {
            HStack(alignment: .bottom, spacing: DiguesMetrics.Composer.elementGap) {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(theme.composer.inputText)
                    .frame(
                        width: DiguesMetrics.Composer.buttonSize,
                        height: DiguesMetrics.Composer.buttonSize
                    )
                    .diguesGlassCircle(.panel)

                HStack(spacing: 0) {
                    Text("Message")
                        .font(DiguesTypography.composerInput())
                        .foregroundStyle(theme.composer.placeholderText)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    HStack(spacing: 14) {
                        Image(systemName: "face.smiling")
                        Image(systemName: "camera")
                        Image(systemName: "mic")
                    }
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(theme.composer.inputText)
                }
                .padding(.leading, 16)
                .padding(.trailing, 14)
                .frame(height: DiguesMetrics.Composer.rowHeight)
                .diguesGlassPill(.panel)
            }
        }
        .padding(.horizontal, 16)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Home Preview Components

private struct HomePreviewFilterBar: View {
    let palette: ModernFlavourPalette
    let fontFamily: ModernFontFamily

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var pills: [(title: String, isActive: Bool)] {
        [
            (String(localized: "All"), true),
            (String(localized: "Work"), false),
            (String(localized: "Friends"), false),
        ]
    }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(pills.enumerated()), id: \.offset) { _, pill in
                let fontSize = DiguesTypography.scaled(13.5, for: dynamicTypeSize)
                let font = Font(
                    ModernFont.uiFont(
                        size: fontSize,
                        weight: pill.isActive ? .semibold : .medium,
                        family: fontFamily
                    )
                )
                Text(verbatim: pill.title)
                    .font(font)
                    .foregroundStyle(Color(hex: pill.isActive ? palette.canvas : palette.secondaryText))
                    .lineLimit(1)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background {
                        Capsule()
                            .fill(Color(hex: pill.isActive ? palette.primaryText : palette.surface))
                    }
                    .overlay {
                        if !pill.isActive, palette.bordered {
                            Capsule()
                                .strokeBorder(Color(hex: palette.border), lineWidth: 1)
                        }
                    }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .frame(height: 38)
    }
}

private struct HomePreviewRow: Identifiable {
    let id: Int
    let title: String
    let preview: String
    let timestamp: String
    let unreadCount: Int
    let isPinned: Bool
    let isMuted: Bool
    let isReadReceipt: Bool
    let isSavedMessages: Bool
    let avatarSeedId: Int

    static var samples: [HomePreviewRow] {
        [
            HomePreviewRow(
                id: 1,
                title: String(localized: "Design Studio"),
                preview: String(localized: "You: Pushed the latest builds"),
                timestamp: "10:42",
                unreadCount: 0,
                isPinned: true,
                isMuted: false,
                isReadReceipt: true,
                isSavedMessages: false,
                avatarSeedId: 2
            ),
            HomePreviewRow(
                id: 2,
                title: "Anna",
                preview: String(localized: "Can you check the dark theme contrast?"),
                timestamp: "10:38",
                unreadCount: 3,
                isPinned: false,
                isMuted: false,
                isReadReceipt: false,
                isSavedMessages: false,
                avatarSeedId: 6
            ),
            HomePreviewRow(
                id: 3,
                title: String(localized: "Release Updates"),
                preview: String(localized: "New beta is ready for testing"),
                timestamp: "09:15",
                unreadCount: 1,
                isPinned: false,
                isMuted: true,
                isReadReceipt: false,
                isSavedMessages: false,
                avatarSeedId: 3
            ),
            HomePreviewRow(
                id: 4,
                title: String(localized: "Saved Messages"),
                preview: String(localized: "Color tokens and spacing notes"),
                timestamp: String(localized: "Yesterday"),
                unreadCount: 0,
                isPinned: false,
                isMuted: false,
                isReadReceipt: false,
                isSavedMessages: true,
                avatarSeedId: 5
            ),
            HomePreviewRow(
                id: 5,
                title: "Marc",
                preview: String(localized: "See you after lunch!"),
                timestamp: String(localized: "Yesterday"),
                unreadCount: 0,
                isPinned: false,
                isMuted: false,
                isReadReceipt: false,
                isSavedMessages: false,
                avatarSeedId: 0
            ),
        ]
    }
}

private struct HomePreviewChatRow: View {
    let row: HomePreviewRow
    let palette: ModernFlavourPalette
    let accentHex: UInt32
    let fontFamily: ModernFontFamily

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var accentColor: Color { Color(hex: accentHex) }

    private var accentOnColor: Color {
        let whiteContrast = ModernThemeCatalog.wcagContrastRatio(0xFFFFFF, accentHex)
        let blackContrast = ModernThemeCatalog.wcagContrastRatio(0x000000, accentHex)
        return whiteContrast >= blackContrast ? .white : .black
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            avatarView

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 5) {
                    Text(verbatim: row.title)
                        .font(scaledFont(size: 17, weight: .medium))
                        .foregroundStyle(Color(hex: palette.primaryText))
                        .lineLimit(1)

                    if row.isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color(hex: palette.tertiaryText))
                    }

                    Spacer(minLength: 4)

                    if row.isReadReceipt {
                        CheckmarksView(status: .read, context: .bubble, tint: accentColor)
                            .environment(\.modernChat, true)
                    }

                    if row.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color(hex: palette.tertiaryText))
                    }

                    Text(verbatim: row.timestamp)
                        .font(scaledFont(size: 13.5, weight: .regular))
                        .foregroundStyle(Color(hex: palette.tertiaryText))
                        .lineLimit(1)
                }

                HStack(alignment: .center, spacing: 10) {
                    Text(verbatim: row.preview)
                        .font(scaledFont(size: 15, weight: .regular))
                        .foregroundStyle(Color(hex: palette.secondaryText))
                        .lineLimit(1)

                    Spacer(minLength: 0)

                    if row.unreadCount > 0 {
                        Text(verbatim: "\(row.unreadCount)")
                            .font(scaledFont(size: 12, weight: .semibold, monospacedDigit: true))
                            .foregroundStyle(
                                row.isMuted ? Color(hex: palette.secondaryText) : accentOnColor
                            )
                            .padding(.horizontal, 6)
                            .frame(minWidth: 20)
                            .frame(height: 20)
                            .background {
                                Capsule()
                                    .fill(row.isMuted ? Color(hex: palette.elevatedSurface) : accentColor)
                            }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private var avatarView: some View {
        let gradient = avatarGradient
        return ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [gradient.top, gradient.bottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            if row.isSavedMessages {
                Image(systemName: "bookmark.fill")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.white)
            } else {
                Text(verbatim: DiguesAvatarPalette.initials(for: row.title))
                    .font(
                        Font(
                            ModernFont.uiFont(
                                size: 21,
                                weight: .semibold,
                                family: fontFamily
                            )
                        )
                    )
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 60, height: 60)
        .overlay {
            if palette.bordered {
                Circle()
                    .strokeBorder(Color(hex: palette.border), lineWidth: 1)
            }
        }
    }

    private var avatarGradient: (top: Color, bottom: Color) {
        if row.isSavedMessages {
            let topHex = ModernThemeCatalog.mixRGB(accentHex, with: 0xFFFFFF, amount: 0.14)
            return (Color(hex: topHex), Color(hex: accentHex))
        }
        return DiguesAvatarPalette.gradient(for: row.avatarSeedId)
    }

    private func scaledFont(size: CGFloat, weight: UIFont.Weight, monospacedDigit: Bool = false) -> Font {
        let scaled = DiguesTypography.scaled(size, for: dynamicTypeSize)
        return Font(
            ModernFont.uiFont(
                size: scaled,
                weight: weight,
                family: fontFamily,
                monospacedDigit: monospacedDigit
            )
        )
    }
}
