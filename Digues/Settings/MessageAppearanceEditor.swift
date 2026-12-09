import Chatmail
import SwiftUI

/// Settings → Appearance → Text Size or Message Corners: a sample chat over the wallpaper, one slider, and
/// Cancel / Set. Nothing is saved until Set. Push it with `TabRouter`.
struct MessageAppearanceEditor: View {
    enum Kind { case textSize, corners }

    let kind: Kind
    private let store: MessageAppearanceStore
    @State private var draft: MessageAppearance
    @Environment(\.diguesTheme) private var theme
    @Environment(\.dynamicTypeSize) private var systemTextSize
    @Environment(\.tabRouter) private var router

    init(kind: Kind, store: MessageAppearanceStore = .shared) {
        self.kind = kind
        self.store = store
        _draft = State(initialValue: store.appearance)
    }

    var body: some View {
        AppearanceConversation()
            .messageAppearance(draft)
            .safeAreaInset(edge: .bottom, spacing: 0) { controls }
            .background { ChatWallpaperView().ignoresSafeArea() }
            .navigationTitle(kind == .textSize ? Text("Text Size") : Text("Message Corners"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden()
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 12) {
            VStack(spacing: 0) {
                switch kind {
                case .textSize: textSizeControls
                case .corners: cornerSlider
                }
            }
            .tint(theme.list.switchOn)
            .padding(.horizontal, 16)
            .background(
                theme.list.blockCardBackground,
                in: RoundedRectangle(cornerRadius: DiguesMetrics.Appearance.controlsRadius, style: .continuous)
            )
            .padding(.horizontal, DiguesMetrics.List.insetGroupedMargin)

            // Further in than the card: the buttons sit in the screen's rounded corners.
            HStack(spacing: 24) {
                button(Text("Cancel")) {}
                button(Text("Set", comment: "Button that saves the chosen text size or message corners")) { save() }
            }
            .padding(.horizontal, 32)
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder private var textSizeControls: some View {
        Toggle(
            "Use System Text Size",
            isOn: Binding {
                draft.textSize == nil
            } set: { follows in
                draft.textSize = follows ? nil : shownTextSize
            }
            .animation()
        )
        .font(DiguesTypography.listRowTitle)
        .foregroundStyle(theme.list.primaryText)
        .frame(minHeight: 52)
        if draft.textSize != nil {
            DiguesHairline()
            textSizeSlider
        }
    }

    private var textSizeSlider: some View {
        HStack(spacing: 12) {
            Text(verbatim: "A").font(DiguesTypography.sizeSliderSmall).accessibilityHidden(true)
            Slider(
                value: Binding {
                    Double(MessageAppearance.textSizes.firstIndex(of: shownTextSize) ?? 0)
                } set: {
                    draft.textSize = MessageAppearance.textSizes[Int($0.rounded())]
                },
                in: 0...Double(MessageAppearance.textSizes.count - 1), step: 1
            ) {
                Text("Text Size")
            }
            .accessibilityValue(MessageAppearance.points(shownTextSize))
            Text(verbatim: "A").font(DiguesTypography.sizeSliderLarge).accessibilityHidden(true)
        }
        .foregroundStyle(theme.list.secondaryText)
        .frame(minHeight: 56)
    }

    private var cornerSlider: some View {
        Slider(value: $draft.cornerRadius, in: MessageAppearance.cornerRadii, step: MessageAppearance.cornerStep) {
            Text("Message Corners")
        }
        .accessibilityValue(Int(draft.cornerRadius).formatted())
        .frame(minHeight: 56)
    }

    /// The slider's position: the picked size, or the system's, held to the slider's range.
    private var shownTextSize: DynamicTypeSize {
        draft.textSize ?? min(systemTextSize, MessageAppearance.textSizes.last ?? .xxxLarge)
    }

    /// Both buttons leave the screen; `action` runs first.
    private func button(_ title: Text, action: @escaping () -> Void) -> some View {
        Button {
            action()
            router?.pop()
        } label: {
            title
                .font(DiguesTypography.primaryButton)
                .foregroundStyle(theme.list.primaryText)
                .frame(maxWidth: .infinity, minHeight: DiguesMetrics.Onboarding.primaryButtonHeight)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .diguesGlassPill(interactive: true)
    }

    /// Writes only the value this screen edits.
    private func save() {
        switch kind {
        case .textSize: store.appearance.textSize = draft.textSize
        case .corners: store.appearance.cornerRadius = draft.cornerRadius
        }
    }

}

struct AppearanceConversation: View {
    private static let items = MessageAppearanceEditor.sampleItems()

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Self.items) { item in
                        HistoryRow(item: item, width: geometry.size.width)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                // A picture of a chat: nothing in it plays or opens, but it still scrolls when it outgrows the screen.
                .allowsHitTesting(false)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .bottom)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Chat preview")
            }
            .defaultScrollAnchor(.bottom)
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

extension MessageAppearanceEditor {
    // MARK: Sample chat

    /// A made-up conversation for the real history rows, so the preview is what a chat will look like.
    static func sampleItems(now: Date = .now) -> [HistoryItem] {
        let time = Int64((Calendar.current.date(bySettingHour: 19, minute: 20, second: 0, of: now) ?? now).timeIntervalSince1970)
        let voice = URL(fileURLWithPath: "/appearance-preview-voice")
        VoiceWaveforms.seed(
            VoiceEnvelope(peaks: (0..<128).map { 0.2 + 0.8 * abs(sin(Float($0) * 0.7) * cos(Float($0) * 0.13)) }, duration: 23),
            for: voice)
        let question = String(localized: "Does he want me to turn from the right or turn from the left? 🤔")
        let rows: [[String: Any]] = [
            ["fromId": 1, "state": 28, "viewType": "Text", "text": question],
            ["fromId": 2, "state": 16, "viewType": "Voice", "text": "", "file": voice.path, "duration": 23_000],
            [
                "fromId": 2, "state": 16, "viewType": "Text", "text": String(localized: "Right side. And, uh, with intensity."),
                "quote": ["kind": "WithMessage", "text": question, "authorDisplayName": String(localized: "You")],
            ],
            [
                "fromId": 1, "state": 28, "viewType": "Text",
                "text": String(localized: "Is that everything? It seemed like he said quite a bit more than that. 😯"),
            ],
        ]
        // The core model has no public memberwise init; decoding keeps the rows in its exact shape.
        let messages = rows.enumerated().compactMap { index, row -> ChatMessage? in
            let common: [String: Any] = [
                "id": index + 1, "chatId": 0, "timestamp": time, "sortTimestamp": time, "receivedTimestamp": time,
                "sender": ["id": row["fromId"] ?? 0, "displayName": "", "address": "", "color": "#000000"],
                "dimensionsWidth": 0, "dimensionsHeight": 0, "isInfo": false, "systemMessageType": "Unknown",
            ]
            let json = row.merging(common) { own, _ in own }
            return try? JSONDecoder().decode(ChatMessage.self, from: JSONSerialization.data(withJSONObject: json))
        }
        return HistoryItem.build(messages, isGroup: false)
    }
}

extension DiguesTypography {
    /// The letters at the ends of the text size slider; they show the range, so they never scale.
    static let sizeSliderSmall: Font = .system(size: 13)
    static let sizeSliderLarge: Font = .system(size: 23)
}
