import SwiftUI

/// Settings → Privacy and Security.
struct PrivacySettingsView: View {
    /// The link preview renderer reads the same key; off by default.
    @AppStorage("linkPreviewsEnabled") private var linkPreviewsEnabled = false
    @AppStorage(InlineSearch.klipyKeyKey) private var klipyKey = ""
    @AppStorage(InlineSearch.giphyKeyKey) private var giphyKey = ""
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        List {
            Section {
                Toggle("Link Previews", isOn: $linkPreviewsEnabled)
                    .font(DiguesTypography.listRowTitle)
                    .tint(theme.list.switchOn)
                    .onChange(of: linkPreviewsEnabled) { _, on in if !on { LinkPreviewStore.cancelAll() } }
            } footer: {
                Text(
                    "Previews are generated on this device. To build one, Digues contacts the linked website, which can see your IP address."
                )
            }
            Section {
                TextField("KLIPY API Key", text: $klipyKey)
                    .font(DiguesTypography.listRowTitle)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("GIPHY API Key", text: $giphyKey)
                    .font(DiguesTypography.listRowTitle)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("GIF Search")
            } footer: {
                Text(
                    "Type @gif or @pic and a search in a chat. GIF searches go from this device to KLIPY or GIPHY, using the key you add here instead of the built-in one; picture searches go to Openverse."
                )
            }
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Privacy and Security")
        .navigationBarTitleDisplayMode(.inline)
    }
}
