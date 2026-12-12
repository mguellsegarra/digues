import SwiftUI

/// Settings → General → Voice & Transcription.
struct VoiceTranscriptionSettingsView: View {
    @Environment(\.diguesTheme) private var theme
    @State private var settings = TranscriptionSettings.shared
    @State private var apiKey = ""
    @State private var testState = TestState.idle
    @State private var testTask: Task<Void, Never>?
    @State private var scanningQR = false
    @State private var sharingQR = false
    @State private var invalidQR = false

    private enum TestState: Equatable {
        case idle
        case running
        case ok(Int)
        case failed(String)
    }

    var body: some View {
        List {
            Section {
                Toggle(isOn: $settings.dictationEnabled) {
                    SettingsRowText("Voice Dictation", detail: "Show a dictation button in the message bar")
                }
                .tint(theme.list.switchOn)
            } header: {
                Text("Composer")
            }

            Section {
                engineRow(
                    .onDevice,
                    title: "This Device",
                    detail: "Audio stays on this device"
                )
                engineRow(
                    .customServer,
                    title: "Custom Server",
                    detail: "OpenAI-compatible /v1/audio/transcriptions"
                )
                Button {
                    scanningQR = true
                } label: {
                    Label("Scan Server QR Code", systemImage: "qrcode.viewfinder")
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.accent)
                }
            } header: {
                Text("Transcribe On")
            }

            if settings.engine == .customServer {
                Section {
                    HStack {
                        Text("URL")
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(theme.list.primaryText)
                        TextField(text: $settings.serverURL, prompt: Text(verbatim: "https://host/v1")) {
                            Text("URL")
                        }
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(DiguesTypography.listRowDetail)
                    }
                    HStack {
                        Text("Model")
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(theme.list.primaryText)
                        TextField(text: $settings.model, prompt: Text(verbatim: TranscriptionSettings.defaultModel)) {
                            Text("Model")
                        }
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(DiguesTypography.listRowDetail)
                    }
                    HStack {
                        Text("API Key")
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(theme.list.primaryText)
                        SecureField(text: $apiKey, prompt: Text("Optional")) {
                            Text("API Key")
                        }
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(DiguesTypography.listRowDetail)
                        .onChange(of: apiKey) { _, newValue in
                            settings.setAPIKey(newValue)
                        }
                    }
                    Button {
                        runConnectionTest()
                    } label: {
                        HStack {
                            Text("Test Connection")
                                .font(DiguesTypography.listRowTitle)
                                .foregroundStyle(theme.accent)
                            Spacer()
                            switch testState {
                            case .idle:
                                EmptyView()
                            case .running:
                                ProgressView().controlSize(.small)
                            case .ok(let ms):
                                Text("Connected (\(ms) ms)")
                                    .font(DiguesTypography.listRowDetail)
                                    .foregroundStyle(.green)
                            case .failed:
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.red)
                            }
                        }
                    }
                    .disabled(testState == .running || settings.snapshot().endpointURL() == nil)
                    Button {
                        sharingQR = true
                    } label: {
                        Label("Share Server QR Code", systemImage: "qrcode")
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(theme.accent)
                    }
                    .disabled(settings.snapshot().endpointURL() == nil)
                } header: {
                    Text("Server")
                } footer: {
                    if case .failed(let message) = testState {
                        Text(message).foregroundStyle(.red)
                    } else {
                        Text("API keys are stored in the Keychain on this device only.")
                    }
                }
            }

            Section {
                Picker(selection: $settings.language) {
                    Text("Automatic").tag("")
                    ForEach(TranscriptionSettings.languages, id: \.code) { item in
                        Text(verbatim: item.name).tag(item.code)
                    }
                } label: {
                    Text("Language")
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.list.primaryText)
                }
            } header: {
                Text("Language")
            } footer: {
                Text("Used for voice dictation and transcribing received voice messages.")
            }
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Voice & Transcription")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            apiKey = settings.apiKey()
        }
        .onChange(of: settings.serverURL) { _, _ in testState = .idle }
        .onChange(of: settings.model) { _, _ in testState = .idle }
        .onDisappear {
            testTask?.cancel()
            testTask = nil
        }
        .fullScreenCover(isPresented: $scanningQR) {
            QRScannerView(scansInvites: false) { code in
                if let config = TranscriptionSettings.QRConfig.parse(code) {
                    settings.apply(config)
                    apiKey = settings.apiKey()
                    testState = .idle
                } else {
                    invalidQR = true
                }
            }
        }
        .sheet(isPresented: $sharingQR) {
            ShareTranscriptionQRSheet(settings: settings)
        }
        .alert("Not a Transcription QR Code", isPresented: $invalidQR) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Scan a Digues transcription server QR code.")
        }
    }

    private func engineRow(_ engine: TranscriptionSettings.Engine, title: LocalizedStringKey, detail: LocalizedStringKey)
        -> some View
    {
        Button {
            settings.engine = engine
            testState = .idle
        } label: {
            HStack {
                SettingsRowText(title, detail: detail)
                Spacer(minLength: 8)
                if settings.engine == engine {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(theme.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func runConnectionTest() {
        testTask?.cancel()
        let snapshot = settings.snapshot()
        testState = .running
        testTask = Task {
            do {
                let elapsed = try await OpenAITranscriptionClient.testConnection(using: snapshot)
                guard !Task.isCancelled else { return }
                let ms = Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
                testState = .ok(max(1, ms))
            } catch {
                guard !Task.isCancelled else { return }
                testState = .failed(error.localizedDescription)
            }
        }
    }
}

private struct ShareTranscriptionQRSheet: View {
    let settings: TranscriptionSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme
    @State private var includeAPIKey = true

    private var uri: String {
        settings.qrConfig()?.encodeURI(includeAPIKey: includeAPIKey) ?? ""
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if !uri.isEmpty {
                    QRCodeImage(text: uri).frame(maxWidth: 260)
                }
                Text("Scan this code on another device to use the same transcription server.")
                    .font(DiguesTypography.listSectionFooter)
                    .foregroundStyle(theme.list.secondaryText)
                    .multilineTextAlignment(.center)
                if settings.hasAPIKey {
                    Toggle("Include API Key", isOn: $includeAPIKey)
                        .tint(theme.list.switchOn)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                }
                if !uri.isEmpty {
                    ShareLink(item: uri) { Text("Share Link") }
                        .font(DiguesTypography.listRowTitle)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.list.blocksBackground)
            .navigationTitle(settings.summaryDetail)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
