import Chatmail
import SwiftUI

struct PeerInfoEditButton: View {
    let client: any CoreClient
    let accountId: Int
    let peer: PeerContact
    let onSave: () -> Void
    @State private var editing = false

    var body: some View {
        Button("Edit") { editing = true }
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
