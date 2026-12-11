import Chatmail
import SwiftUI

/// Settings → Advanced: rare settings of the active profile.
struct AdvancedSettingsView: View {
    let client: RPCClient
    let accountId: Int
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        List {
            Section {
                ProfileConfigToggle(client: client, accountId: accountId, key: "bcc_self") {
                    SettingsRowText("Send Copies to My Devices", detail: "Keeps this profile in sync on your other devices")
                }
            } header: {
                Text("Devices")
            } footer: {
                Text("Digues turns this on when you link a device")
            }
            Section {
                TabNavigationLink {
                    ProxySettingsView(client: client, accountId: accountId)
                } label: {
                    Text("Proxy").font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                }
            } header: {
                Text("Connection")
            }
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Advanced")
        .navigationBarTitleDisplayMode(.inline)
    }
}
