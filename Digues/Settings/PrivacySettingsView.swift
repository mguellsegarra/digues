import SwiftUI

/// Settings → Privacy and Security.
struct PrivacySettingsView: View {
    /// Received previews (off by default) and sent ones (on, like Parla); the chats and the composer read the same keys.
    @AppStorage(LinkPreviewStore.enabledKey) private var linkPreviewsEnabled = false
    @AppStorage(LinkPreviewStore.sendEnabledKey) private var sendsLinkPreviews = true
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        List {
            Section {
                Toggle(isOn: $sendsLinkPreviews) {
                    row("Send Link Previews", detail: "Load the page's picture as you type and send it with the link.")
                }
                .tint(theme.list.switchOn)
                Toggle(isOn: $linkPreviewsEnabled) {
                    row("Load Missing Previews", detail: "Add a preview if the sender didn't include one.")
                }
                .tint(theme.list.switchOn)
            } header: {
                Text("Link Previews")
            } footer: {
                Text(
                    "Previews from the sender always appear without contacting the website, even with both settings off. Both settings get new previews from the website, which can see your IP address."
                )
            }
            // Turning either off stops what is loading; the composer and the chats start again on their own.
            .onChange(of: sendsLinkPreviews) { _, on in if !on { LinkPreviewStore.cancelAll() } }
            .onChange(of: linkPreviewsEnabled) { _, on in if !on { LinkPreviewStore.cancelAll() } }
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Privacy and Security")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// A switch's title with a line on what it does, as in Power Saving.
    private func row(_ title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
            Text(detail).font(DiguesTypography.contactSubtitle).foregroundStyle(theme.list.secondaryText)
        }
    }
}
