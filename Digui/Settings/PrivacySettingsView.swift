import SwiftUI

/// Settings → Privacy and Security.
struct PrivacySettingsView: View {
    /// The link preview renderer reads the same key; off by default.
    @AppStorage("linkPreviewsEnabled") private var linkPreviewsEnabled = false
    @Environment(\.diguiTheme) private var theme

    var body: some View {
        List {
            Section {
                Toggle("Link Previews", isOn: $linkPreviewsEnabled)
                    .font(DiguiTypography.listRowTitle)
                    .tint(theme.list.switchOn)
                    .onChange(of: linkPreviewsEnabled) { _, on in if !on { LinkPreviewStore.cancelAll() } }
            } footer: {
                Text(
                    "Previews are generated on this device. To build one, Digui contacts the linked website, which can see your IP address."
                )
            }
        }
        .listSectionSpacing(DiguiMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Privacy and Security")
        .navigationBarTitleDisplayMode(.inline)
    }
}
