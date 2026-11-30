import SwiftUI
import UIKit

/// Settings → Advanced: the opt-in app log, in the inset grouped list style of the other settings screens.
struct AdvancedSettingsView: View {
    @State private var loggingEnabled = Log.shared.isEnabled
    @State private var confirmingShare = false
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        List {
            Section {
                Toggle("Enable Logging", isOn: $loggingEnabled)
                    .font(DiguesTypography.listRowTitle)
                    .tint(theme.list.switchOn)
                if loggingEnabled {
                    NavigationLink("View Log") { LogView() }
                        .font(DiguesTypography.listRowTitle)
                    Button("Share Log") { confirmingShare = true }
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.accent)
                }
            } header: {
                Text("Debug")
            } footer: {
                Text("Digues keeps the last hour of activity on this device to help find problems. Logs can include addresses, names and message text: check them before you share them. Turning logging off deletes the log.")
            }
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Advanced")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: loggingEnabled) { _, on in Log.shared.setEnabled(on) }
        .logShareConfirmation(isPresented: $confirmingShare)
    }
}

/// The kept log, newest at the bottom.
struct LogView: View {
    @State private var text = ""
    @State private var confirmingShare = false
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        ScrollView {
            Text(text.isEmpty ? "The log is empty." : text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(theme.list.primaryText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .background(theme.list.blocksBackground)
        .navigationTitle("Log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Share", systemImage: "square.and.arrow.up") { confirmingShare = true }
                    .disabled(text.isEmpty)
            }
        }
        .logShareConfirmation(isPresented: $confirmingShare)
        // shortcut: shows only the newest 256 KB so Text stays responsive; the share sheet sends the whole hour.
        .task { text = String(await Task.detached { Log.shared.contents() }.value.suffix(256 * 1024)) }
    }
}

extension View {
    /// Warns that the log can hold private data, then opens the share sheet.
    func logShareConfirmation(isPresented: Binding<Bool>) -> some View {
        alert("Share Log?", isPresented: isPresented) {
            Button("Cancel", role: .cancel) {}
            Button("Share") { LogSharing.share() }
        } message: {
            Text("The log can include addresses, names and message text. Only share it with someone you trust.")
        }
    }
}

@MainActor
enum LogSharing {
    /// Writes the log to a temporary file and deletes it when the share sheet closes (deltachat-ios #3269).
    static func share() {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "\(Log.exportPrefix)\(Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted))).txt")
        guard (try? Data(Log.shared.contents().utf8).write(to: url, options: [.atomic, .completeFileProtection])) != nil,
              let presenter = topViewController() else { return }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: url) }
        sheet.popoverPresentationController?.sourceView = presenter.view
        presenter.present(sheet, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.first { $0.activationState == .foregroundActive } as? UIWindowScene
        var top = scene?.keyWindow?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}
