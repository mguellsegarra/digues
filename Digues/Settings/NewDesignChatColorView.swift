// Adapted from Signal-iOS (AGPL-3.0-only), see NOTICE
import SwiftUI

struct NewDesignChatColorView: View {
    let chat: String?
    let author: String

    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.diguesTheme) private var theme
    @Environment(\.tabRouter) private var router

    @State private var actionTarget: NewDesignCustomChatColor?

    private var currentSetting: NewDesignChatColorSetting {
        if let chat {
            return appearance.settings.newDesignChats?[chat]?.chatColor ?? .auto
        }
        return appearance.settings.resolvedNewDesign.chatColor
    }

    private var hasInlineCustomColor: Bool {
        if let chat {
            return appearance.settings.newDesignChats?[chat]?.inlineCustomColor != nil
        }
        return appearance.settings.resolvedNewDesign.inlineCustomColor != nil
    }

    private var autoColor: ColorOrGradientSetting {
        appearance.settings.autoNewDesignChatColor(for: chat)
    }

    private var customColors: [NewDesignCustomChatColor] {
        appearance.settings.newDesignCustomColors ?? []
    }

    private var previewTheme: DiguesTheme {
        appearance.settings.previewNewDesignChatTheme(
            isDark: colorScheme == .dark, chat: chat, photo: appearance.photo(named:))
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    var body: some View {
        List {
            Section {
                NewDesignBubblesPreview(author: author, previewTheme: previewTheme)
                    .clipShape(ConcentricRectangle())
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
            }

            Section {
                LazyVGrid(columns: columns, spacing: 20) {
                    autoCell

                    ForEach(NewDesignPaletteColor.allCases) { color in
                        builtInCell(color)
                    }

                    ForEach(customColors) { custom in
                        customCell(custom)
                    }

                    addCell
                }
                .padding(.vertical, 8)
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            }
        }
        .appearanceList(topInset: 18)
        .navigationTitle("Chat Color")
        .confirmationDialog(
            "Custom Color",
            isPresented: Binding(
                get: { actionTarget != nil },
                set: { if !$0 { actionTarget = nil } }
            ),
            titleVisibility: .hidden
        ) {
            if let target = actionTarget {
                Button("Edit") {
                    router?.push(NewDesignCustomColorView(chat: chat, author: author, editing: target))
                    actionTarget = nil
                }
                Button("Duplicate") {
                    let copy = NewDesignCustomChatColor(setting: target.setting)
                    appearance.upsertNewDesignCustomColor(copy)
                    select(.custom(copy.id))
                    actionTarget = nil
                }
                Button("Delete", role: .destructive) {
                    appearance.deleteNewDesignCustomColor(id: target.id)
                    actionTarget = nil
                }
            }
            Button("Cancel", role: .cancel) {
                actionTarget = nil
            }
        }
    }

    private var autoCell: some View {
        let isSelected = currentSetting == .auto && !hasInlineCustomColor
        return swatchContainer(isSelected: isSelected) {
            ZStack {
                ColorOrGradientSwatch(setting: autoColor, shapeMode: .circle)
                Text("Auto")
                    .font(DiguesTypography.listSectionHeaderBold)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 4)
            }
        }
        .contentShape(Circle())
        .onTapGesture {
            select(.auto)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Auto"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }

    private func builtInCell(_ palette: NewDesignPaletteColor) -> some View {
        let isSelected = currentSetting == .builtIn(palette.rawValue)
        return swatchContainer(isSelected: isSelected) {
            ColorOrGradientSwatch(setting: palette.colorSetting, shapeMode: .circle)
        }
        .contentShape(Circle())
        .onTapGesture {
            select(.builtIn(palette.rawValue))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: palette.rawValue))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }

    private func customCell(_ custom: NewDesignCustomChatColor) -> some View {
        let isSelected = currentSetting == .custom(custom.id)
        return swatchContainer(isSelected: isSelected) {
            ZStack {
                ColorOrGradientSwatch(setting: custom.setting, shapeMode: .circle)
                if isSelected {
                    Image(systemName: "pencil")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
        }
        .contentShape(Circle())
        .onTapGesture {
            if isSelected {
                actionTarget = custom
            } else {
                select(.custom(custom.id))
            }
        }
        .onLongPressGesture {
            actionTarget = custom
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Custom Color"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }

    private var addCell: some View {
        Button {
            router?.push(NewDesignCustomColorView(chat: chat, author: author, editing: nil))
        } label: {
            swatchContainer(isSelected: false) {
                ZStack {
                    Circle().fill(Color.secondary.opacity(0.16))
                    Image(systemName: "plus")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(theme.list.primaryText)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Custom Color"))
    }

    private func swatchContainer<Content: View>(isSelected: Bool, @ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(width: 56, height: 56)
            .padding(6)
            .overlay {
                if isSelected {
                    Circle()
                        .strokeBorder(theme.list.primaryText, lineWidth: 4)
                }
            }
            .frame(width: 68, height: 68)
    }

    private func select(_ setting: NewDesignChatColorSetting) {
        withAnimation(.easeInOut(duration: 0.2)) {
            if let chat {
                appearance.updateNewDesignChat(chat) {
                    $0.chatColor = setting
                    $0.inlineCustomColor = nil
                }
            } else {
                appearance.updateNewDesign {
                    $0.chatColor = setting
                    $0.inlineCustomColor = nil
                }
            }
        }
        DiguesHaptics.tap()
    }
}
