import Chatmail
import PhotosUI
import SwiftUI

/// First run without a profile: welcome, name and photo, relay. `WelcomeFinishView` follows over the new profile's chats.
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
        WelcomeStep(buttonSpacing: 12) {
            WelcomeMinaiChat()
        } content: {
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
        } buttons: {
            Button("Get Started", action: start)
                .buttonStyle(.primary)
            WelcomeSecondaryLink("I Already Have a Profile") { SecondDeviceView() }
        }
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
        // The field takes the keyboard on appear; centring would move the content while it slides in.
        WelcomeStep(centred: false) {
            WelcomeProgress(step: 1)
        } content: {
            PhotosPicker(selection: $item, matching: .images) { [name, photoPath] in
                WelcomeAvatar(name: name, photoPath: photoPath)
            }
            .accessibilityLabel("Choose Photo")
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
        } buttons: {
            Button("Continue", action: next)
                .buttonStyle(.primary)
                .disabled(!canContinue)
        }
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
        WelcomeStep {
            WelcomeProgress(step: 2)
        } content: {
            Image(decorative: "OnboardingMinaironStand")
                .resizable()
                .scaledToFit()
                .frame(height: 140)
                .accessibilityHidden(true)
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
        } buttons: {
            Button(action: create) {
                if working { ProgressView().tint(.white) } else { Text("Create Profile") }
            }
            .buttonStyle(.primary)
            .disabled(working || model.isSettingUp)
        }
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

/// The steps over the new profile's chats: its backup, then its invite.
struct WelcomeFinishView: View {
    let client: any CoreClient
    let accountId: Int
    @State private var backupDone = false

    var body: some View {
        if backupDone {
            WelcomeDoneView(client: client, accountId: accountId).transition(.move(edge: .trailing))
        } else {
            WelcomeBackupView(client: client, accountId: accountId) { withAnimation(.smooth) { backupDone = true } }
                .transition(.move(edge: .leading))
        }
    }
}

/// Third step: an offer to back up now, then the profile's recovery key and a first backup locked with it.
private struct WelcomeBackupView: View {
    let client: any CoreClient
    let accountId: Int
    let next: @MainActor @Sendable () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme
    @State private var stage = Stage.offer
    @State private var address: String?
    @State private var key: String?
    @State private var copied = false
    @State private var working = false
    @State private var error: String?

    private enum Stage { case offer, key, saved }

    var body: some View {
        WelcomeStep {
            WelcomeProgress(step: 3)
        } content: {
            Image(decorative: "OnboardingMinairons")
                .resizable()
                .scaledToFit()
                .frame(height: 132)
                .accessibilityHidden(true)
            Group {
                switch stage {
                case .offer: Text("Back up your profile")
                case .key: Text("Save a backup")
                case .saved: Text("Backup saved")
                }
            }
            .font(DiguesTypography.onboardingTitle)
            Group {
                switch stage {
                case .offer:
                    Text("Your profile stays only on this iPhone. You can back it up now, or anytime later in Settings > Backup.")
                case .key:
                    Text("You need two things to restore your profile: the backup file and this recovery key.")
                case .saved:
                    Text(
                        "Make sure you also keep this recovery key somewhere safe. You can view it again anytime in Settings > Backup."
                    )
                }
            }
            .font(DiguesTypography.onboardingSubtitle)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            if stage != .offer {
                keyCard.transition(.opacity)
            }
            if stage == .key {
                Text("Keep this key somewhere other than this iPhone. Next, pick where to save the file, such as Save to Files.")
                    .font(DiguesTypography.listSectionFooter)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .transition(.opacity)
            }
            if let error {
                Text(error).font(DiguesTypography.listSectionFooter).foregroundStyle(.red).multilineTextAlignment(.center)
            }
        } buttons: {
            primaryButton
            switch stage {
            case .offer: textButton("Back Up Now") { withAnimation(.smooth) { stage = .key } }
            case .key: textButton("Do This Later", action: next).disabled(working)
            // Same button area in every state, so the content stays centred on the same line.
            case .saved: textButton("Do This Later") {}.hidden()
            }
        }
        .background(Color(.systemBackground))
        .task {
            // No address or a refused Keychain write leaves Save off; Settings offers the backup again.
            guard let found = await RecoveryKey.profile(client, accountId: accountId) else { return }
            address = found
            key = RecoveryKey.key(for: found)
        }
    }

    private var keyCard: some View {
        HStack(spacing: 12) {
            // Two lines of three groups; the placeholder keeps the card's size until the key is read.
            Text(verbatim: Self.twoLines(key ?? "XXXX-XXXX-XXXX-XXXX-XXXX-XXXX"))
                .font(DiguesTypography.recoveryKey)
                .foregroundStyle(.primary)
                .lineLimit(2, reservesSpace: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .redacted(reason: key == nil ? .placeholder : [])
                .accessibilityLabel(Text("Recovery key"))
                .accessibilityValue(Text(verbatim: key ?? ""))
            Button(copied ? "Copied" : "Copy") {
                guard let key else { return }
                BackupView.copy(key)
                copied = true
            }
            .font(DiguesTypography.listRowTitle)
            .foregroundStyle(theme.accent)
            .disabled(key == nil)
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.top, 8)
    }

    @ViewBuilder private var primaryButton: some View {
        switch stage {
        case .offer:
            Button("Do This Later", action: next).buttonStyle(.primary)
        case .key:
            Button(action: save) {
                if working {
                    HStack(spacing: 8) {
                        ProgressView().tint(.white)
                        Text("Saving…")
                    }
                } else {
                    Text("Save Backup File")
                }
            }
            .buttonStyle(.primary)
            .disabled(key == nil || working || model.isSettingUp)
        case .saved:
            Button("Continue", action: next).buttonStyle(.primary)
        }
    }

    private func textButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(DiguesTypography.primaryButton).foregroundStyle(theme.accent)
                .frame(maxWidth: .infinity, minHeight: DiguesMetrics.Onboarding.primaryButtonHeight)
        }
    }

    private static func twoLines(_ key: String) -> String {
        let groups = key.split(separator: "-")
        return groups.prefix(3).joined(separator: "-") + "\n" + groups.dropFirst(3).joined(separator: "-")
    }

    private func save() {
        guard let key, let address else { return }
        working = true
        error = nil
        Task {
            do {
                // A cancelled share sheet leaves this stage as it is.
                try await BackupView.exportAndShare(model: model, accountId: accountId, key: key, address: address) {
                    withAnimation(.smooth) { stage = .saved }
                }
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}

/// Last step, over the new profile's chats: its invite QR and Invite Someone. Closing it asks for notifications.
struct WelcomeDoneView: View {
    let client: any CoreClient
    let accountId: Int
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme
    @State private var invite: String?

    var body: some View {
        WelcomeStep {
            WelcomeProgress(step: 4)
        } content: {
            Image(decorative: "OnboardingMinaironWave")
                .resizable()
                .scaledToFit()
                .frame(height: 132)
                .accessibilityHidden(true)
            Text("Your profile is ready")
                .font(DiguesTypography.onboardingTitle)
            Text("Send an invite to anyone you want to chat with.")
                .font(DiguesTypography.onboardingSubtitle)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Group {
                if let invite {
                    QRCodeImage(text: DeepLink.shareable(invite), cornerRadius: 20, quietZone: 16)
                } else {
                    // Same size and card while loading, so nothing moves when the code arrives.
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(.white)
                        .overlay {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(Color(.separator).opacity(0.4), lineWidth: 0.5)
                        }
                }
            }
            .frame(width: 180, height: 180)
            .padding(.top, 4)
        } buttons: {
            ShareLink(item: InviteLink.message(invite ?? "")) { Text("Share My Link") }
                .buttonStyle(.primary)
                .disabled(invite == nil)
            Button {
                withAnimation(.smooth) { model.finishWelcome() }
            } label: {
                Text("Not Now").font(DiguesTypography.primaryButton).foregroundStyle(theme.accent)
                    .frame(maxWidth: .infinity, minHeight: DiguesMetrics.Onboarding.primaryButtonHeight)
            }
        }
        .background(Color(.systemBackground))
        .task {
            // A failed read leaves a blank card; Settings shows the QR again.
            invite = try? await client.getChatSecurejoinQRCode(accountId: accountId)
        }
    }
}

/// Four segments at the top of each step after the welcome.
private struct WelcomeProgress: View {
    let step: Int
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...4, id: \.self) { index in
                Capsule().fill(index <= step ? theme.accent : Color(.systemFill)).frame(height: 4)
            }
        }
        .padding(.top, 8)
        .accessibilityElement()
        .accessibilityLabel("Step \(step) of 4")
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

/// One step: `top` pinned up, `buttons` pinned down within thumb reach, `content` centred in the space between.
/// The spacers shrink first on small screens.
private struct WelcomeStep<Top: View, Content: View, Buttons: View>: View {
    var centred = true
    var buttonSpacing: CGFloat = 8
    @ViewBuilder var top: Top
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(spacing: 12) {
            top
            if centred { Spacer(minLength: 0) }
            VStack(spacing: 12) { content }
                .padding(.top, centred ? 0 : 24)
            Spacer(minLength: 0)
            VStack(spacing: buttonSpacing) { buttons }
        }
        .frame(maxWidth: 500)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
    }
}
