import Chatmail
import SwiftUI

struct PeerInfoEditButton: View {
    let client: any CoreClient
    let accountId: Int
    let peer: PeerContact
    let onSave: () -> Void
    @Environment(\.diguesTheme) private var theme
    @Environment(\.modernFontFamily) private var modernFontFamily
    @State private var editing = false

    var body: some View {
        Group {
            if modernFontFamily != nil {
                Button("Edit") { editing = true }
                    .font(DiguesTypography.navButton)
                    .foregroundStyle(theme.chrome.navBarPrimaryText)
            } else {
                Button("Edit") { editing = true }
            }
        }
        .sheet(isPresented: $editing) {
            ContactNameEditor(client: client, accountId: accountId, peer: peer, onSave: onSave)
        }
    }
}

private struct ContactNameEditor: View {
    let client: any CoreClient
    let accountId: Int
    let peer: PeerContact
    let onSave: () -> Void
    @State private var name: String
    @State private var saving = false
    @State private var error: String?
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(client: any CoreClient, accountId: Int, peer: PeerContact, onSave: @escaping () -> Void) {
        self.client = client
        self.accountId = accountId
        self.peer = peer
        self.onSave = onSave
        _name = State(initialValue: peer.displayName)
    }

    private var canSave: Bool {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !saving && !value.isEmpty && value != peer.displayName
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                    .textContentType(.name)
                    .focused($focused)
                    .disabled(saving)
                    .onSubmit { if canSave { saving = true } }
            }
            .navigationTitle("Edit Contact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { saving = true }.disabled(!canSave) }
            }
            .onAppear { focused = true }
            .alert(Text("Edit Contact"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: {
                Text(verbatim: error ?? "")
            }
        }
        .interactiveDismissDisabled(saving)
        .task(id: saving) {
            guard saving else { return }
            do {
                let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
                _ = try await client.request("change_contact_name", [accountId, peer.id, value], as: CoreNull.self)
                guard !Task.isCancelled else { return }
                onSave()
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
                saving = false
            }
        }
    }
}

struct GroupEditSheet: View {
    let store: PeerInfoStore
    let chat: ChatInfo
    let onSave: () -> Void
    @State private var name: String
    @State private var description: String
    @State private var savedName: String
    @State private var savedDescription: String?
    @State private var saving = false
    @State private var error: String?
    @FocusState private var focusedField: Field?
    @Environment(\.dismiss) private var dismiss

    private enum Field { case name, description }

    init(store: PeerInfoStore, chat: ChatInfo, onSave: @escaping () -> Void) {
        self.store = store
        self.chat = chat
        self.onSave = onSave
        _name = State(initialValue: chat.name)
        _description = State(initialValue: store.description ?? "")
        _savedName = State(initialValue: chat.name)
        _savedDescription = State(initialValue: store.description)
    }

    private var title: String {
        chat.chatType == "OutBroadcast" ? String(localized: "Edit Channel") : String(localized: "Edit Group")
    }

    private var canEditDescription: Bool {
        savedDescription != nil
    }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedDescription: String { description.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var nameChanged: Bool { !trimmedName.isEmpty && trimmedName != savedName }
    private var descriptionChanged: Bool {
        guard canEditDescription, let savedDescription else { return false }
        return trimmedDescription != savedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var canSave: Bool { !saving && !trimmedName.isEmpty && (nameChanged || descriptionChanged) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .font(DiguesTypography.listRowTitle)
                        .focused($focusedField, equals: .name)
                        .disabled(saving)
                } header: {
                    Text("Name").diguesSectionHeaderStyle()
                }
                if canEditDescription {
                    Section {
                        TextField("Add a description", text: $description, axis: .vertical)
                            .font(DiguesTypography.listRowTitle)
                            .lineLimit(3...8)
                            .focused($focusedField, equals: .description)
                            .disabled(saving)
                    } header: {
                        Text("Description").diguesSectionHeaderStyle()
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { saving = true }.disabled(!canSave) }
            }
            .onAppear { focusedField = canEditDescription ? .description : .name }
            .onChange(of: store.description) { _, loaded in
                // If the sheet opened before the first read finished, seed once without clobbering edits.
                if savedDescription == nil, let loaded {
                    savedDescription = loaded
                    if description.isEmpty { description = loaded }
                }
            }
            .alert(title, isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: {
                Text(verbatim: error ?? "")
            }
        }
        .interactiveDismissDisabled(saving)
        .task(id: saving) {
            guard saving else { return }
            do {
                if nameChanged {
                    try await store.renameChat(trimmedName)
                    guard !Task.isCancelled else { return }
                    savedName = trimmedName
                    onSave()
                }
                if descriptionChanged {
                    try await store.setDescription(trimmedDescription)
                    guard !Task.isCancelled else { return }
                    savedDescription = trimmedDescription
                    onSave()
                }
                guard !Task.isCancelled else { return }
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
                saving = false
            }
        }
    }
}
