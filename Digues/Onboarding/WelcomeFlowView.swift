import Chatmail
import PhotosUI
import SwiftUI

/// First run without a profile: welcome, name and photo, relay. `WelcomeDoneView` follows over the new profile's chats.
struct WelcomeFlowView: View {
    @State private var path: [Step] = []
    @State private var name = ""
    @State private var photoPath: String?
    @State private var relay = ChatmailRelay.all[0]

    private enum Step: Hashable { case name, relay }

    var body: some View {
        NavigationStack(path: $path) {
            WelcomeStartView { path.append(.name) }
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    case .name: WelcomeNameView(name: $name, photoPath: $photoPath) { path.append(.relay) }
                    // Bindings: the destination keeps values from the first render, before the name was typed.
                    case .relay: WelcomeRelayView(name: $name, photoPath: $photoPath, relay: $relay)
                    }
                }
        }
    }
}

private struct WelcomeStartView: View {
    let start: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false

    var body: some View {
        VStack(spacing: 12) {
            WelcomeMinaiChat()
            // The chat stays pinned on top; equal spacers centre the art and name between it and the buttons.
            Spacer(minLength: 0)
            Image(decorative: "OnboardingMinairons")
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 150)
                // Offset and opacity only: enters once without moving the layout.
                .offset(y: arrived || reduceMotion ? 0 : 18)
                .opacity(arrived ? 1 : 0)
                .accessibilityHidden(true)
                .onAppear { withAnimation(.spring(duration: 0.8, bounce: 0.25)) { arrived = true } }
                .padding(.bottom, 12)
            Text(verbatim: "Digues")
                .font(DiguesTypography.onboardingTitle)
            Text("Private, encrypted chat without a phone number.")
                .font(DiguesTypography.onboardingSubtitle)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 6) {
                Image("DeltaGlyph")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 15)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color(hex: 0x8E2A78), Color(hex: 0xC73BA6), Color(hex: 0x9B6BFF)],
                            startPoint: .bottomLeading, endPoint: .topTrailing)
                    )
                    .accessibilityHidden(true)
                Text("Powered by Delta Chat")
                    .font(DiguesTypography.listSectionFooter)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 4)
            Spacer()
            Button("Get Started", action: start)
                .buttonStyle(.primary)
            WelcomeSecondaryLink("I Already Have a Profile") { SecondDeviceView() }
        }
        .welcomeStep()
        .toolbarVisibility(.hidden, for: .navigationBar)
    }
}

private struct WelcomeNameView: View {
    @Binding var name: String
    @Binding var photoPath: String?
    let next: () -> Void
    @State private var item: PhotosPickerItem?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 12) {
            WelcomeProgress(step: 1)
            PhotosPicker(selection: $item, matching: .images) { [name, photoPath] in
                WelcomeAvatar(name: name, photoPath: photoPath)
            }
            .accessibilityLabel("Choose Photo")
            .padding(.top, 24)
            Text("Your profile")
                .font(DiguesTypography.onboardingTitle)
            Text("Choose a name and an optional photo. People you chat with will see them.")
                .font(DiguesTypography.onboardingSubtitle)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            TextField("Name", text: $name)
                .font(DiguesTypography.listRowTitle)
                .textContentType(.name)
                .autocorrectionDisabled()
                .submitLabel(.continue)
                .focused($focused)
                .onSubmit { if canContinue { next() } }
                .padding(14)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.top, 8)
            Spacer()
            Button("Continue", action: next)
                .buttonStyle(.primary)
                .disabled(!canContinue)
        }
        .welcomeStep()
        .onAppear { focused = true }
        .onChange(of: item) { _, picked in
            guard let picked else { return }
            Task { await load(picked) }
        }
    }

    private var canContinue: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty }

    private func load(_ picked: PhotosPickerItem) async {
        // A photo that can't be read keeps the previous one; the step works without any.
        guard let data = try? await picked.loadTransferable(type: Data.self), let url = await SettingsView.writeAvatar(data)
        else { return }
        guard item == picked else { return await SettingsView.remove(url) }
        if let old = photoPath { await SettingsView.remove(URL(filePath: old)) }
        photoPath = url.path
    }
}

/// The photo picked for the new profile, or its initial on the accent colour.
private struct WelcomeAvatar: View {
    let name: String
    let photoPath: String?
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        ZStack {
            if let photoPath, let image = UIImage.downsampled(contentsOfFile: photoPath, maxPixelSize: 300) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                theme.accent
                if let initial = name.trimmingCharacters(in: .whitespaces).first {
                    Text(String(initial).uppercased()).font(.system(size: 40, weight: .semibold)).foregroundStyle(.white)
                } else {
                    Image(systemName: "person.fill").font(.system(size: 40)).foregroundStyle(.white)
                }
            }
        }
        .frame(width: 96, height: 96)
        .clipShape(Circle())
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "camera.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.accent)
                .frame(width: 30, height: 30)
                .background(Color(.systemBackground), in: Circle())
                .overlay { Circle().strokeBorder(Color(.separator)) }
        }
    }
}

private struct WelcomeRelayView: View {
    @Binding var name: String
    @Binding var photoPath: String?
    @Binding var relay: ChatmailRelay
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 12) {
            WelcomeProgress(step: 2)
            Image(decorative: "OnboardingMinaironStand")
                .resizable()
                .scaledToFit()
                .frame(height: 140)
                .accessibilityHidden(true)
                .padding(.top, 16)
            Text("Choose a relay")
                .font(DiguesTypography.onboardingTitle)
                .multilineTextAlignment(.center)
            Text("Relays deliver your encrypted messages without reading them. You can keep the default or pick another.")
                .font(DiguesTypography.onboardingSubtitle)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            NavigationLink {
                RelayPickerView(selection: $relay)
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: relay.domain)
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(.primary)
                        Text(relay.location)
                            .font(DiguesTypography.listSectionFooter)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("Change")
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.accent)
                }
                .padding(14)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
            .disabled(working)
            if let error {
                Text(error).font(DiguesTypography.listSectionFooter).foregroundStyle(.red).multilineTextAlignment(.center)
            }
            Spacer()
            Button(action: create) {
                if working { ProgressView().tint(.white) } else { Text("Create Profile") }
            }
            .buttonStyle(.primary)
            .disabled(working || model.isSettingUp)
        }
        .welcomeStep()
    }

    private func create() {
        working = true
        error = nil
        // Set first, so the chats open already covered by the last step.
        model.showsWelcome = true
        Task {
            do {
                try await model.createChatmailProfile(
                    name: name.trimmingCharacters(in: .whitespaces), relay: relay, avatarPath: photoPath)
                if let photoPath { await SettingsView.remove(URL(filePath: photoPath)) }
            } catch {
                model.showsWelcome = false
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}

/// Last step, over the new profile's chats: its address and invite QR. Closing it asks for notifications.
struct WelcomeDoneView: View {
    let client: any CoreClient
    let accountId: Int
    @Environment(AppModel.self) private var model
    @State private var invite: String?

    var body: some View {
        VStack(spacing: 12) {
            WelcomeProgress(step: 3)
            Image(decorative: "OnboardingMinaironWave")
                .resizable()
                .scaledToFit()
                .frame(height: 132)
                .accessibilityHidden(true)
                .padding(.top, 16)
            Text("Your profile is ready")
                .font(DiguesTypography.onboardingTitle)
            Text("Share this QR code or address with people you want to chat with.")
                .font(DiguesTypography.onboardingSubtitle)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            // Loaded before the chats appear, so it is there on the first frame.
            Text(verbatim: model.profiles.profiles.first { $0.id == accountId }?.address ?? " ")
                .font(.system(.callout, design: .monospaced).weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity)
                .padding(14)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.top, 4)
            Group {
                if let invite {
                    QRCodeImage(text: invite)
                } else {
                    // Same size and card while loading, so nothing moves when the code arrives.
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white)
                }
            }
            .frame(width: 180, height: 180)
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color(.separator), lineWidth: 0.5)
            }
            .padding(.top, 4)
            Text("Your profile lives only on this device. Link another device or export a backup in Settings to keep it safe.")
                .font(DiguesTypography.listSectionFooter)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
            Spacer()
            Button("Start Chatting") { withAnimation(.smooth) { model.finishWelcome() } }
                .buttonStyle(.primary)
        }
        .welcomeStep()
        .background(Color(.systemBackground))
        .task {
            // A failed read leaves a blank card; Settings shows the QR again.
            invite = try? await client.getChatSecurejoinQRCode(accountId: accountId)
        }
    }
}

/// Three segments at the top of each step after the welcome.
private struct WelcomeProgress: View {
    let step: Int
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...3, id: \.self) { index in
                Capsule().fill(index <= step ? theme.accent : Color(.systemFill)).frame(height: 4)
            }
        }
        .padding(.top, 8)
        .accessibilityElement()
        .accessibilityLabel("Step \(step) of 3")
    }
}

/// Where the name and the mascot come from, told as a short chat between two minairons.
private struct WelcomeMinaiChat: View {
    @Environment(\.diguesTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0

    /// Minai speaks on the left; another minairó answers on the right in a softer colour.
    private struct Line {
        let sender: String
        let text: LocalizedStringKey
        var answers = false
    }

    private let lines = [
        Line(sender: "Minai", text: "What shall we do, what shall we say?"),
        Line(sender: "Minairó", text: "Say we’re minairons, Pyrenean sprites.", answers: true),
        Line(sender: "Minai", text: "And that Digues means “say” in Catalan."),
    ]

    var body: some View {
        VStack(spacing: 4) {
            ForEach(lines.indices, id: \.self) { index in
                bubble(lines[index])
                    // Every bubble keeps its place from the first frame; only opacity and offset animate.
                    .opacity(index < shown ? 1 : 0)
                    .offset(y: index < shown || reduceMotion ? 0 : 8)
            }
        }
        .accessibilityElement(children: .combine)
        .padding(.top, 8)
        .task {
            if reduceMotion {
                shown = lines.count
                return
            }
            for index in lines.indices {
                do { try await Task.sleep(for: .milliseconds(index == 0 ? 300 : 550)) } catch { return }
                withAnimation(.spring(duration: 0.4, bounce: 0.2)) { shown = index + 1 }
            }
        }
    }

    private func bubble(_ line: Line) -> some View {
        let direction: BubbleDirection = line.answers ? .outgoing : .incoming
        let tint = line.answers ? Color(hex: theme.isDark ? 0x9C87F0 : 0x6B4FD8) : theme.accent
        return VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: line.sender).font(DiguesTypography.listSectionHeaderBold).foregroundStyle(tint)
            Text(line.text)
        }
        .font(DiguesTypography.listSectionFooter)
        // The spacers around the chat would otherwise squeeze a bubble into one truncated line.
        .fixedSize(horizontal: false, vertical: true)
        .padding(direction.textContentInsets())
        .background {
            BubbleShape(direction: direction)
                .fill(tint.opacity(line.answers && !theme.isDark ? 0.09 : 0.14))
        }
        .frame(maxWidth: 290, alignment: direction == .incoming ? .leading : .trailing)
        .frame(maxWidth: .infinity, alignment: direction == .incoming ? .leading : .trailing)
    }
}

/// Text-only accent link under the main button.
private struct WelcomeSecondaryLink<Destination: View>: View {
    let title: LocalizedStringKey
    let destination: () -> Destination
    @Environment(\.diguesTheme) private var theme

    init(_ title: LocalizedStringKey, @ViewBuilder destination: @escaping () -> Destination) {
        self.title = title
        self.destination = destination
    }

    var body: some View {
        NavigationLink(destination: destination) {
            Text(title).font(DiguesTypography.primaryButton).foregroundStyle(theme.accent)
                .frame(maxWidth: .infinity, minHeight: DiguesMetrics.Onboarding.primaryButtonHeight)
        }
    }
}

extension View {
    fileprivate func welcomeStep() -> some View {
        frame(maxWidth: 500)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
    }
}
