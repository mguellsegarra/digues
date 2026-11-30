import Chatmail
import PhotosUI
import SwiftUI

/// Own-profile Settings: glass QR / Edit buttons, centred 100pt avatar
/// header, inset grouped rows with 30pt icon squircles. Edit switches the same screen into edit mode in place.
struct SettingsView: View {
    let client: RPCClient
    let accountId: Int
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme
    @State private var path = NavigationPath()
    @State private var name = ""
    @State private var address = ""
    @State private var bio = ""
    @State private var avatar: UIImage?
    @State private var editing = false
    @State private var draftName = ""
    @State private var draftBio = ""
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var photo: PhotosPickerItem?
    @State private var pickingPhoto = false
    @State private var headerScrolledAway = false
    @State private var savedChatId: Int?

    private enum Route: Hashable { case inviteQR, addDevice, appearance, privacy, advanced, chat(Int) }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                header
                if editing { editSections } else { rows }
            }
            .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
            .contentMargins(.top, DiguesMetrics.Settings.listTopMargin, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .background(theme.list.blocksBackground)
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top > DiguesMetrics.Settings.titleRevealOffset
            } action: { _, scrolled in
                withAnimation(.easeInOut(duration: 0.2)) { headerScrolledAway = scrolled }
            }
            .navigationTitle("Settings") // back-button menus; the principal item draws the visible title
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .rootTabBar()
            // The tab bar hides in edit mode; otherwise it rides above the keyboard.
            .transformEnvironment(\.rootTabBar) { if editing { $0 = nil } }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .inviteQR: InviteQRView(client: client, accountId: accountId)
                case .addDevice: AddSecondDeviceView(client: client, accountId: accountId)
                case .appearance: AppearanceSettingsView()
                case .privacy: PrivacySettingsView()
                case .advanced: AdvancedSettingsView()
                case .chat(let chatId):
                    if let session = model.session { ChatScreen(session: session, accountId: accountId, chatId: chatId) }
                }
            }
            .photosPicker(isPresented: $pickingPhoto, selection: $photo, matching: .images)
            .onChange(of: photo) { _, item in
                guard let item else { return }
                Task { await setPhoto(item) }
            }
            .task { await load() }
        }
    }

    // MARK: Header

    private var header: some View {
        Section {
            VStack(spacing: 0) {
                AvatarView(id: accountId, name: name, image: avatar, size: DiguesMetrics.Settings.avatarSize)
                if editing {
                    Button("Set New Photo") { pickingPhoto = true }
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.accent)
                        .buttonStyle(.borderless)
                        .padding(.top, 14)
                } else {
                    Text(name)
                        .font(DiguesTypography.settingsName)
                        .foregroundStyle(theme.list.primaryText)
                        .lineLimit(1)
                        .padding(.top, 11)
                    Text(address)
                        .font(DiguesTypography.settingsSubtitle)
                        .foregroundStyle(theme.list.secondaryText)
                        .lineLimit(1)
                        .padding(.top, 1)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, DiguesMetrics.Settings.headerBottomPadding)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
        }
    }

    // MARK: Rows

    @ViewBuilder
    private var rows: some View {
        Section {
            Button { pickingPhoto = true } label: {
                Label {
                    Text("Set Profile Photo").foregroundStyle(theme.accent)
                } icon: {
                    Image(systemName: "camera").font(.system(size: 20)).foregroundStyle(theme.accent)
                }
            }
        }
        Section {
            if let savedChatId {
                NavigationLink(value: Route.chat(savedChatId)) {
                    SettingsRow(title: "Saved Messages", icon: "bookmark.fill", color: .blue)
                }
            }
            NavigationLink(value: Route.addDevice) {
                SettingsRow(title: "Add Second Device", icon: "laptopcomputer.and.iphone", color: .orange)
            }
        }
        Section {
            NavigationLink(value: Route.appearance) {
                SettingsRow(title: "Appearance", icon: "paintbrush.fill", color: .cyan)
            }
            NavigationLink(value: Route.privacy) {
                SettingsRow(title: "Privacy and Security", icon: "lock.fill", color: .gray)
            }
            NavigationLink(value: Route.advanced) {
                SettingsRow(title: "Advanced", icon: "gearshape.2.fill", color: .gray)
            }
        } footer: {
            Text("Digues \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                .frame(maxWidth: .infinity)
                .padding(.top, 24)
        }
    }

    @ViewBuilder
    private var editSections: some View {
        Section {
            TextField("Name", text: $draftName)
                .textContentType(.name)
                .autocorrectionDisabled()
                .submitLabel(.done)
        } footer: {
            Text("Your name is shown to the people you chat with.")
        }
        Section {
            TextField("Bio", text: $draftBio, axis: .vertical)
                .lineLimit(1...5)
        } footer: {
            Text("A few words about you. Delta Chat apps show it in your profile.")
        }
        if let saveError { Section { Text(saveError).foregroundStyle(theme.list.destructive) } }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Text(name)
                .font(DiguesTypography.navigationTitle)
                .opacity(headerScrolledAway && !editing ? 1 : 0)
        }
        if editing {
            ToolbarItem(placement: .topBarLeading) {
                Button("Cancel") { withAnimation(DiguesMotion.settingsEdit) { editing = false } }
                    .disabled(isSaving)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done", action: save)
                    .fontWeight(.semibold)
                    .disabled(draftName.trimmingCharacters(in: .whitespaces).isEmpty || isSaving)
            }
        } else {
            ToolbarItem(placement: .topBarLeading) {
                Button("QR Code", systemImage: "qrcode") { path.append(Route.inviteQR) }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") {
                    draftName = name
                    draftBio = bio
                    saveError = nil
                    withAnimation(DiguesMotion.settingsEdit) { editing = true }
                }
            }
        }
    }

    // MARK: Actions

    private func load() async {
        name = (try? await client.getConfig(accountId: accountId, key: "displayname")) ?? nil ?? ""
        bio = (try? await client.getConfig(accountId: accountId, key: "selfstatus")) ?? nil ?? ""
        address = (try? await client.listTransports(accountId: accountId))?.map(\.addr).joined(separator: ", ") ?? ""
        // DC_CONTACT_ID_SELF -> the self-talk ("Saved Messages") chat, created on first use.
        savedChatId = try? await client.request("create_chat_by_contact_id", [accountId, 1], as: Int.self)
        await loadAvatar()
    }

    private func loadAvatar() async {
        // Contact 1 is DC_CONTACT_ID_SELF; its profile image is the self avatar.
        let path = (try? await client.getContact(accountId: accountId, contactId: 1))?.profileImage
        avatar = path.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) }
    }

    private func save() {
        let newName = draftName.trimmingCharacters(in: .whitespaces)
        let newBio = draftBio.trimmingCharacters(in: .whitespacesAndNewlines)
        isSaving = true
        saveError = nil
        Task {
            defer { isSaving = false }
            do {
                try await client.batchSetConfig(accountId: accountId, config: ["displayname": newName, "selfstatus": newBio])
            } catch {
                // The editor stays open with the draft so nothing typed is lost.
                saveError = String(localized: "Couldn't save your profile: \(error.localizedDescription)")
                return
            }
            withAnimation(DiguesMotion.settingsEdit) {
                name = newName
                bio = newBio
                editing = false
            }
        }
    }

    private func setPhoto(_ item: PhotosPickerItem) async {
        photo = nil
        guard let data = try? await item.loadTransferable(type: Data.self),
              let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.9) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("selfavatar-\(UUID().uuidString).jpg")
        guard (try? jpeg.write(to: url)) != nil else { return }
        // Core copies the file into its blob dir and scales it.
        try? await client.setConfig(accountId: accountId, key: "selfavatar", value: url.path)
        try? FileManager.default.removeItem(at: url)
        await loadAvatar()
    }
}

/// One settings row: 30pt squircle icon, 17pt title, optional detail value.
struct SettingsRow: View {
    let title: String
    let icon: String
    let color: SettingsIconColor
    var detail: String?
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            Label {
                Text(title).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
            } icon: {
                SettingsIconBadge(systemName: icon, color: color)
            }
            Spacer(minLength: 8)
            if let detail {
                Text(detail).font(DiguesTypography.listRowDetail).foregroundStyle(theme.list.secondaryText)
            }
        }
        .contentShape(Rectangle())
    }
}
