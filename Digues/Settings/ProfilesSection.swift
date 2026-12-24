import SwiftUI

/// Settings → Profiles: every configured profile in core's order, from two profiles on. Tapping one switches to it.
struct ProfilesSection: View {
    let accountId: Int
    /// Asked by a swipe; the screen confirms it.
    let remove: (Profile) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme
    @State private var showingReorder = false

    var body: some View {
        let profiles = model.profiles.profiles
        if profiles.count > 1 {
            Section {
                ForEach(profiles) { profile in
                    Button {
                        model.selectProfile(profile.id)
                    } label: {
                        ProfileRow(profile: profile, isActive: profile.id == accountId)
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button("Remove", systemImage: "trash", role: .destructive) { remove(profile) }
                    }
                }
                .onMove { source, destination in
                    model.profiles.reorder(fromOffsets: source, toOffset: destination)
                }
                Button {
                    model.addProfile = AddProfileRequest()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .medium))
                            .frame(
                                width: DiguesMetrics.Settings.profileRowAvatarSize,
                                height: DiguesMetrics.Settings.profileRowAvatarSize
                            )
                            .background(theme.accent.opacity(0.12), in: Circle())
                        Text("Add Profile").font(DiguesTypography.listRowTitle)
                            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    }
                    .foregroundStyle(theme.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } header: {
                HStack {
                    Text("Profiles")
                    Spacer()
                    Button("Reorder") { showingReorder = true }
                        .font(DiguesTypography.listSectionFooter)
                        .foregroundStyle(theme.accent)
                        .textCase(nil)
                }
            }
            .sheet(isPresented: $showingReorder) {
                ReorderProfilesSheet(accountId: accountId)
            }
            .alert(
                "Couldn't Reorder Profiles",
                isPresented: Binding(
                    get: { !showingReorder && model.profiles.reorderError != nil },
                    set: { if !$0 { model.profiles.reorderError = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.profiles.reorderError ?? "")
            }
        }
    }
}

/// Dedicated sheet with permanent reorder handles so Settings' own edit mode isn't disturbed.
private struct ReorderProfilesSheet: View {
    let accountId: Int
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section {
                        ForEach(model.profiles.profiles) { profile in
                            ProfileRow(profile: profile, isActive: profile.id == accountId)
                                .deleteDisabled(true)
                        }
                        .onMove { source, destination in
                            model.profiles.reorder(fromOffsets: source, toOffset: destination)
                        }
                    }
                }
                .listRowBackground(theme.list.blockCardBackground)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(theme.list.blocksBackground)
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder Profiles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert(
                "Couldn't Reorder Profiles",
                isPresented: Binding(
                    get: { model.profiles.reorderError != nil },
                    set: { if !$0 { model.profiles.reorderError = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.profiles.reorderError ?? "")
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// One profile: avatar, name over address, and a checkmark on the active one or the unread count of another.
private struct ProfileRow: View {
    let profile: Profile
    let isActive: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(
                id: profile.id, name: profile.name, coreColor: profile.color,
                image: profile.avatarPath.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 120) },
                size: DiguesMetrics.Settings.profileRowAvatarSize
            )
            .accessibilityHidden(true)  // the name follows
            VStack(alignment: .leading, spacing: 1) {
                Text(profile.name).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                if let address = profile.secondaryAddress {
                    Text(address).font(DiguesTypography.listSectionFooter).foregroundStyle(theme.list.secondaryText)
                }
            }
            .lineLimit(dynamicTypeSize > .large ? nil : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The avatar's initial is the row's first text; the separator starts at the name instead.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            if isActive {
                Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(theme.accent)
                    .accessibilityHidden(true)
            } else {
                UnreadBadgeView(count: profile.unread)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}
