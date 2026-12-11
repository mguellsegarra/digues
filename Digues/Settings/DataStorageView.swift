import Chatmail
import SwiftUI

/// Settings → Data and Storage. shortcut: an empty screen so the root row builds, the Data and Storage work replaces it.
struct DataStorageView: View {
    let client: RPCClient
    let accountId: Int
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        List {}
            .scrollContentBackground(.hidden)
            .background(theme.list.blocksBackground)
            .navigationTitle("Data and Storage")
            .navigationBarTitleDisplayMode(.inline)
    }
}
