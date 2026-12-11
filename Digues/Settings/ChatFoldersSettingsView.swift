import SwiftUI

/// Settings -> Chat Folders: manage folders, reorder (including All Chats), add recommended presets,
/// toggle folder tags in the chat list, and opt into iCloud Drive synchronization.
struct ChatFoldersSettingsView: View {
    let folderStore: ChatFolderStore
    let chatListStore: ChatListStore
    var startEditing = false

    @Environment(\.diguesTheme) private var theme
    @State private var editMode = EditMode.inactive
    @State private var editorTarget: EditorTarget?

    private enum EditorTarget: Identifiable {
        case create
        case edit(ChatFolder)

        var id: String {
            switch self {
            case .create: "create"
            case .edit(let folder): folder.id.uuidString
            }
        }
    }

    var body: some View {
        List {
            headerSection
            foldersSection
            if !folderStore.availableRecommended.isEmpty {
                recommendedSection
            }
            tagsSection
            iCloudSection
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .environment(\.editMode, $editMode)
        .navigationTitle("Folders")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .onAppear {
            if startEditing, folderStore.hasFolders {
                editMode = .active
            }
        }
        .onChange(of: folderStore.hasFolders) { _, hasFolders in
            if !hasFolders, editMode.isEditing {
                withAnimation(DiguesMotion.settingsEdit) { editMode = .inactive }
            }
        }
        .sheet(item: $editorTarget) { target in
            switch target {
            case .create:
                ChatFolderEditorSheet(folderStore: folderStore, chatListStore: chatListStore, editing: nil)
            case .edit(let folder):
                ChatFolderEditorSheet(folderStore: folderStore, chatListStore: chatListStore, editing: folder)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if editMode.isEditing {
                Button {
                    withAnimation(DiguesMotion.settingsEdit) { editMode = .inactive }
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(theme.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Done")
            } else {
                Button("Edit") {
                    withAnimation(DiguesMotion.settingsEdit) { editMode = .active }
                }
                .disabled(!folderStore.hasFolders)
            }
        }
    }

    // MARK: Sections

    private var headerSection: some View {
        Section {
            VStack(spacing: 12) {
                Image("FoldersHeader")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 82)
                    .accessibilityHidden(true)
                Text("Create folders for different groups of chats and quickly switch between them.")
                    .font(DiguesTypography.listSectionFooter)
                    .foregroundStyle(theme.list.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
            .padding(.bottom, 6)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
        }
    }

    private var foldersSection: some View {
        Section {
            Button {
                editorTarget = .create
            } label: {
                Text("Create a Folder")
                    .font(DiguesTypography.listRowTitle)
                    .foregroundStyle(theme.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .deleteDisabled(true)
            .moveDisabled(true)

            ForEach(folderStore.orderedTabs) { tab in
                folderRow(for: tab)
            }
            .onMove { source, destination in
                folderStore.moveTabs(fromOffsets: source, toOffset: destination)
            }
            .onDelete { offsets in
                let tabs = folderStore.orderedTabs
                for index in offsets {
                    if case .folder(let id) = tabs[index] {
                        folderStore.delete(id)
                    }
                }
            }
        } header: {
            Text("Folders")
        } footer: {
            Text("Tap 'Edit' to change the order or delete folders.")
        }
    }

    @ViewBuilder
    private func folderRow(for tab: ChatFolderTabId) -> some View {
        switch tab {
        case .allChats:
            Text("All Chats")
                .font(DiguesTypography.listRowTitle)
                .foregroundStyle(theme.list.primaryText)
                .deleteDisabled(true)
        case .folder(let id):
            if let folder = folderStore.folder(id: id) {
                Button {
                    guard !editMode.isEditing else { return }
                    editorTarget = .edit(folder)
                } label: {
                    HStack(spacing: 10) {
                        Text(folder.title)
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(theme.list.primaryText)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if let color = folder.color {
                            Circle()
                                .fill(color.color(isDark: theme.isDark))
                                .frame(width: 20, height: 20)
                                .accessibilityHidden(true)
                        }
                        if !editMode.isEditing {
                            Image(systemName: "chevron.forward")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var recommendedSection: some View {
        Section {
            ForEach(folderStore.availableRecommended) { preset in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preset.title)
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(theme.list.primaryText)
                        Text(preset.subtitle)
                            .font(DiguesTypography.contactSubtitle)
                            .foregroundStyle(theme.list.secondaryText)
                    }
                    Spacer(minLength: 8)
                    Button {
                        DiguesHaptics.impact(.light)
                        withAnimation(DiguesMotion.standardSpring) {
                            folderStore.addRecommended(preset)
                        }
                    } label: {
                        Text("ADD")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(height: 28)
                            .background(theme.accent, in: Capsule())
                    }
                    .buttonStyle(.pressDim)
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("Recommended Folders")
        }
    }

    private var tagsSection: some View {
        Section {
            Toggle(isOn: Bindable(folderStore).showFolderTags) {
                Text("Show Folder Tags")
                    .font(DiguesTypography.listRowTitle)
                    .foregroundStyle(theme.list.primaryText)
            }
            .tint(theme.list.switchOn)
        } footer: {
            Text("Display folder names for each chat in the chat list.")
        }
    }

    private var iCloudSection: some View {
        Section {
            Toggle(isOn: Bindable(folderStore).syncWithICloud) {
                Text("Sync with iCloud Drive")
                    .font(DiguesTypography.listRowTitle)
                    .foregroundStyle(theme.list.primaryText)
            }
            .tint(theme.list.switchOn)
        } header: {
            Text("iCloud Sync")
        } footer: {
            Text(iCloudFooterText)
        }
    }

    private var iCloudFooterText: String {
        switch folderStore.cloudStatus {
        case .off:
            String(localized: "Optionally save your folders in iCloud Drive to keep them in sync across your devices.")
        case .syncing:
            String(localized: "Syncing folders with iCloud Drive…")
        case .synced(let date):
            if date == .distantPast {
                String(localized: "Folders are synced with iCloud Drive.")
            } else {
                String(
                    localized:
                        "Folders are saved in iCloud Drive. Last synced \(date.formatted(date: .abbreviated, time: .shortened))."
                )
            }
        case .unavailable:
            String(
                localized:
                    "iCloud Drive is unavailable on this device. Check that you're signed in to iCloud and iCloud Drive is turned on in Settings."
            )
        case .failed(let message):
            String(localized: "Couldn't sync with iCloud Drive: \(message)")
        }
    }
}
