import Chatmail
import SwiftUI

/// Settings → Personalization → Stickers and GIFs → Quick Reaction: live preview and emoji picker for double-tap.
struct QuickReactionSettingsView: View {
    @AppStorage(ReactionUsage.quickReactionEnabledKey) private var enabled = true
    @AppStorage(ReactionUsage.quickReactionKey) private var storedEmoji = ReactionUsage.quickDefault
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    @State private var reacted = false
    @State private var pickingEmoji = false
    @State private var previewWidth: CGFloat = 358
    @State private var previewActions = ChatActions()

    private var emoji: String {
        storedEmoji.isEmpty ? ReactionUsage.quickDefault : storedEmoji
    }

    private var reduceMotion: Bool {
        systemReducesMotion || !PowerSaving.shared.allows(.interfaceEffects)
    }

    var body: some View {
        List {
            Group {
                Section {
                    previewCard
                        .chatPreviewTheme()
                        .overlay {
                            ConcentricRectangle()
                                .stroke(theme.list.separator, lineWidth: hairline * 2)
                        }
                        .clipShape(ConcentricRectangle())
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                }

                Section {
                    Toggle(isOn: $enabled) {
                        Text("Double-Tap to React")
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(theme.list.primaryText)
                    }
                    .tint(theme.list.switchOn)

                    Button {
                        pickingEmoji = true
                    } label: {
                        SettingsValueRow(title: "Reaction", value: emoji)
                            .opacity(enabled ? 1 : 0.45)
                            .contentShape(Rectangle())
                    }
                    .disabled(!enabled)
                } footer: {
                    Text("Double-tap a message to send this reaction")
                        .font(DiguesTypography.listSectionFooter)
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Quick Reaction")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            previewActions.react = { _, next in
                setReacted(next != nil)
            }
        }
        .onChange(of: enabled) { _, isOn in
            if !isOn { setReacted(false) }
        }
        .sheet(isPresented: $pickingEmoji) {
            ReactionPanel(
                top: ReactionUsage.top(),
                isOwn: { MessageMenuReactions.normalized($0) == MessageMenuReactions.normalized(emoji) }
            ) { chosen in
                storedEmoji = chosen
                setReacted(false)
                pickingEmoji = false
            }
            .padding(.top, 12)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private var previewCard: some View {
        let activeMessage = Self.sampleMessage(reaction: reacted ? emoji : nil)
        let sizedMessage = Self.sampleMessage(reaction: emoji)
        return ZStack(alignment: .topLeading) {
            // Reserve the reacted height so toggling the reaction never resizes the list row.
            if let sizedMessage {
                MessageRow(
                    message: sizedMessage,
                    position: .standalone,
                    showsName: false,
                    showsAvatar: false,
                    containerWidth: previewWidth
                )
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityHidden(true)
            }
            if let activeMessage {
                MessageRow(
                    message: activeMessage,
                    position: .standalone,
                    showsName: false,
                    showsAvatar: false,
                    containerWidth: previewWidth
                )
            }
        }
        .environment(\.chatActions, previewActions)
        .messageAppearance(MessageAppearanceStore.shared.appearance)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            guard enabled else { return }
            let next = !reacted
            if next { DiguesHaptics.tap() } else { DiguesHaptics.impact(.soft) }
            setReacted(next)
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width in
            if width > 0 { previewWidth = width }
        }
        .background { ChatWallpaperView() }
        .clipped()
        .modifier(PreviewReactionAccessibilityAction(enabled: enabled, reacted: reacted) { setReacted(!reacted) })
    }

    private func setReacted(_ value: Bool) {
        guard reacted != value else { return }
        if reduceMotion {
            reacted = value
        } else {
            withAnimation(.snappy(duration: 0.24)) { reacted = value }
        }
    }

    private static let sampleTimestamp: Int64 = Int64(
        (Calendar.current.date(bySettingHour: 9, minute: 20, second: 0, of: .now) ?? .now).timeIntervalSince1970
    )

    private static func sampleMessage(reaction: String?) -> ChatMessage? {
        var row: [String: Any] = [
            "id": 1, "chatId": 0, "fromId": 2, "state": 16, "viewType": "Text",
            "text": String(localized: "Do you know what time it is?"),
            "timestamp": sampleTimestamp, "sortTimestamp": sampleTimestamp,
            "receivedTimestamp": sampleTimestamp,
            "sender": ["id": 2, "displayName": "", "address": "", "color": "#000000"],
            "dimensionsWidth": 0, "dimensionsHeight": 0, "isInfo": false,
            "systemMessageType": "Unknown",
        ]
        if let reaction {
            row["reactions"] = [
                "reactions": [
                    ["emoji": reaction, "emojiFromSelf": true, "count": 1, "isFromSelf": true]
                ]
            ]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: row) else { return nil }
        return try? JSONDecoder().decode(ChatMessage.self, from: data)
    }
}

/// Only exposes the VoiceOver double-tap preview action while Quick Reaction is enabled.
private struct PreviewReactionAccessibilityAction: ViewModifier {
    let enabled: Bool
    let reacted: Bool
    let toggle: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.accessibilityAction(named: Text(reacted ? "Remove reaction" : "Quick Reaction"), toggle)
        } else {
            content
        }
    }
}
