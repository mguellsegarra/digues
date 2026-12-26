import AVFoundation
import Chatmail
import CoreLocation
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Attachment menu: a bottom sheet with the photo grid (camera first, numbered selection),
/// a floating Gallery/File/App tab bar that turns into a caption field and send button once something is selected.
struct AttachmentSheet: View {
    /// Returns false on failure.
    /// Returns the attachments not sent; empty means all went out.
    let onSend: ([OutgoingAttachment], String?) async -> [OutgoingAttachment]

    enum Tab: Hashable { case gallery, file, contact, app, location, entry(UUID) }
    /// The profile whose apps the App tab lists; nil hides the tab.
    var appsAccountId: Int?
    var contactsClient: (any CoreClient)?
    var ownProfile: Profile?
    var makeVCard: (Int) async throws -> String = { _ in throw URLError(.unsupportedURL) }
    var loadRecentApps: () async -> [ChatMessage] = { [] }
    var fetchApp: AppCatalogue.Fetch = { _, _ in throw URLError(.unsupportedURL) }
    var onSendPoll: (OutgoingAttachment, PollDraft) async -> Bool = { _, _ in false }
    /// The chat the App tab's send button names.
    var appsChatName = ""
    /// The chat a place or live location goes to; nil hides the Location tab.
    var locationChat: LocationSharing.ChatKey?
    var onSendLocation: (CLLocationCoordinate2D) async -> Bool = { _ in false }
    var confirmSpoilerSend: () async -> Bool = { true }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme
    @State private var library: PhotoLibrary
    @State private var tab = Tab.gallery
    /// Local identifiers in selection order; the order gives the check numbers.
    @State private var selection: [String] = []
    /// Per-asset concealment (Spoiler or View Once); kept across deselect/reselect so reordering never uncovers a photo.
    @State private var concealments: [String: MediaConcealment] = [:]
    /// Concealment for the PhotosUI fallback picker (when PhotoKit isn't active).
    @State private var fallbackConcealment: MediaConcealment = .none
    @State private var showsSelectedOnly = false
    /// PhotosUI fallback while the app lacks NSPhotoLibraryUsageDescription.
    @State private var pickerItems: [PhotosPickerItem] = []
    /// What a partly failed send of the selection left; Send retries only these. A new selection starts over.
    @State private var unsent: [OutgoingAttachment]?
    /// What a failed send from the File tab or the camera left; the alert's Retry sends only these.
    @State private var retryItems: [OutgoingAttachment] = []
    @State private var retryWithCaption = true
    @State private var galleryFileItems: [PhotosPickerItem] = []
    @State private var caption = ""
    @State private var isSending = false
    /// Loaded with the sheet, so the App tab draws its whole layout on its first frame.
    @State private var recentApps: [ChatMessage]?
    @State private var pollDraft = PollDraft.empty
    @State private var showsFileImporter = false
    private struct Review: Identifiable {
        let id = UUID()
        let items: [OutgoingAttachment]
        let fromCamera: Bool
    }
    @State private var review: Review?
    /// The grid's items when a photo was opened, and that photo; the gallery pages through them.
    private struct GalleryStart: Identifiable {
        let id: String
        let assets: AnyRandomAccessCollection<PHAsset>
    }
    @State private var opened: GalleryStart?
    /// The photo on screen in the gallery; its cell takes the closing zoom.
    @State private var galleryPage: String?
    @State private var showsCamera = false
    @State private var pendingCameraResult: CameraPicker.Result?
    @State private var showsSystemPicker = false
    @State private var showsError = false
    /// The wider horizontal safe area inset of the sheet, used to keep centred chrome clear of side strips.
    @State private var maxHorizontalSafeInset: CGFloat = 0
    @State private var detent = PresentationDetent.fraction(0.75)
    /// Grid scroll distance from rest; drives the top edge effect.
    @State private var gridOffset: CGFloat = 0
    @FocusState private var captionFocused: Bool
    @Namespace private var photos
    @Namespace private var tabLens
    @State private var barScroll = ScrollPosition(x: 0)
    /// The scrolling bar's last geometry, outside observation so scrolling doesn't redraw the sheet.
    @State private var barGeometry = BarGeometry()
    @MainActor private final class BarGeometry { var latest: ScrollGeometry? }

    /// 16 top + 44 buttons + 8 bottom; the grid scrolls beneath it.
    static let headerHeight: CGFloat = 68

    /// `library` is one the chat prepared before presenting the sheet (its first thumbnails already decoded).
    init(
        library: PhotoLibrary? = nil, caption: String = "", locationChat: LocationSharing.ChatKey? = nil,
        onSendLocation: @escaping (CLLocationCoordinate2D) async -> Bool = { _ in false },
        appsAccountId: Int? = nil, appsChatName: String = "",
        contactsClient: (any CoreClient)? = nil, ownProfile: Profile? = nil,
        makeVCard: @escaping (Int) async throws -> String = { _ in throw URLError(.unsupportedURL) },
        loadRecentApps: @escaping () async -> [ChatMessage] = { [] },
        fetchApp: @escaping AppCatalogue.Fetch = { _, _ in throw URLError(.unsupportedURL) },
        onSendPoll: @escaping (OutgoingAttachment, PollDraft) async -> Bool = { _, _ in false },
        confirmSpoilerSend: @escaping () async -> Bool = { true },
        onSend: @escaping ([OutgoingAttachment], String?) async -> [OutgoingAttachment]
    ) {
        self.onSend = onSend
        self.confirmSpoilerSend = confirmSpoilerSend
        _caption = State(initialValue: caption)
        self.locationChat = locationChat
        self.onSendLocation = onSendLocation
        self.appsAccountId = appsAccountId
        self.appsChatName = appsChatName
        self.contactsClient = contactsClient
        self.ownProfile = ownProfile
        self.makeVCard = makeVCard
        self.loadRecentApps = loadRecentApps
        self.fetchApp = fetchApp
        self.onSendPoll = onSendPoll
        _library = State(initialValue: library ?? PhotoLibrary())
    }

    private let usesPhotoKit = PhotoLibrary.hasUsageDescription
    private var sheetBackground: Color {
        tab == .gallery || tab == .contact ? theme.list.plainBackground : theme.list.blocksBackground
    }
    private var selectedCount: Int { usesPhotoKit ? selection.count : pickerItems.count }

    /// The apps chosen for the bar; read when the sheet draws, so its first frame has every tab.
    private var barEntries: [AttachmentBar.Entry] { appsAccountId == nil ? [] : AttachmentBar.shared.entries }
    private var selectedEntry: AttachmentBar.Entry? {
        guard case .entry(let id) = tab else { return nil }
        return barEntries.first { $0.id == id }
    }
    private var isPollTab: Bool { selectedEntry?.isPoll == true }
    private var isSelecting: Bool { tab == .gallery && selectedCount > 0 }
    private var allSelectedAreSpoilers: Bool {
        usesPhotoKit
            ? (!selection.isEmpty && selection.allSatisfy { concealments[$0] == .spoiler })
            : fallbackConcealment == .spoiler
    }
    private var allSelectedAreViewOnce: Bool {
        usesPhotoKit
            ? (!selection.isEmpty && selection.allSatisfy { concealments[$0] == .viewOnce })
            : fallbackConcealment == .viewOnce
    }
    private var anySelectedIsHidden: Bool {
        usesPhotoKit
            ? selection.contains { (concealments[$0] ?? .none).isHidden }
            : fallbackConcealment.isHidden
    }

    /// The edge fades in past 5pt of scroll and turns dark (white title) past 30pt.
    private var topEdgeVisible: Bool { tab == .gallery && gridOffset >= 5 }
    private var isDarkBar: Bool { tab == .gallery && gridOffset >= 30 && !showsSelectedOnly }

    var body: some View {
        ZStack(alignment: .top) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            topEdge
            header
        }
        .onGeometryChange(for: CGFloat.self) {
            max($0.safeAreaInsets.leading, $0.safeAreaInsets.trailing)
        } action: {
            maxHorizontalSafeInset = $0
        }
        .overlay(alignment: .bottom) {
            ZStack(alignment: .bottom) {
                if tab == .gallery || tab == .app || isPollTab || tab == .contact {
                    bottomEdge
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
                }
                Group {
                    if isSelecting {
                        // Stays inside the horizontal safe area so Send never lands under a side strip or notch.
                        captionPanel
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .ignoresSafeArea(.container, edges: .bottom)
                            .transition(.opacity)
                    } else {
                        tabBar
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .ignoresSafeArea(.keyboard, edges: .bottom)
                            .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: isSelecting)
            }
        }
        .background(sheetBackground)
        // The initial top inset is floor(height * 0.2488); scrolling the grid up expands to full height.
        .presentationDetents([.fraction(0.75), .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .presentationBackground(sheetBackground)
        .interactiveDismissDisabled(isSending)
        .task { if usesPhotoKit { await library.start() } }
        .task { if appsAccountId != nil { recentApps = await loadRecentApps() } }
        .onDisappear { library.stop() }
        .fileImporter(isPresented: $showsFileImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            send {
                var copies: [OutgoingAttachment] = []
                for url in urls { copies.append(try await AttachmentExport.copyDocument(url)) }
                return copies
            }
        }
        .onChange(of: selection) { unsent = nil }
        .onChange(of: pickerItems) { unsent = nil }
        .onChange(of: galleryFileItems) { _, items in
            guard !items.isEmpty else { return }
            galleryFileItems = []
            send { try await load(items, asFile: true) }
        }
        .fullScreenCover(item: $review) { review in
            PastedMediaSheet(
                prepared: review.items, caption: caption, fromCamera: review.fromCamera,
                confirmSpoilerSend: confirmSpoilerSend
            ) { items, caption in
                let rest = await onSend(items, caption)
                // Closing the sheet takes the cover with it in one animation; closing both waits for the cover first.
                if rest.isEmpty {
                    dismiss()
                } else if rest.count < items.count {
                    selection = []
                    pickerItems = []
                }
                return rest
            }
        }
        .fullScreenCover(item: $opened) { start in
            MediaPickerGallery(
                assets: start.assets, start: start.id, imageManager: library.imageManager, thumbnails: library.thumbnails,
                selected: selectedAssets, concealments: $concealments, caption: $caption, onToggle: toggle,
                onPageChange: { galleryPage = $0 }, confirmSpoilerSend: confirmSpoilerSend
            ) { items, caption in
                let rest = await onSend(items, caption)
                if rest.isEmpty {
                    dismiss()
                }
                return rest
            }
            .navigationTransition(.zoom(sourceID: galleryPage ?? start.id, in: photos))
        }
        .fullScreenCover(
            isPresented: $showsCamera,
            onDismiss: {
                guard let result = pendingCameraResult else { return }
                pendingCameraResult = nil
                sendCaptured(result)
            }
        ) {
            CameraPicker { result in
                pendingCameraResult = result
                showsCamera = false
            }
            .ignoresSafeArea()
        }
        .alert("Couldn't send", isPresented: $showsError) {
            if !retryItems.isEmpty {
                Button("Retry") {
                    let items = retryItems
                    send(withCaption: retryWithCaption) { items }
                }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text("The attachment could not be prepared. Try again.")
        }
    }

    // MARK: - Edge effects

    /// Top edge effect: 77pt; sheet colour at 0.8 near the top, black 0.48 with blur 12 past 30pt.
    private var topEdge: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).mask(DiguesEdgeGradient.darkTop).opacity(isDarkBar ? 1 : 0)
            DiguesEdgeGradient.darkTop.opacity(0.48).opacity(isDarkBar ? 1 : 0)
            DiguesEdgeGradient.gradient(sheetBackground, solidAt: .top).opacity(isDarkBar ? 0 : 0.8)
        }
        .frame(height: 77)
        .ignoresSafeArea(.container, edges: .horizontal)
        .opacity(topEdgeVisible ? 1 : 0)
        .animation(.easeInOut(duration: 0.5), value: topEdgeVisible)
        .animation(.easeInOut(duration: 0.5), value: isDarkBar)
        .allowsHitTesting(false)
    }

    /// Bottom edge effect: 88pt blurred fade of the sheet colour at 0.65 behind the panels.
    private var bottomEdge: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).mask(DiguesEdgeGradient.gradient(.black, solidAt: .bottom))
            if !showsSelectedOnly { DiguesEdgeGradient.gradient(sheetBackground, solidAt: .bottom).opacity(0.65) }
        }
        .frame(height: 88)
        .allowsHitTesting(false)
    }

    // MARK: - Header

    private var header: some View {
        ZStack {
            // Centred in the full sheet width; the 16pt + wider side inset is mirrored on both sides so long titles
            // stay centred and clear of the close/trailing buttons.
            title
                .padding(.horizontal, 16 + maxHorizontalSafeInset)
                .frame(maxWidth: .infinity)
                .ignoresSafeArea(.container, edges: .horizontal)
            HStack {
                glassButton("xmark", label: String(localized: "Close")) { dismiss() }
                Spacer()
                if isPollTab {
                    Button {
                        sendInlinePoll()
                    } label: {
                        Text("Send")
                            .font(DiguesSystemFont.font(size: 16, weight: .semibold))
                            .foregroundStyle(pollDraft.canSend ? .white : theme.list.secondaryText)
                            .padding(.horizontal, 16)
                            .frame(height: 44)
                            .diguesGlassPill(
                                pollDraft.canSend ? .tinted(theme.accentFill) : .panel,
                                interactive: pollDraft.canSend)
                    }
                    .buttonStyle(.plain)
                    .disabled(!pollDraft.canSend || isSending)
                    .transition(.scale.combined(with: .opacity))
                } else if isSelecting {
                    Menu {
                        Button {
                            toggleSelectionConcealment(.spoiler)
                        } label: {
                            Label(
                                allSelectedAreSpoilers ? "Remove Spoiler" : "Hide with Spoiler",
                                systemImage: allSelectedAreSpoilers ? "eye" : "eye.slash")
                        }
                        .disabled(unsent != nil)
                        Button {
                            toggleSelectionConcealment(.viewOnce)
                        } label: {
                            Label(
                                allSelectedAreViewOnce ? "Remove View Once" : "View Once",
                                systemImage: allSelectedAreViewOnce ? "1.circle.fill" : "1.circle")
                        }
                        .disabled(unsent != nil)
                        Button {
                            send(asFile: true)
                        } label: {
                            Label(selectedCount > 1 ? "Send as Files" : "Send as File", systemImage: "doc")
                        }
                        .disabled(anySelectedIsHidden)
                    } label: {
                        glassIcon("ellipsis")
                    }
                    .accessibilityLabel("More")
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 16)
        .padding(.bottom, 8)
        .frame(height: Self.headerHeight)
        .animation(.spring(duration: 0.3), value: isSelecting)
    }

    private var titleColor: Color { isDarkBar ? .white : theme.list.primaryText }

    @ViewBuilder private var title: some View {
        if tab == .file {
            Text("File").font(DiguesTypography.navTitle).foregroundStyle(titleColor)
        } else if tab == .contact {
            Text("Contact").font(DiguesTypography.navTitle).foregroundStyle(titleColor)
        } else if tab == .app {
            Text("Apps").font(DiguesTypography.navTitle).foregroundStyle(titleColor)
        } else if tab == .location {
            Text("Location").font(DiguesTypography.navTitle).foregroundStyle(titleColor)
        } else if let entry = selectedEntry {
            if entry.isPoll {
                Text("New Poll").font(DiguesTypography.navTitle).foregroundStyle(titleColor)
            } else {
                // Clear of the 44pt glass buttons on both sides.
                Text(verbatim: entry.name).font(DiguesTypography.navTitle).foregroundStyle(titleColor).lineLimit(1)
                    .padding(.horizontal, 52)
            }
        } else if usesPhotoKit && selectedCount > 0 {
            // "All | N Selected" segments; the second shows only the picked items.
            HStack(spacing: 0) {
                segment(String(localized: "All"), isOn: !showsSelectedOnly) { showsSelectedOnly = false }
                segment(String(localized: "\(selectedCount) Selected"), isOn: showsSelectedOnly) { showsSelectedOnly = true }
            }
            .padding(3)
            .diguesGlassPill(.panel)
        } else if usesPhotoKit && showsAlbumMenu {
            albumMenu
        } else {
            Text("Recents").font(DiguesTypography.navTitle).foregroundStyle(titleColor)
        }
    }

    /// While albums are still being counted, a non-empty library keeps the chevron it will almost surely have.
    private var showsAlbumMenu: Bool { library.albums.map { $0.count > 1 } ?? !library.assets.isEmpty }

    /// Picker title: title with the expand chevron opens the album list.
    private var albumMenu: some View {
        Menu {
            ForEach(library.albums ?? [], id: \.collection.localIdentifier) { album in
                Button {
                    library.select(album.collection)
                } label: {
                    Text(PhotoLibrary.title(album.collection))
                    Text(album.count, format: .number)
                }
            }
        } label: {
            HStack(spacing: 1) {
                Text(PhotoLibrary.title(library.album)).font(DiguesTypography.navTitle).foregroundStyle(titleColor).lineLimit(1)
                // Expand chevron: 24pt canvas, primary text at 0.4 (white at 0.5 on the dark bar), 1pt below centre.
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(isDarkBar ? .white.opacity(0.5) : theme.list.primaryText.opacity(0.4))
                    .frame(width: 24, height: 24)
                    .offset(y: 1)
            }
            .contentShape(Rectangle())  // title + chevron are centred together
        }
        .accessibilityLabel("Album: \(PhotoLibrary.title(library.album))")
        .onChange(of: library.album) { gridOffset = 0 }
    }

    private func segment(_ text: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(DiguesSystemFont.font(size: 15, weight: .semibold, monospacedDigit: true))
                .foregroundStyle(theme.list.primaryText)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background { if isOn { Capsule().fill(theme.list.primaryText.opacity(0.1)) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func glassButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { glassIcon(icon) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }

    private func glassIcon(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(theme.list.primaryText)
            .frame(width: 44, height: 44)
            .diguesGlassCircle(.panel, interactive: true)
    }

    // MARK: - Content

    @ViewBuilder private var content: some View {
        switch tab {
        case .gallery: gallery
        case .file: fileTab.padding(.top, Self.headerHeight)
        case .contact:
            if let appsAccountId, let contactsClient {
                ContactPickerTab(
                    client: contactsClient, accountId: appsAccountId, ownProfile: ownProfile, isSending: isSending
                ) { contactId in
                    send(withCaption: false) {
                        let text = try await makeVCard(contactId)
                        return [try await AttachmentExport.writeVCard(text)]
                    }
                }
                .padding(.top, Self.headerHeight)
                .contentMargins(.top, 4, for: .scrollContent)
                .contentMargins(.bottom, Self.tabBarHeight, for: .scrollContent)
            }
        case .app:
            if let appsAccountId {
                AppPickerTab(
                    accountId: appsAccountId, chatName: appsChatName, recent: recentApps, fetch: fetchApp, isSending: isSending,
                    onPick: pickApp
                )
                .padding(.top, Self.headerHeight)
                // The last rows scroll clear of the floating tab bar.
                .contentMargins(.top, 4, for: .scrollContent)
                .contentMargins(.bottom, Self.tabBarHeight, for: .scrollContent)
            }
        case .location:
            if let locationChat {
                // The map runs under the floating header, like the photo grid.
                LocationTab(
                    accountId: locationChat.accountId, chatId: locationChat.chatId, onSendPlace: onSendLocation,
                    topInset: Self.headerHeight)
            }
        case .entry:
            if let entry = selectedEntry {
                if entry.isPoll {
                    PollFormContent(draft: $pollDraft, isSending: isSending)
                        .padding(.top, Self.headerHeight)
                        .clipped()
                        .contentMargins(.top, 4, for: .scrollContent)
                        .contentMargins(.bottom, Self.tabBarHeight, for: .scrollContent)
                } else {
                    appPage(entry)
                }
            }
        }
    }

    /// An app from the bar: its icon, name and tagline, and the button that names the chat.
    private func appPage(_ entry: AttachmentBar.Entry) -> some View {
        ScrollView {
            appCard(entry)
        }
        .padding(.top, Self.headerHeight)
        // Large text scrolls clear of the floating tab bar.
        .contentMargins(.bottom, Self.tabBarHeight, for: .scrollContent)
    }

    private func appCard(_ entry: AttachmentBar.Entry) -> some View {
        VStack(spacing: 16) {
            WebxdcIcon(image: AttachmentBar.shared.iconImage(entry), name: entry.name, size: 72)
            VStack(spacing: 4) {
                Text(verbatim: entry.name).font(DiguesFont(size: 20, weight: .semibold)).foregroundStyle(theme.list.primaryText)
                if !entry.summary.isEmpty {
                    Text(verbatim: entry.summary).font(DiguesFont(size: 15)).foregroundStyle(theme.list.secondaryText)
                }
            }
            .multilineTextAlignment(.center)
            Button {
                guard let file = AttachmentBar.shared.fileURL(entry) else { return }
                // The caption field belongs to the gallery: an app goes without it, and the composer keeps its draft.
                send(withCaption: false) { [try await AttachmentBar.outgoing(file)] }
            } label: {
                Text("Send to \(appsChatName)").lineLimit(1)
            }
            .buttonStyle(.primary)
            .disabled(isSending)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var gallery: some View {
        if !usesPhotoKit {
            // shortcut: system picker until the app has NSPhotoLibraryUsageDescription; then the PhotoKit grid below.
            VStack(spacing: 16) {
                Text(pickerItems.isEmpty ? "Choose photos and videos to send." : "\(pickerItems.count) selected")
                    .font(DiguesSystemFont.font(size: 15))
                    .foregroundStyle(theme.list.secondaryText)
                Button {
                    showsSystemPicker = true
                } label: {
                    Text(pickerItems.isEmpty ? "Choose from Library" : "Change Selection")
                        .font(DiguesSystemFont.font(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 24)
                        .frame(height: 52)
                        .diguesGlassPill(.tinted(theme.accentFill), interactive: true)
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, Self.headerHeight)
            .photosPicker(
                isPresented: $showsSystemPicker, selection: $pickerItems, selectionBehavior: .ordered,
                matching: .any(of: [.images, .videos]), photoLibrary: .shared())
        } else {
            switch library.status {
            case .authorized, .limited:
                MediaPickerGrid(
                    assets: showsSelectedOnly ? AnyRandomAccessCollection(selectedAssets) : library.assets,
                    imageManager: library.imageManager,
                    thumbnails: library.thumbnails,
                    selection: selection,
                    concealments: concealments,
                    showsCamera: !showsSelectedOnly && library.album == nil,
                    isCameraPreviewActive: !showsCamera && opened == nil && review == nil,
                    showsLimitedBanner: library.status == .limited && !showsSelectedOnly,
                    topInset: Self.headerHeight,
                    photos: photos,
                    onOpen: { asset in
                        galleryPage = asset.localIdentifier
                        opened = GalleryStart(
                            id: asset.localIdentifier,
                            assets: showsSelectedOnly ? AnyRandomAccessCollection(selectedAssets) : library.assets)
                    },
                    onToggle: { toggle($0.localIdentifier) },
                    onCamera: { if CameraPicker.isAvailable { showsCamera = true } },
                    onScroll: { gridOffset = $0 }
                )
                .id(library.album?.localIdentifier)  // a new album starts at the top
                .ignoresSafeArea(.container, edges: .horizontal)
            case .notDetermined:
                Color.clear
            default:
                MediaAccessPlaceholder().padding(.top, Self.headerHeight)
            }
        }
    }

    private var selectedAssets: [PHAsset] { library.assets(withIdentifiers: selection) }

    private func toggle(_ id: String) {
        DiguesHaptics.tap()
        if let index = selection.firstIndex(of: id) {
            selection.remove(at: index)
            if selection.isEmpty { showsSelectedOnly = false }
        } else {
            selection.append(id)
        }
    }

    /// File tab: pick photos to send uncompressed, or any file from Files.
    private var fileTab: some View {
        List {
            Section {
                let accent = theme.accent
                PhotosPicker(selection: $galleryFileItems, matching: .any(of: [.images, .videos]), photoLibrary: .shared()) {
                    Self.fileRow(String(localized: "Select from Gallery"), icon: "photo.on.rectangle", accent: accent)
                }
                Button {
                    showsFileImporter = true
                } label: {
                    Self.fileRow(String(localized: "Select from Files"), icon: "folder", accent: theme.accent)
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .disabled(isSending)
    }

    private nonisolated static func fileRow(_ title: String, icon: String, accent: Color) -> some View {
        Label {
            Text(title).font(DiguesSystemFont.font(size: 17)).foregroundStyle(accent)
        } icon: {
            Image(systemName: icon).foregroundStyle(accent)
        }
    }

    // MARK: - Bottom panel

    private var tabs: [Tab] {
        Tab.order(
            entries: barEntries.map(\.id), contact: appsAccountId != nil && contactsClient != nil,
            location: locationChat != nil, app: appsAccountId != nil)
    }

    /// Floating glass tab capsule: 62pt tall, 80pt per tab, Liquid Lens behind the selection.
    /// From seven tabs it spans the sheet less 22pt a side and scrolls.
    @ViewBuilder private var tabBar: some View {
        let tabs = tabs
        if AttachmentTabBarLayout.scrolls(count: tabs.count) {
            ScrollView(.horizontal) {
                HStack(spacing: AttachmentTabBarLayout.pitch - AttachmentTabBarLayout.buttonWidth) {
                    ForEach(tabs, id: \.self) { tabButton($0, scrolls: true).frame(width: AttachmentTabBarLayout.buttonWidth) }
                }
            }
            .scrollIndicators(.hidden)
            .scrollPosition($barScroll)
            .onScrollGeometryChange(for: ScrollGeometry.self, of: { $0 }) { _, geometry in barGeometry.latest = geometry }
            .clipShape(Capsule())
            .padding(3)
            .frame(height: 62)
            .containerRelativeFrame(.horizontal) { width, _ in max(0, width - 44 - 2 * maxHorizontalSafeInset) }
            .diguesGlassPill(.panel)
            .padding(.bottom, 22)  // glass panel inset
            .animation(DiguesMotion.tabLiquidLens, value: tab)
            .onChange(of: tab) { _, selected in
                guard let index = tabs.firstIndex(of: selected), let geometry = barGeometry.latest,
                    let x = AttachmentTabBarLayout.scrollTarget(
                        index: index, count: tabs.count, offset: geometry.contentOffset.x,
                        viewport: geometry.containerSize.width)
                else { return }
                withAnimation(.spring(duration: 0.4)) { barScroll.scrollTo(x: x) }
            }
        } else {
            HStack(spacing: 0) {
                ForEach(tabs, id: \.self) { tabButton($0) }
            }
            .padding(3)
            .frame(width: AttachmentTabBarLayout.staticWidth(count: tabs.count), height: 62)
            .diguesGlassPill(.panel)
            .padding(.bottom, 22)  // glass panel inset
            .animation(DiguesMotion.tabLiquidLens, value: tab)
        }
    }

    /// The tab bar with its bottom inset.
    private static let tabBarHeight: CGFloat = 62 + 22

    /// A scrolling bar cuts long names short, like the reference; the fixed one shrinks them a little first.
    private func tabButton(_ value: Tab, scrolls: Bool = false) -> some View {
        let isOn = tab == value
        return Button {
            tab = value
        } label: {
            AttachmentTabLabel(tab: value, entries: barEntries, isOn: isOn, scrolls: scrolls)
                .foregroundStyle(isOn ? theme.chrome.tabBarLabelSelected : theme.chrome.tabBarLabelUnselected)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if isOn {
                        Capsule().fill(theme.list.primaryText.opacity(0.08)).matchedGeometryEffect(id: "lens", in: tabLens)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// The caption field keeps the send capsule 3pt inside its
    /// right end. Insets: 28pt sides and bottom; 16pt sides and 8pt above the keyboard while typing.
    private var captionPanel: some View {
        let row = ComposerTextView.singleLineHeight(ComposerTextView.font(dynamicTypeSize))
        return HStack(alignment: .bottom, spacing: 0) {
            TextField("Add a caption...", text: $caption, axis: .vertical)
                .font(DiguesTypography.composerInput())
                .lineLimit(1...6)
                .focused($captionFocused)
                .padding(.leading, 13)
                .padding(.trailing, 14)
                .padding(.vertical, 9)
                .frame(minHeight: row)
            Button {
                send(asFile: false)
            } label: {
                ZStack {
                    if isSending {
                        ProgressView().tint(theme.composer.sendButtonIcon)
                    } else {
                        Image(systemName: "arrow.up").font(.system(size: 17, weight: .bold))
                    }
                }
                .foregroundStyle(theme.composer.sendButtonIcon)
                .frame(width: 40, height: row - 6)
                .diguesGlassPill(.tinted(theme.composer.sendButtonBackground), interactive: true)
            }
            .buttonStyle(.plain)
            .disabled(isSending)
            .padding(3)
            .accessibilityLabel("Send \(selectedCount)")
        }
        .diguesGlass(.panel, in: RoundedRectangle(cornerRadius: floor(row / 2), style: .continuous), interactive: true)
        .padding(.horizontal, captionFocused ? 16 : 28)
        .padding(.bottom, captionFocused ? 8 : 28)
        .animation(.spring(duration: 0.4, bounce: 0), value: captionFocused)
    }

    // MARK: - Sending

    private func pickApp(_ pick: AppPickerTab.Pick) {
        switch pick {
        // The caption field belongs to the gallery: an app goes without it, and the composer keeps its draft.
        case .download(let url): send(withCaption: false) { [try await AppPickerTab.download(url, using: fetchApp)] }
        case .file(let item): send(withCaption: false) { [item] }
        case .downloadPoll(let url, let draft):
            sendPoll(draft: draft) { try await AppPickerTab.download(url, using: fetchApp) }
        case .filePoll(let item, let draft):
            sendPoll(draft: draft) { item }
        }
    }

    private func sendInlinePoll() {
        let draft = pollDraft
        guard draft.canSend else { return }
        if let appsAccountId,
            let recent = recentApps?.first(where: {
                PollSchema.isDiguesPoll(WebxdcStore.shared.info(accountId: appsAccountId, messageId: $0.id))
            }),
            let file = recent.file
        {
            let url = URL(fileURLWithPath: file)
            let item = OutgoingAttachment(url: url, viewtype: "Webxdc", filename: recent.fileName ?? url.lastPathComponent)
            sendPoll(draft: draft) { item }
            return
        }
        sendPoll(draft: draft) {
            await AppCatalogue.shared.load(using: fetchApp)
            let catalogueURL = AppCatalogue.shared.apps?.first(where: { $0.appId == PollSchema.appId })?.fileURL
            let fallbackURL = AppCatalogue.url(for: PollSchema.defaultFileName, in: AppCatalogue.diguesBase)
            guard let url = catalogueURL ?? fallbackURL else { throw URLError(.badURL) }
            return try await AppPickerTab.download(url, using: fetchApp)
        }
    }

    private func sendPoll(draft: PollDraft, load: @escaping () async throws -> OutgoingAttachment) {
        guard !isSending else { return }
        isSending = true
        Task {
            defer { isSending = false }
            guard let item = try? await load() else {
                DiguesHaptics.error()
                showsError = true
                return
            }
            if await onSendPoll(item, draft) {
                dismiss()
            } else {
                DiguesHaptics.error()
                showsError = true
            }
        }
    }

    private func toggleSelectionConcealment(_ target: MediaConcealment) {
        DiguesHaptics.tap()
        if usesPhotoKit {
            let allSet = !selection.isEmpty && selection.allSatisfy { concealments[$0] == target }
            for id in selection {
                concealments[id] = allSet ? nil : target
            }
        } else {
            fallbackConcealment = fallbackConcealment == target ? .none : target
        }
    }

    private func send(asFile: Bool) {
        let willSendHidden = !asFile && (unsent?.contains(where: \.isSpoiler) ?? anySelectedIsHidden)
        if willSendHidden {
            guard !isSending else { return }
            isSending = true
            Task {
                let confirmed = await confirmSpoilerSend()
                isSending = false
                guard confirmed else { return }
                performSend(asFile: asFile)
            }
            return
        }
        performSend(asFile: asFile)
    }

    private func performSend(asFile: Bool) {
        if let unsent {
            send(keepingUnsent: true) { unsent }
        } else if usesPhotoKit {
            let assets = selectedAssets
            let map = asFile ? [:] : concealments
            send(keepingUnsent: true) {
                var items: [OutgoingAttachment] = []
                for asset in assets {
                    let exported = try await AttachmentExport.export(asset, asFile: asFile)
                    items.append(exported.withConcealment(map[asset.localIdentifier] ?? .none))
                }
                MediaFlight.prepare(zip(assets.map(\.localIdentifier), items).map { ($0, $1) })
                return items
            }
        } else {
            let items = pickerItems
            let mode: MediaConcealment = asFile ? .none : fallbackConcealment
            send(keepingUnsent: true) { try await load(items, asFile: asFile, concealment: mode) }
        }
    }

    private func load(
        _ items: [PhotosPickerItem], asFile: Bool, concealment: MediaConcealment = .none
    ) async throws -> [OutgoingAttachment] {
        var result: [OutgoingAttachment] = []
        for item in items {
            guard let data = try await item.loadTransferable(type: Data.self) else { throw AttachmentExport.ExportError.noData }
            let exported = try await AttachmentExport.write(data, type: item.supportedContentTypes.first, asFile: asFile)
            result.append(exported.withConcealment(concealment))
        }
        return result
    }

    private func sendCaptured(_ result: CameraPicker.Result) {
        send(reviewImages: true, fromCamera: true) {
            switch result {
            case .photo(let image):
                return [try await AttachmentExport.write(image)]
            case .video(let url):
                let name = AttachmentExport.renamed(url.lastPathComponent, to: "mp4")
                let output = try await AttachmentExport.compressVideo(AVURLAsset(url: url), filename: name)
                return [OutgoingAttachment(url: output, viewtype: "Video", filename: name)]
            }
        }
    }

    /// Prepares the private copies, hands them to the chat with the caption, and closes on success.
    private func send(
        keepingUnsent: Bool = false, reviewImages: Bool = false,
        fromCamera: Bool = false, withCaption: Bool = true, _ prepare: @escaping () async throws -> [OutgoingAttachment]
    ) {
        guard !isSending else { return }
        isSending = true
        retryItems = []
        retryWithCaption = withCaption
        let text = withCaption ? caption.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        Task {
            do {
                let items = try await prepare()
                if reviewImages, items.contains(where: { ["Image", "Gif"].contains($0.viewtype) }) {
                    review = Review(items: items, fromCamera: fromCamera)
                    isSending = false
                    return
                }
                let rest = await onSend(items, text.isEmpty ? nil : text)
                await AttachmentExport.discard(items.filter { item in !rest.contains { $0.id == item.id } })
                if rest.isEmpty {
                    // Pictures already flew out of a hidden picker: it closes without sliding down.
                    var transaction = Transaction()
                    transaction.disablesAnimations = MediaFlight.sheetHidden
                    withTransaction(transaction) { dismiss() }
                    return
                }
                // What stays unsent keeps its thumbnail's picture from flying out with a later row.
                MediaFlight.reset()
                if keepingUnsent { unsent = rest } else { retryItems = rest }
            } catch {
                // Every item stays unsent; the error below offers a retry.
            }
            isSending = false
            DiguesHaptics.error()
            showsError = true
        }
    }
}

extension AttachmentSheet.Tab {
    /// Gallery, File, Contact, the first bar app (the poll by default), Location, App, then the other bar apps.
    static func order(entries: [UUID], contact: Bool, location: Bool, app: Bool) -> [Self] {
        var tabs: [Self] = [.gallery, .file]
        if contact { tabs.append(.contact) }
        tabs += entries.prefix(1).map(Self.entry)
        if location { tabs.append(.location) }
        if app { tabs.append(.app) }
        tabs += entries.dropFirst().map(Self.entry)
        return tabs
    }
}

/// A tab of the attachment bar, icon over name: the bar draws it, and so does the preview in Attachment Bar settings.
struct AttachmentTabLabel: View {
    let tab: AttachmentSheet.Tab
    let entries: [AttachmentBar.Entry]
    let isOn: Bool
    var scrolls = false

    var body: some View {
        VStack(spacing: 2) {
            icon.frame(width: 30, height: 30)
            Text(title)
                .font(DiguesTypography.tabLabel)
                .lineLimit(1)
                .minimumScaleFactor(scrolls ? 1 : 0.8)
                .frame(maxWidth: scrolls ? 64 : nil)
        }
    }

    private var title: String {
        switch tab {
        case .gallery: String(localized: "Gallery")
        case .file: String(localized: "File")
        case .contact: String(localized: "Contact")
        case .location: String(localized: "Location")
        case .app: String(localized: "App")
        case .entry(let id): entries.first { $0.id == id }.map(\.displayName) ?? ""
        }
    }

    @ViewBuilder private var icon: some View {
        let symbol: String? =
            switch tab {
            case .gallery: "photo.fill"
            case .file: "doc.fill"
            case .contact: "person.crop.circle.fill"
            case .location: "location.fill"
            case .app: "square.grid.2x2.fill"
            case .entry: nil
            }
        if let symbol {
            Image(systemName: symbol).font(.system(size: 22))
        } else if case .entry(let id) = tab, let entry = entries.first(where: { $0.id == id }) {
            AttachmentBarEntryIcon(entry: entry, isOn: isOn)
        }
    }
}
