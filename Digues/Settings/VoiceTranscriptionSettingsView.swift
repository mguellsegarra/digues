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
            Section {
                Toggle(isOn: $settings.dictationEnabled) {
                    Text("Voice Dictation")
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.list.primaryText)
                }
                .tint(theme.list.switchOn)

                VoiceDictationGuideRow(enabled: settings.dictationEnabled)
                    .opacity(settings.dictationEnabled ? 1 : 0.45)
                    .listRowInsets(EdgeInsets())
            } footer: {
                Text(VoiceDictationGuideRow.explanation)
            }

            Section {
                styleRow(.original, title: "Original")
                styleRow(.casual, title: "Casual")
            } header: {
                Text("Dictation Style")
            } footer: {
                Text("Applies to messages you dictate. Voice messages you receive stay as they are.")
            }
            .disabled(!settings.dictationEnabled)
            .opacity(settings.dictationEnabled ? 1 : 0.45)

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
            }

            if settings.engine == .customServer {
                Section {
                    HStack(spacing: 12) {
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
                        .submitLabel(.done)
                        .focused($focusedField, equals: .url)
                        .onSubmit { focusedField = nil }
                        .font(DiguesTypography.listRowDetail)
                    }
                    HStack(spacing: 12) {
                        Text("Model")
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(theme.list.primaryText)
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
                            }
                        }
                    }
                    .disabled(testState == .running || !hasValidServerURL)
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
            } footer: {
                Text("Used for dictation and received voice messages.")
            }

            Section {
                Button {
                    focusedField = nil
                    scanningQR = true
                } label: {
                    Label("Scan Server QR Code", systemImage: "qrcode.viewfinder")
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.accent)
                }
                if settings.engine == .customServer && hasValidServerURL {
                    Button {
                        focusedField = nil
                        sharingQR = true
                    } label: {
                        Label("Share Server QR Code", systemImage: "qrcode")
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(theme.accent)
                    }
                }
            }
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

/// A still picture of a phone playing the gesture: it can't be tapped, so it never reads as a live composer.
private struct VoiceDictationGuideRow: View {
    let enabled: Bool
    @Environment(\.diguesTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    @State private var mode: TranscriptionSettings.ComposerVoiceMode = .voice
    @State private var touching = false
    @State private var holding = false
    @State private var holdProgress: CGFloat = 0
    @State private var typedWords = 0
    @State private var textVisible = true

    private var reduceMotion: Bool { systemReducesMotion || !PowerSaving.shared.allows(.interfaceEffects) }
    private var words: [String] {
        String(localized: "Hi Marc, I'm on my way. See you at 8.").split(separator: " ").map(String.init)
    }

    var body: some View {
        phone
            .frame(width: 224, height: 250)
            .dynamicTypeSize(.large)
            .accessibilityHidden(true)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, maxHeight: 212, alignment: .bottom)
            .clipped()
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 84)
                    Color.black
                }
            }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(Self.explanation))
            .accessibilityAddTraits(.isImage)
            .task(id: "\(enabled)-\(reduceMotion)") { await run() }
    }

    static let explanation: LocalizedStringKey =
        "Tap the microphone button to switch between voice messages and dictation. Hold it to record or dictate. Your choice is saved for all chats."

    private var phone: some View {
        ZStack(alignment: .bottom) {
            UnevenRoundedRectangle(bottomLeadingRadius: 42, bottomTrailingRadius: 42, style: .continuous)
                .fill(theme.list.secondaryText.opacity(0.32))
            screen
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 35, bottomTrailingRadius: 35, style: .continuous))
                .padding([.horizontal, .bottom], 7)
        }
    }

    private var screen: some View {
        let wall = theme.wallpaper.meshColors.isEmpty ? [theme.wallpaper.baseBackground] : theme.wallpaper.meshColors
        return VStack(alignment: .leading, spacing: 10) {
            Spacer(minLength: 0)
            bubble(incoming: true, lines: [96, 64])
            bubble(incoming: false, lines: [68]).frame(maxWidth: .infinity, alignment: .trailing)
            bubble(incoming: true, lines: [50])
            Text(mode == .voice ? "Voice Message" : "Voice Dictation")
                .font(DiguesFont(size: 11, weight: .semibold))
                .foregroundStyle(theme.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(theme.list.blockCardBackground.opacity(0.88), in: Capsule())
                .contentTransition(.opacity)
                .frame(maxWidth: .infinity, alignment: .trailing)
            composer
            Capsule()
                .fill(theme.composer.inputText.opacity(0.5))
                .frame(width: 72, height: 3.5)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 7)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: wall, startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private func bubble(incoming: Bool, lines: [CGFloat]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(lines.indices, id: \.self) { index in
                Capsule()
                    .fill((incoming ? theme.bubbles.incomingText : theme.bubbles.outgoingText).opacity(incoming ? 0.2 : 0.3))
                    .frame(width: lines[index], height: 5)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    incoming
                        ? AnyShapeStyle(theme.bubbles.incomingFill)
                        : AnyShapeStyle(
                            LinearGradient(colors: theme.bubbles.outgoingFillColors, startPoint: .top, endPoint: .bottom))
                )
        }
    }

    /// Drawn at full size and scaled to the phone, so the glass and glyph match the chat exactly.
    private var composer: some View {
        let typed = words.prefix(typedWords).joined(separator: " ")
        return HStack(spacing: 8) {
            ZStack(alignment: .leading) {
                Text("Message")
                    .foregroundStyle(theme.composer.placeholderText)
                    .opacity(typedWords == 0 || !textVisible ? 1 : 0)
                Text(verbatim: typed)
                    .foregroundStyle(theme.composer.inputText)
                    .truncationMode(.head)
                    .opacity(typedWords > 0 && textVisible ? 1 : 0)
            }
            .font(DiguesFont(size: 16))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background { ComposerCardGlass(tint: theme.chrome.glassPanelTint, radius: 20) }

            ZStack {
                ComposerMicrophoneGlyph(
                    mode: mode, color: theme.composer.inputText, glassTint: theme.chrome.glassPanelTint,
                    reduceMotion: reduceMotion)
                Circle().fill(theme.accent).opacity(holding ? 1 : 0)
                Image(systemName: "waveform")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
                    .opacity(holding ? 1 : 0)
                Circle()
                    .trim(from: 0, to: holdProgress)
                    .stroke(theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 52, height: 52)
                    .opacity(holding ? 1 : 0)
                Circle()
                    .fill(.white.opacity(0.35))
                    .overlay { Circle().stroke(.white.opacity(0.55), lineWidth: 2) }
                    .scaleEffect(touching ? 0.85 : 1.15)
                    .opacity(touching ? 1 : 0)
            }
            .frame(width: 40, height: 40)
        }
        .frame(width: 250, height: 40)
        .scaleEffect(0.75)
        .frame(width: 188, height: 30)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func run() async {
        mode = .voice
        touching = false
        holding = false
        holdProgress = 0
        typedWords = 0
        textVisible = true
        guard enabled else { return }
        if reduceMotion {
            while await pause(3) {
                withAnimation(.easeInOut(duration: 0.3)) {
                    mode = mode == .voice ? .dictation : .voice
                    typedWords = mode == .dictation ? words.count : 0
                }
            }
            return
        }
        while await playOnce() {}
    }

    /// One 8.4 s loop: wait, tap to switch, hold to dictate, release, tap back.
    private func playOnce() async -> Bool {
        guard await pause(2.0), await tap(to: .dictation), await pause(1.7) else { return false }
        withAnimation(.easeOut(duration: 0.15)) {
            touching = true
            holding = true
        }
        withAnimation(.linear(duration: 2.8)) { holdProgress = 1 }
        let step = min(0.25, 2.8 / Double(max(words.count, 1)))
        for count in words.indices {
            guard await pause(step) else { return false }
            typedWords = count + 1
        }
        guard await pause(2.8 - step * Double(words.count)) else { return false }
        withAnimation(.easeOut(duration: 0.2)) {
            touching = false
            holding = false
        }
        guard await pause(1.0) else { return false }
        holdProgress = 0
        withAnimation(.easeOut(duration: 0.3)) { textVisible = false }
        guard await pause(0.3), await tap(to: .voice) else { return false }
        typedWords = 0
        textVisible = true
        return true
    }

    private func tap(to next: TranscriptionSettings.ComposerVoiceMode) async -> Bool {
        withAnimation(.easeOut(duration: 0.12)) { touching = true }
        guard await pause(0.3) else { return false }
        withAnimation(.easeInOut(duration: 0.15)) { mode = next }
        withAnimation(.easeIn(duration: 0.2)) { touching = false }
        return true
    }

    private func pause(_ seconds: Double) async -> Bool {
        do { try await Task.sleep(for: .seconds(seconds)) } catch { return false }
        return true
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
