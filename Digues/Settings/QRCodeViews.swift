import Chatmail
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Black-on-white QR for a Delta Chat code (invite or second-device backup).
struct QRCodeImage: View {
    let text: String

    var body: some View {
        if let image = Self.render(text) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(16)
                .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityLabel("QR code")
        }
    }

    static func render(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Shows a QR with its text below and a copy button; `load` fetches the code.
private struct QRCodeScreen: View {
    let title: String
    let footer: String
    let code: String?
    let error: String?
    /// Adds a "Scan QR Code" row when set.
    var onScan: (() -> Void)?

    var body: some View {
        List {
            Section {
                Group {
                    if let code {
                        QRCodeImage(text: code)
                    } else if let error {
                        Text(error).foregroundStyle(.red)
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: 280, minHeight: 280)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            } footer: {
                Text(footer).frame(maxWidth: .infinity)
            }
            // Always laid out (disabled while loading) so the rows don't pop in when the code arrives.
            Section {
                Button("Copy Code", systemImage: "doc.on.doc") { UIPasteboard.general.string = code }
                ShareLink(item: code ?? "") { Label("Share Code", systemImage: "square.and.arrow.up") }
            }
            .disabled(code == nil)
            if let onScan {
                Section { Button("Scan QR Code", systemImage: "qrcode.viewfinder", action: onScan) }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Securejoin invite: whoever scans it gets a verified chat with this profile.
struct InviteQRView: View {
    let client: RPCClient
    let accountId: Int
    @State private var code: String?
    @State private var error: String?
    @State private var scanning = false
    @Environment(AppModel.self) private var model

    var body: some View {
        QRCodeScreen(title: "Invite QR",
                     footer: "Scan this with Delta Chat or Digues to start an end-to-end encrypted chat with you.",
                     code: code, error: error, onScan: { scanning = true })
            .fullScreenCover(isPresented: $scanning) { QRScannerView { model.handleScanned($0) } }
            .task {
                do { code = try await client.getChatSecurejoinQRCode(accountId: accountId) }
                catch { self.error = error.localizedDescription }
            }
    }
}

/// Offers this profile to a new device; the transfer runs while the screen stays open.
struct AddSecondDeviceView: View {
    let client: RPCClient
    let accountId: Int
    @State private var code: String?
    @State private var error: String?
    @State private var done = false

    var body: some View {
        QRCodeScreen(title: "Add Second Device",
                     footer: done
                        ? "Transfer finished. The new device is ready."
                        : "On the new device, choose \u{201C}I Already Have a Profile\u{201D} and scan or paste this code. Keep this screen open until the transfer ends.",
                     code: done ? nil : code, error: done ? nil : error)
            .task {
                // provide_backup blocks until the transfer ends; get_backup_qr waits until it's ready.
                async let qr: Void = { @MainActor in
                    do { code = try await client.request("get_backup_qr", [accountId], as: String.self) }
                    catch { self.error = error.localizedDescription }
                }()
                do {
                    _ = try await client.request("provide_backup", [accountId], as: String?.self)
                    done = true
                } catch {
                    if !Task.isCancelled { self.error = error.localizedDescription }
                }
                await qr
            }
            .onDisappear {
                if !done { Task { _ = try? await client.request("stop_ongoing_process", [accountId], as: String?.self) } }
            }
    }
}
