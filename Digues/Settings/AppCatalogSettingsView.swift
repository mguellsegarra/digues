import Chatmail
import SwiftUI

/// Settings → Personalization → Attachment Bar → App Catalog: where the App tab's catalogue comes from.
struct AppCatalogSettingsView: View {
    let client: RPCClient
    let accountId: Int

    @Environment(\.diguesTheme) private var theme
    @State private var catalogue = AppCatalogue.shared
    /// Shows the address section before a custom address is saved.
    @State private var editingCustom = false
    @State private var address = AppCatalogue.shared.customAddress?.absoluteString ?? ""
    @State private var checking: Task<Void, Never>?
    @State private var error: LocalizedStringKey?

    var body: some View {
        List {
            Group {
                Section {
                    row(.digues, title: "Digues", detail: Text("Default catalog at apps.digues.me"))
                    row(.store, title: "xdc store", detail: Text("Community catalog at experintellia.github.io"))
                    row(
                        .custom, title: "Custom",
                        detail: catalogue.customAddress?.host().map { Text(verbatim: $0) } ?? Text("Use your own web address"))
                } footer: {
                    Text("Used in the App tab when attaching a chat app")
                }
                if editingCustom || catalogue.source == .custom {
                    Section {
                        HStack {
                            TextField("Address", text: $address, prompt: Text(verbatim: "https://apps.example.org"))
                                .font(DiguesTypography.listRowTitle)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .submitLabel(.done)
                                .onSubmit(apply)
                                .disabled(checking != nil)
                            if checking != nil {
                                ProgressView()
                            } else {
                                Button("Apply", action: apply)
                                    .font(DiguesTypography.listRowTitle)
                                    .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                        }
                    } header: {
                        Text("Address")
                    } footer: {
                        if let error { Text(error).foregroundStyle(theme.list.destructive) }
                    }
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("App Catalog")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { checking?.cancel() }
    }

    private func row(_ source: AppCatalogue.Source, title: LocalizedStringKey, detail: Text) -> some View {
        let selected = source == catalogue.source
        return Button {
            checking?.cancel()
            checking = nil
            error = nil
            if source == .custom {
                // A custom catalogue is only used once its address has been checked.
                if catalogue.customAddress != nil { catalogue.use(.custom) } else { editingCustom = true }
            } else {
                editingCustom = false
                if !selected { catalogue.use(source) }
            }
        } label: {
            HStack {
                SettingsRowText(title: Text(title), detail: detail)
                Spacer()
                // Always laid out, so choosing another row moves nothing.
                Image(systemName: "checkmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func apply() {
        guard checking == nil else { return }
        error = nil
        guard let base = AppCatalogue.address(from: address) else {
            error = "Enter a valid address starting with https://"
            return
        }
        let client = client
        let accountId = accountId
        checking = Task {
            let failure = await AppCatalogue.check(base) { url, maxBytes in
                try await ChatStore.fetch(url.absoluteString, account: accountId, client: client, maxBytes: maxBytes)
            }
            guard !Task.isCancelled else { return }
            switch failure {
            case nil:
                address = base.absoluteString
                catalogue.use(.custom, address: base)
            case .unreachable: error = "Couldn't reach this address. Check it and try again."
            case .notACatalogue: error = "No app catalog was found at this address."
            }
            checking = nil
        }
    }
}
