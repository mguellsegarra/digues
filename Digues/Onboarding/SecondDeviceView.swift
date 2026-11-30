import CoreImage
import PhotosUI
import SwiftUI

/// "I already have a profile": copies an existing Delta Chat profile from another device.
struct SecondDeviceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme
    @State private var code = ""
    @State private var photo: PhotosPickerItem?
    @State private var scanning = false
    @State private var working = false
    @State private var error: String?
    @FocusState private var codeFocused: Bool

    var body: some View {
        Form {
            Section {
                Label("On your other device, open Delta Chat or Digues.", systemImage: "1.circle.fill")
                Label("Go to Settings \u{2192} Add Second Device.", systemImage: "2.circle.fill")
                Label("Scan its QR code, paste the code text here, or pick a screenshot of the QR.", systemImage: "3.circle.fill")
            } footer: {
                Text("Both devices stay connected to the same profile. Keep the other device open until the transfer ends.")
            }

            Section("QR code") {
                TextField("DCBACKUP…", text: $code, axis: .vertical)
                    .font(.system(.footnote, design: .monospaced))
                    .lineLimit(3...6)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .focused($codeFocused)
                    .onChange(of: code) { old, new in
                        // Vertical fields insert "\n" on return instead of submitting; the code is one line.
                        if new.contains(where: \.isNewline) {
                            code = new.filter { !$0.isNewline }
                            codeFocused = false
                        } else if new.count - old.count > 1 {
                            codeFocused = false // pasted
                        }
                    }
                Button("Scan QR Code", systemImage: "qrcode.viewfinder") { scanning = true }
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("Choose QR Screenshot", systemImage: "qrcode.viewfinder")
                }
            }

            if let error {
                Section { Text(error).foregroundStyle(.red) }
            }

            Section {
                Button(action: transfer) {
                    Group {
                        if working {
                            HStack(spacing: 8) { ProgressView().tint(.white); Text("Transferring…") }
                        } else {
                            Text("Add as Second Device")
                        }
                    }
                    .font(DiguesTypography.primaryButton)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: DiguesMetrics.Onboarding.primaryButtonHeight)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: DiguesMetrics.Onboarding.primaryButtonRadius,
                                                                    style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(working || trimmedCode.isEmpty)
                .opacity(working || trimmedCode.isEmpty ? 0.5 : 1)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
        }
        .fullScreenCover(isPresented: $scanning) { QRScannerView { code = $0 } }
        .navigationTitle("Existing Profile")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task { await readQR(from: item) }
        }
    }

    private var trimmedCode: String { code.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func readQR(from item: PhotosPickerItem) async {
        error = nil
        guard let data = try? await item.loadTransferable(type: Data.self),
              let text = Self.decodeQR(data) else {
            error = "No QR code found in that image."
            return
        }
        code = text
    }

    static func decodeQR(_ data: Data) -> String? {
        guard let image = CIImage(data: data),
              let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                        options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else { return nil }
        return detector.features(in: image).compactMap { ($0 as? CIQRCodeFeature)?.messageString }.first
    }

    private func transfer() {
        working = true
        error = nil
        Task {
            do {
                try await model.addSecondDevice(qr: trimmedCode)
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}
