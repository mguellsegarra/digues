import Chatmail
import SwiftUI

/// Modal sheet for creating or editing a chat folder: name, included/excluded chats & categories, and tag color.
struct ChatFolderEditorSheet: View {
    let folderStore: ChatFolderStore
    let chatListStore: ChatListStore
    let editing: ChatFolder?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme
    @State private var draft: ChatFolder
    @State private var expandedIncluded = false
    @State private var expandedExcluded = false
    @State private var pickerMode: PickerMode?

    private enum PickerMode: Identifiable {
        case include
        case exclude

        var id: String {
            switch self {
            case .include: "include"
            case .exclude: "exclude"
            }
        }
    }

    init(folderStore: ChatFolderStore, chatListStore: ChatListStore, editing: ChatFolder?) {
        self.folderStore = folderStore
        self.chatListStore = chatListStore
        self.editing = editing
        _draft = State(initialValue: editing ?? ChatFolder(title: ""))
    }

    private var allChats: [ChatListItem] {
        chatListStore.allChatsIncludingArchived
    }

    private var includedChats: [ChatListItem] {
        allChats.filter { chat in
            draft.includedChatIds.contains(chat.id) || draft.includedChatKeys.contains(chat.folderSyncKey)
        }
    }

    private var excludedChats: [ChatListItem] {
        allChats.filter { chat in
            draft.excludedChatIds.contains(chat.id) || draft.excludedChatKeys.contains(chat.folderSyncKey)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    if editing == nil {
                        newFolderHeader
                    }
                    nameSection
                    includedSection
                    excludedSection
                    colorSection
                    if let editing {
                        Section {
                            Button("Delete Folder", role: .destructive) {
                                folderStore.delete(editing.id)
                                dismiss()
                            }
                        }
                    }
                }
                .listRowBackground(theme.list.blockCardBackground)
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background(theme.list.blocksBackground)
            .navigationTitle(editing == nil ? "New Folder" : "Edit Folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .navigationDestination(item: $pickerMode) { mode in
                switch mode {
                case .include:
                    ChatFolderChatPickerView(
                        mode: .include,
                        allChats: allChats,
                        draft: $draft
                    )
                case .exclude:
                    ChatFolderChatPickerView(
                        mode: .exclude,
                        allChats: allChats,
                        draft: $draft
                    )
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
            }
            .accessibilityLabel("Cancel")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                save()
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(draft.isValid ? .white : theme.list.secondaryText)
                    .frame(width: 34, height: 34)
                    .background(
                        draft.isValid ? theme.accentFill : theme.list.secondaryText.opacity(0.22),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .disabled(!draft.isValid)
            .accessibilityLabel("Save")
        }
    }

    private func save() {
        var cleaned = draft
        cleaned.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.isValid else { return }
        if editing != nil {
            folderStore.update(cleaned)
        } else {
            folderStore.create(cleaned)
        }
        dismiss()
    }

    // MARK: Sections

    private var newFolderHeader: some View {
        Section {
            ZStack {
                Image(systemName: "folder.fill")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 72, height: 60)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color(hex: 0xA8B0BA), Color(hex: 0x6F7782)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
        }
    }

    private var nameSection: some View {
        Section {
            TextField("Folder Name", text: $draft.title)
                .font(DiguesTypography.listRowTitle)
                .submitLabel(.done)
        } header: {
            Text("Folder Name")
        }
    }

    private var includedSection: some View {
        let categories = ChatFolderIncludeCategory.allCases.filter { draft.includeCategories.contains($0) }
        let chats = includedChats
        let total = categories.count + chats.count
        let limit = expandedIncluded ? total : 5
        let visibleCategories = Array(categories.prefix(limit))
        let remainingForChats = max(0, limit - visibleCategories.count)
        let visibleChats = Array(chats.prefix(remainingForChats))
        let hiddenCount = max(0, total - visibleCategories.count - visibleChats.count)

        return Section {
            Button {
                pickerMode = .include
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(theme.accent)
                        .frame(width: DiguesMetrics.List.settingsIconSize)
                    Text("Add Chats")
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.accent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            ForEach(visibleCategories) { category in
                HStack(spacing: 12) {
                    SettingsIconBadge(systemName: category.systemImage, background: Color(hex: category.badgeHex))
                    Text(category.title)
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.list.primaryText)
                }
                .swipeActions(edge: .trailing) {
                    Button("Remove", role: .destructive) {
                        withAnimation(DiguesMotion.standardSpring) {
                            _ = draft.includeCategories.remove(category)
                        }
                    }
                }
            }

            ForEach(visibleChats) { chat in
                HStack(spacing: 12) {
                    ChatListAvatar(item: chat, size: DiguesMetrics.List.settingsIconSize)
                    Text(chat.displayName)
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.list.primaryText)
                        .lineLimit(1)
                }
                .swipeActions(edge: .trailing) {
                    Button("Remove", role: .destructive) {
                        withAnimation(DiguesMotion.standardSpring) {
                            draft.includedChatIds.removeAll { $0 == chat.id }
                            draft.includedChatKeys.removeAll { $0 == chat.folderSyncKey }
                        }
                    }
                }
            }

            if hiddenCount > 0 {
                Button {
                    withAnimation(DiguesMotion.standardSpring) { expandedIncluded = true }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(theme.accent)
                            .frame(width: DiguesMetrics.List.settingsIconSize)
                        Text("Show \(hiddenCount) More Chats")
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(theme.accent)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("Included Chats")
        } footer: {
            Text("Choose chats or types of chats that will appear in this folder.")
        }
    }

    private var excludedSection: some View {
        let categories = ChatFolderExcludeCategory.allCases.filter { draft.excludeCategories.contains($0) }
        let chats = excludedChats
        let total = categories.count + chats.count
        let limit = expandedExcluded ? total : 5
        let visibleCategories = Array(categories.prefix(limit))
        let remainingForChats = max(0, limit - visibleCategories.count)
        let visibleChats = Array(chats.prefix(remainingForChats))
        let hiddenCount = max(0, total - visibleCategories.count - visibleChats.count)

        return Section {
            Button {
                pickerMode = .exclude
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(theme.accent)
                        .frame(width: DiguesMetrics.List.settingsIconSize)
                    Text("Add Chats to Exclude")
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.accent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            ForEach(visibleCategories) { category in
                HStack(spacing: 12) {
                    SettingsIconBadge(systemName: category.systemImage, background: Color(hex: category.badgeHex))
                    Text(category.title)
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.list.primaryText)
                }
                .swipeActions(edge: .trailing) {
                    Button("Remove", role: .destructive) {
                        withAnimation(DiguesMotion.standardSpring) {
                            _ = draft.excludeCategories.remove(category)
                        }
                    }
                }
            }

            ForEach(visibleChats) { chat in
                HStack(spacing: 12) {
                    ChatListAvatar(item: chat, size: DiguesMetrics.List.settingsIconSize)
                    Text(chat.displayName)
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.list.primaryText)
                        .lineLimit(1)
                }
                .swipeActions(edge: .trailing) {
                    Button("Remove", role: .destructive) {
                        withAnimation(DiguesMotion.standardSpring) {
                            draft.excludedChatIds.removeAll { $0 == chat.id }
                            draft.excludedChatKeys.removeAll { $0 == chat.folderSyncKey }
                        }
                    }
                }
            }

            if hiddenCount > 0 {
                Button {
                    withAnimation(DiguesMotion.standardSpring) { expandedExcluded = true }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(theme.accent)
                            .frame(width: DiguesMetrics.List.settingsIconSize)
                        Text("Show \(hiddenCount) More Chats")
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(theme.accent)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("Excluded Chats")
        } footer: {
            Text("Choose chats or types of chats that will not appear in this folder.")
        }
    }

    private var colorSection: some View {
        Section {
            HStack(spacing: 0) {
                ForEach(ChatFolderColor.allCases) { color in
                    colorSwatch(color)
                    Spacer(minLength: 4)
                }
                noTagSwatch
            }
            .padding(.vertical, 6)
        } header: {
            HStack(spacing: 8) {
                Text("Folder Color")
                if let color = draft.color {
                    let previewLabel =
                        draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? String(localized: "Tag")
                        : draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    Text(previewLabel.uppercased())
                        .font(DiguesFont(size: 11, weight: .semibold))
                        .foregroundStyle(color.color(isDark: theme.isDark))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            color.tagBackground(isDark: theme.isDark),
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                } else {
                    Spacer()
                    Text("No Tag")
                        .font(DiguesTypography.listSectionHeader)
                        .foregroundStyle(theme.list.secondaryText)
                }
            }
            .animation(DiguesMotion.standardSpring, value: draft.color)
        }
    }

    private func colorSwatch(_ color: ChatFolderColor) -> some View {
        let selected = draft.color == color
        let resolved = color.color(isDark: theme.isDark)
        return Button {
            DiguesHaptics.tap()
            withAnimation(DiguesMotion.standardSpring) { draft.color = color }
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(selected ? resolved : .clear, lineWidth: 2)
                    .frame(width: 34, height: 34)
                Circle()
                    .fill(resolved)
                    .frame(width: selected ? 26 : 30, height: selected ? 26 : 30)
            }
            .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(color.accessibilityName)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var noTagSwatch: some View {
        let selected = draft.color == nil
        return Button {
            DiguesHaptics.tap()
            withAnimation(DiguesMotion.standardSpring) { draft.color = nil }
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(selected ? theme.list.secondaryText : .clear, lineWidth: 2)
                    .frame(width: 34, height: 34)
                Circle()
                    .fill(theme.list.secondaryText.opacity(0.25))
                    .frame(width: selected ? 26 : 30, height: selected ? 26 : 30)
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(theme.list.primaryText.opacity(0.85))
            }
            .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("No Tag")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Picker for selecting included or excluded chat types and individual chats for a folder.
private struct ChatFolderChatPickerView: View {
    enum Mode {
        case include
        case exclude
    }

    let mode: Mode
    let allChats: [ChatListItem]
    @Binding var draft: ChatFolder

    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme
    @State private var query = ""

    private var filteredChats: [ChatListItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return allChats }
        return allChats.filter { $0.displayName.localizedStandardContains(trimmed) }
    }

    var body: some View {
        List {
            Group {
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section("Chat Types") {
                        switch mode {
                        case .include:
                            ForEach(ChatFolderIncludeCategory.allCases) { category in
                                let selected = draft.includeCategories.contains(category)
                                Button {
                                    DiguesHaptics.tap()
                                    if selected {
                                        draft.includeCategories.remove(category)
                                    } else {
                                        draft.includeCategories.insert(category)
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        SettingsIconBadge(
                                            systemName: category.systemImage, background: Color(hex: category.badgeHex))
                                        Text(category.title)
                                            .font(DiguesTypography.listRowTitle)
                                            .foregroundStyle(theme.list.primaryText)
                                        Spacer()
                                        selectionCircle(selected: selected)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        case .exclude:
                            ForEach(ChatFolderExcludeCategory.allCases) { category in
                                let selected = draft.excludeCategories.contains(category)
                                Button {
                                    DiguesHaptics.tap()
                                    if selected {
                                        draft.excludeCategories.remove(category)
                                    } else {
                                        draft.excludeCategories.insert(category)
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        SettingsIconBadge(
                                            systemName: category.systemImage, background: Color(hex: category.badgeHex))
                                        Text(category.title)
                                            .font(DiguesTypography.listRowTitle)
                                            .foregroundStyle(theme.list.primaryText)
                                        Spacer()
                                        selectionCircle(selected: selected)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                Section("Chats") {
                    ForEach(filteredChats) { chat in
                        let selected = isChatSelected(chat)
                        Button {
                            DiguesHaptics.tap()
                            toggleChat(chat)
                        } label: {
                            HStack(spacing: 12) {
                                ChatListAvatar(item: chat, size: 40)
                                Text(chat.displayName)
                                    .font(DiguesTypography.listRowTitle)
                                    .foregroundStyle(theme.list.primaryText)
                                    .lineLimit(1)
                                Spacer()
                                selectionCircle(selected: selected)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .searchable(text: $query, prompt: Text("Search"))
        .navigationTitle(mode == .include ? "Included Chats" : "Excluded Chats")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
                    .fontWeight(.semibold)
            }
        }
    }

    private func isChatSelected(_ chat: ChatListItem) -> Bool {
        switch mode {
        case .include:
            draft.includedChatIds.contains(chat.id) || draft.includedChatKeys.contains(chat.folderSyncKey)
        case .exclude:
            draft.excludedChatIds.contains(chat.id) || draft.excludedChatKeys.contains(chat.folderSyncKey)
        }
    }

    private func toggleChat(_ chat: ChatListItem) {
        let key = chat.folderSyncKey
        switch mode {
        case .include:
            if isChatSelected(chat) {
                draft.includedChatIds.removeAll { $0 == chat.id }
                draft.includedChatKeys.removeAll { $0 == key }
            } else {
                draft.include(chat)
            }
        case .exclude:
            if isChatSelected(chat) {
                draft.excludedChatIds.removeAll { $0 == chat.id }
                draft.excludedChatKeys.removeAll { $0 == key }
            } else {
                draft.includedChatIds.removeAll { $0 == chat.id }
                draft.includedChatKeys.removeAll { $0 == key }
                if !draft.excludedChatIds.contains(chat.id) { draft.excludedChatIds.append(chat.id) }
                if !draft.excludedChatKeys.contains(key) { draft.excludedChatKeys.append(key) }
            }
        }
    }

    private func selectionCircle(selected: Bool) -> some View {
        ZStack {
            Circle()
                .strokeBorder(selected ? theme.accent : theme.list.secondaryText.opacity(0.4), lineWidth: 1.5)
                .frame(width: 24, height: 24)
            if selected {
                Circle()
                    .fill(theme.accentFill)
                    .frame(width: 24, height: 24)
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .animation(DiguesMotion.standardSpring, value: selected)
    }
}
