import Chatmail
import LocalAuthentication
import PhotosUI
import SwiftUI

/// First run without a profile: welcome, name and photo, relay. `WelcomeFinishView` follows over the new profile's chats.
/// A profile kept in iCloud is offered back first.
struct WelcomeFlowView: View {
    @State private var path: [Step] = []
    // Read before the first frame, so the welcome doesn't swap for the offer once it's on screen.
    @State private var saved = ICloudProfile.all()
    @State private var name = ""
    @State private var photoPath: String?
    @State private var relay = ChatmailRelay.all[0]

    private enum Step: Hashable { case name, relay }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if saved.isEmpty {
                    WelcomeStartView { path.append(.name) }
                } else {
                    WelcomeRestoreView(saved: saved) { withAnimation(.smooth) { saved = [] } }
                }
            }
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
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var item: PhotosPickerItem?
    @State private var picksPhoto = false
    @FocusState private var focused: Bool

    private var isCompactHeight: Bool { verticalSizeClass == .compact }

    var body: some View {
        // The field takes the keyboard on appear; centring would move the content while it slides in.
        WelcomeStep(centred: false) {
            WelcomeProgress(step: 1)
        } content: {
            if isCompactHeight {
                HStack(spacing: 12) {
                    avatarButton(size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Your profile")
                            .font(DiguesTypography.onboardingTitle)
                        Text("Choose a name and an optional photo. People you chat with will see them.")
                            .font(DiguesTypography.onboardingSubtitle)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                avatarButton(size: 96)
                Text("Your profile")
                    .font(DiguesTypography.onboardingTitle)
                Text("Choose a name and an optional photo. People you chat with will see them.")
                    .font(DiguesTypography.onboardingSubtitle)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            TextField("Name", text: $name)
                .font(DiguesTypography.listRowTitle)
                .textContentType(.name)
                .autocorrectionDisabled()
                .submitLabel(.continue)
                .focused($focused)
                .onSubmit { if canContinue { next() } }
                .padding(.horizontal, isCompactHeight ? 12 : 14)
                .padding(.vertical, isCompactHeight ? 9 : 14)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.top, isCompactHeight ? 0 : 8)
        } buttons: {
            Button("Continue", action: next)
                .buttonStyle(.primary)
                .disabled(!canContinue)
        }
        .onAppear { focused = true }
        // On the whole step, so rotating while it is open keeps it.
        .photosPicker(isPresented: $picksPhoto, selection: $item, matching: .images)
        .onChange(of: item) { _, picked in
            guard let picked else { return }
            Task { await load(picked) }
        }
    }

    private func avatarButton(size: CGFloat) -> some View {
        Button {
            picksPhoto = true
        } label: {
            WelcomeAvatar(name: name, photoPath: photoPath, size: size)
        }
        .accessibilityLabel("Choose Photo")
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
    let size: CGFloat
    @Environment(\.diguesTheme) private var theme

    private var glyphSize: CGFloat { size == 96 ? 40 : (size * 40 / 96).rounded() }
    private var badgeSize: CGFloat { size == 96 ? 30 : 22 }
    private var badgeGlyphSize: CGFloat { size == 96 ? 13 : 10 }

    var body: some View {
        ZStack {
            if let photoPath, let image = UIImage.downsampled(contentsOfFile: photoPath, maxPixelSize: 300) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                theme.accentFill
                if let initial = name.trimmingCharacters(in: .whitespaces).first {
                    Text(String(initial).uppercased()).font(DiguesSystemFont.font(size: glyphSize, weight: .semibold))
                        .foregroundStyle(.white)
                } else {
                    Image(systemName: "person.fill").font(.system(size: glyphSize)).foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "camera.fill")
                .font(.system(size: badgeGlyphSize, weight: .semibold))
                .foregroundStyle(theme.accent)
                .frame(width: badgeSize, height: badgeSize)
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
            Link("Privacy Policy", destination: SettingsView.privacyPolicyURL)
                .font(DiguesTypography.listSectionFooter)
                .foregroundStyle(theme.accent)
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

/// The steps over the new profile's chats: iCloud, then its invite.
struct WelcomeFinishView: View {
    let client: any CoreClient
    let accountId: Int
    @State private var backupDone = false

    var body: some View {
        if backupDone {
            WelcomeDoneView(client: client, accountId: accountId).transition(.move(edge: .trailing))
        } else {
            WelcomeICloudView(client: client, accountId: accountId) { withAnimation(.smooth) { backupDone = true } }
                .transition(.move(edge: .leading))
        }
    }
}

/// Third step: one choice, keep the profile in iCloud or not. The backup file stays in Settings > Backup.
private struct WelcomeICloudView: View {
    let client: any CoreClient
    let accountId: Int
    let next: @MainActor @Sendable () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme
    @State private var working = false
    @State private var error: String?

    var body: some View {
        WelcomeStep {
            WelcomeProgress(step: 3)
        } content: {
            Image(decorative: "OnboardingMinairons")
                .resizable()
                .scaledToFit()
                .frame(height: 132)
                .accessibilityHidden(true)
            Text("Keep your profile in iCloud?")
                .font(DiguesTypography.onboardingTitle)
                .multilineTextAlignment(.center)
            Text(
                "If you lose or replace this iPhone, Digues can bring your profile back on the new one, so people can still reach you."
            )
            .font(DiguesTypography.onboardingSubtitle)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Image(systemName: "lock.icloud")
                    .font(DiguesTypography.listRowTitle)
                    .foregroundStyle(theme.accent)
                    .accessibilityHidden(true)
                Text("Your profile, chats, and media are encrypted before they are saved to iCloud Drive.")
                    .font(DiguesTypography.listRowTitle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.top, 8)
            Text("Anyone who can get into your Apple Account could also use your profile.")
                .font(DiguesTypography.listSectionFooter)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let error {
                Text(error).font(DiguesTypography.listSectionFooter).foregroundStyle(.red).multilineTextAlignment(.center)
            }
        } buttons: {
            Button(action: save) {
                if working { ProgressView().tint(.white) } else { Text("Save to iCloud") }
            }
            .buttonStyle(.primary)
            .disabled(working)
            Button(action: next) {
                Text("Not Now").font(DiguesTypography.primaryButton).foregroundStyle(theme.accent)
                    .frame(maxWidth: .infinity, minHeight: DiguesMetrics.Onboarding.primaryButtonHeight)
            }
            .disabled(working)
        }
        .background(Color(.systemBackground))
    }

    private func save() {
        working = true
        error = nil
        Task {
            do {
                if try await model.backUpToICloud(accountId: accountId) { return next() }
                error = ICloudProfile.refusedMessage
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}

/// First run with profiles kept in iCloud: bring one back, or start a new one.
private struct WelcomeRestoreView: View {
    let saved: [ICloudProfile.Saved]
    let createNew: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme
    @State private var selection: String?
    @State private var working = false
    @State private var error: String?

    var body: some View {
        WelcomeStep {
            EmptyView()
        } content: {
            Image(decorative: "OnboardingMinaironWave")
                .resizable()
                .scaledToFit()
                .frame(height: 132)
                .accessibilityHidden(true)
            Text("Welcome back")
                .font(DiguesTypography.onboardingTitle)
            Text("Digues found your profile in iCloud.")
                .font(DiguesTypography.onboardingSubtitle)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            VStack(spacing: 8) {
                ForEach(saved) { profile in
                    Button {
                        selection = profile.id
                    } label: {
                        row(profile, selected: profile.id == chosen?.id)
                    }
                    .buttonStyle(.plain)
                    .allowsHitTesting(!working && saved.count > 1)
                }
            }
            .padding(.top, 8)
            Text(
                chosen?.isLegacy == true
                    ? String(
                        localized:
                            "This iCloud profile uses an older format. Open Digues on your other device and turn on iCloud Backup again, or link your device."
                    )
                    : String(
                        localized:
                            "Digues will restore your profile, chats, and media from your encrypted iCloud Drive backup."
                    )
            )
            .font(DiguesTypography.listSectionFooter)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            if let error {
                Text(error).font(DiguesTypography.listSectionFooter).foregroundStyle(.red).multilineTextAlignment(.center)
            }
        } buttons: {
            Button(action: restore) {
                if working { ProgressView().tint(.white) } else { Text("Use This Profile") }
            }
            .buttonStyle(.primary)
            .disabled(working || model.isSettingUp || chosen?.isLegacy == true)
            Button(action: createNew) {
                Text("Create a New Profile").font(DiguesTypography.primaryButton).foregroundStyle(theme.accent)
                    .frame(maxWidth: .infinity, minHeight: DiguesMetrics.Onboarding.primaryButtonHeight)
            }
            .disabled(working)
            // QR, pasted code or backup file, without passing through Create a New Profile.
            WelcomeSecondaryLink("Use Another Profile") { SecondDeviceView() }
                .disabled(working)
        }
        .toolbarVisibility(.hidden, for: .navigationBar)
    }

    private var chosen: ICloudProfile.Saved? { saved.first { $0.id == selection } ?? saved.first }

    private func row(_ profile: ICloudProfile.Saved, selected: Bool) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: profile.name.first.map { String($0).uppercased() } ?? "?")
                .font(DiguesTypography.listRowTitle)
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(theme.accentFill, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: profile.name.isEmpty ? profile.address : profile.name)
                    .font(DiguesTypography.listRowTitle)
                    .foregroundStyle(.primary)
                Text(verbatim: profile.address)
                    .font(DiguesTypography.listSectionFooter)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if profile.hasValidBackupDate {
                    Text("Backed up \(ICloudProfile.formattedBackupDate(profile.updatedAt))")
                        .font(DiguesTypography.listSectionFooter)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if saved.count > 1 {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? theme.accent : Color.secondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityAddTraits(selected && saved.count > 1 ? .isSelected : [])
    }

    private func restore() {
        guard let chosen else { return }
        working = true
        error = nil
        Task {
            do {
                try await model.restoreFromICloud(chosen)
            } catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) {
                // The person said no: the screen stays as it was.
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
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...4, id: \.self) { index in
                Capsule().fill(index <= step ? theme.accent : Color(.systemFill)).frame(height: 4)
            }
        }
        .padding(.top, verticalSizeClass == .compact ? 0 : 8)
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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    var centred = true
    var buttonSpacing: CGFloat = 8
    @ViewBuilder var top: Top
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons

    private var isCompactHeight: Bool { verticalSizeClass == .compact }

    var body: some View {
        VStack(spacing: isCompactHeight ? 6 : 12) {
            top
            if centred {
                Spacer(minLength: 0)
                VStack(spacing: isCompactHeight ? 6 : 12) { content }
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    VStack(spacing: isCompactHeight ? 6 : 12) { content }
                        .padding(.top, dynamicTypeSize.isAccessibilitySize || isCompactHeight ? 0 : 24)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            VStack(spacing: buttonSpacing) { buttons }
        }
        .frame(maxWidth: 500)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.bottom, isCompactHeight ? 4 : 8)
    }
}
