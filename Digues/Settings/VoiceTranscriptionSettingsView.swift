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
    @State private var scannedQR: String?
    @State private var pendingQR: TranscriptionSettings.QRConfig?
    @FocusState private var focusedField: Field?

    private enum Field {
        case url, model, apiKey
    }

    private enum TestState: Equatable {
        case idle
        case running
        case ok(Int)
        case failed(String)
    }

    private var hasValidServerURL: Bool {
        settings.snapshot().endpointURL() != nil
    }

    var body: some View {
        List {
            Group {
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
                } header: {
                    Text("Transcribe On")
                } footer: {
                    Text("Used for the Transcribe button on voice messages and for dictation.")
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
                }

                if settings.engine == .customServer {
                    Section {
                        HStack(spacing: 12) {
                            Text("URL")
                                .font(DiguesTypography.listRowTitle)
                                .foregroundStyle(theme.list.primaryText)
                                .layoutPriority(1)
                            TextField(text: $settings.serverURL, prompt: Text(verbatim: "https://host/v1")) {
                                Text("URL")
                            }
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .submitLabel(.done)
                            .focused($focusedField, equals: .url)
                            .onSubmit { focusedField = nil }
                            .font(DiguesTypography.listRowDetail)
                        }
                        HStack(spacing: 12) {
                            Text("Model")
                                .font(DiguesTypography.listRowTitle)
                                .foregroundStyle(theme.list.primaryText)
                                .layoutPriority(1)
                            TextField(text: $settings.model, prompt: Text(verbatim: TranscriptionSettings.defaultModel)) {
                                Text("Model")
                            }
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .focused($focusedField, equals: .model)
                            .onSubmit { focusedField = nil }
                            .font(DiguesTypography.listRowDetail)
                        }
                        HStack(spacing: 12) {
                            Text("API Key")
                                .font(DiguesTypography.listRowTitle)
                                .foregroundStyle(theme.list.primaryText)
                                .layoutPriority(1)
                            SecureField(text: $apiKey, prompt: Text("Token")) {
                                Text("API Key")
                            }
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .focused($focusedField, equals: .apiKey)
                            .onSubmit { focusedField = nil }
                            .font(DiguesTypography.listRowDetail)
                            .onChange(of: apiKey) { _, newValue in
                                // Programmatic sync when the URL changes matches settings.apiKey() and must not wipe the Keychain.
                                if newValue != settings.apiKey() {
                                    settings.setAPIKey(newValue)
                                }
                            }
                        }
                        Button {
                            focusedField = nil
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
                                        .accessibilityLabel("Connection failed")
                                }
                            }
                        }
                        .disabled(testState == .running || !hasValidServerURL)
                        Button {
                            focusedField = nil
                            scanningQR = true
                        } label: {
                            Label("Scan Server QR Code", systemImage: "qrcode.viewfinder")
                                .font(DiguesTypography.listRowTitle)
                                .foregroundStyle(theme.accent)
                        }
                        if hasValidServerURL {
                            Button {
                                focusedField = nil
                                sharingQR = true
                            } label: {
                                Label("Share Server QR Code", systemImage: "qrcode")
                                    .font(DiguesTypography.listRowTitle)
                                    .foregroundStyle(theme.accent)
                            }
                        }
                    } header: {
                        Text("Server")
                    } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            if TranscriptionSettings.isPlainHTTP(settings.serverURL) {
                                Text(TranscriptionSettings.plainHTTPWarning).foregroundStyle(.orange)
                            }
                            if case .failed(let message) = testState {
                                Text(message).foregroundStyle(.red)
                            } else {
                                Text("API keys stay in the Keychain on this device.")
                            }
                        }
                    }

                    Section {
                        Toggle(isOn: $settings.ttsOnServer) {
                            Text("Read Messages on Server")
                                .font(DiguesTypography.listRowTitle)
                                .foregroundStyle(theme.list.primaryText)
                        }
                        .tint(theme.list.switchOn)
                    } header: {
                        Text("Read Aloud")
                    } footer: {
                        Text("Uses your server for Speak, with automatic language detection.")
                    }
                } else {
                    Section {
                        Button {
                            focusedField = nil
                            scanningQR = true
                        } label: {
                            Label("Scan Server QR Code", systemImage: "qrcode.viewfinder")
                                .font(DiguesTypography.listRowTitle)
                                .foregroundStyle(theme.accent)
                        }
                    }
                }

                Section {
                    Toggle(isOn: $settings.dictationEnabled.animation()) {
                        Text("Voice Dictation")
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(theme.list.primaryText)
                    }
                    .tint(theme.list.switchOn)
                } header: {
                    Text("Dictation")
                } footer: {
                    Text("Adds a dictation button to the message bar.")
                }

                if settings.dictationEnabled {
                    Section {
                        styleRow(.original, title: "Original")
                        styleRow(.casual, title: "Casual")
                    } header: {
                        Text("Dictation Style")
                    } footer: {
                        Text("Applies to messages you dictate. Voice messages you receive stay as they are.")
                    }
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .background {
            theme.list.blocksBackground
                .ignoresSafeArea()
                .onTapGesture { focusedField = nil }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focusedField = nil }
            }
        }
        .navigationTitle("Voice & Transcription")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            apiKey = settings.apiKey()
        }
        .onChange(of: settings.serverURL) { _, _ in
            testState = .idle
            apiKey = settings.apiKey()
        }
        .onChange(of: settings.model) { _, _ in testState = .idle }
        .onDisappear {
            testTask?.cancel()
            testTask = nil
        }
        .fullScreenCover(
            isPresented: $scanningQR,
            onDismiss: {
                // An alert asked for while the cover is still dismissing never shows.
                guard let code = scannedQR else { return }
                scannedQR = nil
                if let config = TranscriptionSettings.QRConfig.parse(code) {
                    pendingQR = config
                } else {
                    invalidQR = true
                }
            }
        ) {
            QRScannerView(scansInvites: false) { code in
                scannedQR = code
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
        .alert(
            "Use This Transcription Server?",
            isPresented: Binding(get: { pendingQR != nil }, set: { if !$0 { pendingQR = nil } }),
            presenting: pendingQR
        ) { config in
            Button("Use Server") {
                settings.apply(config)
                apiKey = settings.apiKey()
                testState = .idle
            }
            Button("Cancel", role: .cancel) {}
        } message: { config in
            Text(settings.confirmationMessage(for: config))
        }
    }

    private func styleRow(_ style: TranscriptionSettings.DictationStyle, title: LocalizedStringKey) -> some View {
        let sample = DictationFormatter.format(
            String(localized: "Hi Marc, I'm on my way. See you at 8."),
            style: style,
            language: settings.language)
        return Button {
            focusedField = nil
            settings.dictationStyle = style
        } label: {
            HStack {
                SettingsRowText(title: Text(title), detail: Text(verbatim: sample))
                Spacer(minLength: 8)
                if settings.dictationStyle == style {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(theme.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(settings.dictationStyle == style ? .isSelected : [])
    }

    private func engineRow(_ engine: TranscriptionSettings.Engine, title: LocalizedStringKey, detail: LocalizedStringKey)
        -> some View
    {
        Button {
            focusedField = nil
            withAnimation {
                settings.engine = engine
            }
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
        .accessibilityAddTraits(settings.engine == engine ? .isSelected : [])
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

    private var hostTitle: String {
        settings.snapshot().endpointURL()?.host ?? String(localized: "Server")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if !uri.isEmpty {
                    QRCodeImage(text: uri).frame(maxWidth: 260)
                }
                Text("Scan on another device to use this transcription server.")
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
            .navigationTitle(hostTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
