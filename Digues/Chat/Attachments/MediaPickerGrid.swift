@preconcurrency import AVFoundation
import Photos
import SwiftUI

/// The photo library as the media picker shows it: images and videos, newest first, live updates.
@MainActor @Observable
final class PhotoLibrary: NSObject, PHPhotoLibraryChangeObserver {
    private(set) var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    /// Read by index as cells appear: a large library is never expanded into an array.
    private var fetch: PHFetchResult<PHAsset>?
    /// nil = Recents (the whole library).
    private(set) var album: PHAssetCollection?
    /// nil until counted.
    private(set) var albums: [Album]?
    @ObservationIgnored private var albumsTask: Task<Void, Never>?

    struct Album { let collection: PHAssetCollection; let count: Int }

    var assets: AnyRandomAccessCollection<PHAsset> {
        guard let fetch else { return AnyRandomAccessCollection([]) }
        return AnyRandomAccessCollection((0..<fetch.count).lazy.map { fetch.object(at: $0) })
    }

    @ObservationIgnored let imageManager = PHCachingImageManager()
    /// Thumbnails of the newest assets, decoded before the sheet shows so its first frame has them.
    @ObservationIgnored private(set) var thumbnails: [String: UIImage] = [:]

    /// Reading the library without NSPhotoLibraryUsageDescription crashes the app, so the sheet falls back to PhotosUI.
    static var hasUsageDescription: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription") != nil
    }

    private var canRead: Bool { status == .authorized || status == .limited }

    func start() async {
        await open()
        await loadAlbums()
    }

    private func open() async {
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        guard canRead, fetch == nil else { return }
        PHPhotoLibrary.shared().register(self)
        reload()
    }

    /// Starts the library and decodes the first `count` grid thumbnails at the grid's cell size.
    func prepare(count: Int, side: CGFloat, scale: CGFloat) async {
        await open()
        let size = CGSize(width: side * scale, height: side * scale)
        for asset in assets.prefix(count) {
            thumbnails[asset.localIdentifier] = await MediaPickerCell.thumbnail(asset, manager: imageManager, size: size)
        }
        await loadAlbums()  // after the grid, so counting never delays it
    }

    /// The selected assets in selection order, whichever album they came from; deleted or revoked ones drop out.
    func assets(withIdentifiers identifiers: [String]) -> [PHAsset] {
        _ = fetch  // observed, so a view showing them follows library changes
        let options = PHFetchOptions()
        options.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
        let result = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: options)
        let found = result.objects(at: IndexSet(integersIn: 0..<result.count))
        let byId = Dictionary(found.map { ($0.localIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        return identifiers.compactMap { byId[$0] }
    }

    func select(_ collection: PHAssetCollection) {
        album = collection.assetCollectionSubtype == .smartAlbumUserLibrary ? nil : collection
        reload()
    }

    static func title(_ collection: PHAssetCollection?) -> String {
        guard let collection, collection.assetCollectionSubtype != .smartAlbumUserLibrary else {
            return String(localized: "Recents")
        }
        return collection.localizedTitle ?? ""
    }

    func stop() {
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    private func reload() {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(
            format: "mediaType == %d || mediaType == %d",
            PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        fetch = album.map { PHAsset.fetchAssets(in: $0, options: options) } ?? PHAsset.fetchAssets(with: options)
    }

    private func loadAlbums() async {
        if albumsTask == nil { reloadAlbums() }
        await albumsTask?.value
    }

    private func reloadAlbums() {
        guard canRead else { return }
        albumsTask?.cancel()
        albumsTask = Task {
            let list = await Self.fetchAlbums()
            if !Task.isCancelled { albums = list }
        }
    }

    /// Album list: Recents and Favorites, the supported smart albums, then user albums
    /// newest first; empty ones are left out. shortcut: no Hidden album (it needs Face ID), no cover thumbnails.
    @concurrent private nonisolated static func fetchAlbums() async -> [Album] {
        let supported: [PHAssetCollectionSubtype] = [
            .smartAlbumBursts, .smartAlbumPanoramas, .smartAlbumScreenshots, .smartAlbumSelfPortraits, .smartAlbumSlomoVideos,
            .smartAlbumTimelapses, .smartAlbumVideos, .smartAlbumAnimated, .smartAlbumDepthEffect, .smartAlbumLivePhotos,
        ]
        let smart = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .any, options: nil)
        let user = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        var collections: [PHAssetCollection] = []
        smart.enumerateObjects { c, _, _ in
            if [.smartAlbumUserLibrary, .smartAlbumFavorites].contains(c.assetCollectionSubtype) { collections.append(c) }
        }
        smart.enumerateObjects { c, _, _ in if supported.contains(c.assetCollectionSubtype) { collections.append(c) } }
        user.enumerateObjects(options: .reverse) { c, _, _ in collections.append(c) }
        return collections.compactMap { c in
            if Task.isCancelled { return nil }
            let count = PHAsset.fetchAssets(in: c, options: nil).count
            return count > 0 ? Album(collection: c, count: count) : nil
        }
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in
            self.status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if let fetch = self.fetch, changeInstance.changeDetails(for: fetch) != nil {
                self.reload()
                self.reloadAlbums()
            }
        }
    }
}

/// 3-column grid: 1pt gaps, a camera tile two rows tall in the first column, numbered selection.
struct MediaPickerGrid: View {
    let assets: AnyRandomAccessCollection<PHAsset>
    let imageManager: PHCachingImageManager
    var thumbnails: [String: UIImage] = [:]
    let selection: [String]
    var concealments: [String: MediaConcealment] = [:]
    let showsCamera: Bool
    var isCameraPreviewActive = true
    var showsLimitedBanner = false
    /// Content starts below the sheet's floating header and scrolls beneath it.
    var topInset: CGFloat = 0
    let photos: Namespace.ID
    let onOpen: (PHAsset) -> Void
    let onToggle: (PHAsset) -> Void
    let onCamera: () -> Void
    var onScroll: (CGFloat) -> Void = { _ in }

    @State private var isCameraVisible = true
    private let spacing: CGFloat = 1

    var body: some View {
        GeometryReader { geometry in
            let side = (geometry.size.width - spacing * 2) / 3
            ScrollView {
                VStack(spacing: spacing) {
                    if showsLimitedBanner { LimitedAccessBanner() }
                    if showsCamera {
                        HStack(alignment: .top, spacing: spacing) {
                            CameraTile(isActive: isCameraPreviewActive && isCameraVisible, action: onCamera)
                                .frame(width: side, height: side * 2 + spacing)
                            LazyVGrid(columns: columns(side, count: 2), spacing: spacing) {
                                cells(assets.prefix(4), side: side)
                            }
                        }
                    }
                    LazyVGrid(columns: columns(side, count: 3), spacing: spacing) {
                        cells(assets.dropFirst(showsCamera ? 4 : 0), side: side)
                    }
                }
                .padding(.bottom, 110)  // clears the floating tab bar / caption panel
            }
            .contentMargins(.top, topInset, for: .scrollContent)
            .scrollEdgeEffectHidden(true, for: .all)  // the sheet draws its own edge effects
            .onScrollGeometryChange(for: CGFloat.self) {
                $0.contentOffset.y + $0.contentInsets.top
            } action: { _, offset in
                onScroll(offset)
                let visible = offset < side * 2 + spacing + topInset
                if visible != isCameraVisible { isCameraVisible = visible }
            }
        }
    }

    private func columns(_ side: CGFloat, count: Int) -> [GridItem] {
        Array(repeating: GridItem(.fixed(side), spacing: spacing), count: count)
    }

    private func cells(_ slice: AnyRandomAccessCollection<PHAsset>, side: CGFloat) -> some View {
        ForEach(slice, id: \.localIdentifier) { asset in
            let number = selection.firstIndex(of: asset.localIdentifier).map { $0 + 1 }
            MediaPickerCell(
                asset: asset, imageManager: imageManager, side: side,
                number: number,
                concealment: number != nil ? (concealments[asset.localIdentifier] ?? .none) : .none,
                cached: thumbnails[asset.localIdentifier]
            )
            .matchedTransitionSource(id: asset.localIdentifier, in: photos)
            .onTapGesture { onOpen(asset) }
            .overlay(alignment: .topTrailing) {
                Button {
                    onToggle(asset)
                } label: {
                    SelectionCheck(number: number).padding(3)
                        .frame(width: 44, height: 44, alignment: .topTrailing).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Change Selection")
            }
        }
    }
}

struct MediaPickerCell: View {
    let asset: PHAsset
    let imageManager: PHCachingImageManager
    let side: CGFloat
    let number: Int?
    let concealment: MediaConcealment
    @State private var image: UIImage?
    @State private var cover: UIImage?
    @Environment(\.displayScale) private var scale

    init(
        asset: PHAsset, imageManager: PHCachingImageManager, side: CGFloat, number: Int?,
        concealment: MediaConcealment = .none, cached: UIImage? = nil
    ) {
        self.asset = asset
        self.imageManager = imageManager
        self.side = side
        self.number = number
        self.concealment = concealment
        _image = State(initialValue: cached)
    }

    private var isHidden: Bool { concealment.isHidden }

    var body: some View {
        Color(uiColor: .secondarySystemFill)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .overlay {
                if isHidden {
                    ZStack {
                        if let cover {
                            Image(uiImage: cover).resizable().scaledToFill()
                        } else {
                            Color.black.opacity(0.6)
                        }
                        Color.black.opacity(concealment == .viewOnce ? 0.28 : 0.2)
                        Canvas { context, size in
                            SpoilerDust.draw(
                                in: CGRect(origin: .zero, size: size), time: 0, color: .white, opacity: 1,
                                density: 0.012, maxParticles: 400, particleSize: 1.4, context: context)
                        }
                        Image(systemName: concealment == .viewOnce ? "1.circle.fill" : "eye.slash.fill")
                            .font(.system(size: concealment == .viewOnce ? 24 : 20, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: concealment)
            .overlay {
                if asset.mediaType == .video { videoDecorations }
            }
            .frame(width: side, height: side)
            .clipped()
            .background { MediaSourceMarker(id: asset.localIdentifier, image: isHidden ? (cover ?? image) : image) }

            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel(asset.mediaType == .video ? "Video" : "Photo")
            .accessibilityValue(
                concealment == .viewOnce
                    ? String(localized: "View Once") : (concealment == .spoiler ? String(localized: "Spoiler") : "")
            )
            .accessibilityAddTraits(number != nil ? [.isButton, .isSelected] : .isButton)
            .task(id: asset.localIdentifier) {
                // A prepared thumbnail is replaced by the same picture at the exact cell size, never by a placeholder.
                if let sharp = await Self.thumbnail(
                    asset, manager: imageManager, size: CGSize(width: side * scale, height: side * scale))
                {
                    image = sharp
                    if isHidden { cover = await SpoilerCoverCache.cover(for: sharp) }
                }
            }
            .task(id: isHidden) {
                guard isHidden, cover == nil, let image else { return }
                let blurred = await SpoilerCoverCache.cover(for: image)
                guard !Task.isCancelled else { return }
                cover = blurred
            }
    }

    /// Video cell overlay: 19pt type icon at (0, 1) over a top-left corner shadow, 11pt semibold duration
    /// 6pt from the bottom-right corner (shadow blur 4, black 0.4) over a bottom-right corner shadow.
    private var videoDecorations: some View {
        ZStack {
            CornerShadow().rotationEffect(.degrees(180))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            CornerShadow()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            // shortcut: SF Symbol instead of a custom video glyph; upgrade with a drawn asset.
            Image(systemName: "video.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 19, height: 19)
                .offset(y: 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Text(Duration.seconds(asset.duration.rounded()).formatted(.time(pattern: .minuteSecond)))
                .font(DiguesSystemFont.font(size: 11, weight: .semibold, monospacedDigit: true))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 2)
                .padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .allowsHitTesting(false)
    }

    nonisolated static func thumbnail(_ asset: PHAsset, manager: PHCachingImageManager, size: CGSize) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return try? await photoRequest(manager) { finish in
            manager.requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: options) { image, info in
                // A degraded picture is a preview: wait for the final one, unless the request ended without it.
                let isDegraded = info?[PHImageResultIsDegradedKey] as? Bool ?? false
                let ended = info?[PHImageErrorKey] != nil || info?[PHImageCancelledKey] as? Bool == true
                if !isDegraded || ended { finish(.success(image)) }
            }
        }
    }
}

/// Media grid shadow (120pt): a soft elliptical shade, peak black 0.15 about 24pt in from
/// the right edge and 8pt up from the bottom, fading out over ~96pt horizontally and ~32pt vertically.
private struct CornerShadow: View {
    var body: some View {
        EllipticalGradient(
            stops: [
                .init(color: .black.opacity(0.15), location: 0), .init(color: .black.opacity(0.105), location: 0.5),
                .init(color: .black.opacity(0.035), location: 0.75), .init(color: .clear, location: 1),
            ], center: .center, endRadiusFraction: 0.5
        )
        .frame(width: 192, height: 64)
        .offset(x: 36, y: 12)  // moves the centre from (60, 20) to the peak at (96, 32)
        .frame(width: 120, height: 40, alignment: .center)
        .clipped()
    }
}

/// Overlay selection check: 29pt, white 1.5pt ring with a shadow, accent fill with the selection number.
struct SelectionCheck: View {
    let number: Int?
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        ZStack {
            if let number {
                Circle().fill(theme.accentFill).padding(3.5)
                Text(number, format: .number)
                    .font(DiguesSystemFont.font(size: number < 10 ? 16 : number < 100 ? 15 : 13, weight: .medium))
                    .foregroundStyle(.white)
                    .transition(.scale(scale: 0.2).combined(with: .opacity))
            }
            Circle().strokeBorder(.white, lineWidth: 1.5).padding(2)
        }
        .frame(width: 29, height: 29)
        .shadow(color: .black.opacity(0.22), radius: 2)
        .animation(.spring(duration: 0.5, bounce: 0.3), value: number)
    }
}

/// First grid cell: live back-camera preview with a centred camera icon, falling back to a dark tile
/// when there is no camera (simulator), access is denied, or before the first frame arrives.
private struct CameraTile: View {
    let isActive: Bool
    let action: () -> Void
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Button(action: action) {
            ZStack {
                Color(white: 0.11)
                CameraTilePreview(isActive: isActive && scenePhase == .active)
                Image(systemName: "camera.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
            }
            .clipped()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Camera")
    }
}

/// Live back-camera preview layer for the attachment grid tile.
private struct CameraTilePreview: UIViewRepresentable {
    let isActive: Bool

    final class Coordinator {
        var wantsActive = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .clear
        view.clipsToBounds = true
        view.alpha = 0
        context.coordinator.wantsActive = isActive
        startIfAuthorized(view: view, coordinator: context.coordinator)
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        guard context.coordinator.wantsActive != isActive else { return }
        context.coordinator.wantsActive = isActive
        if isActive {
            startIfAuthorized(view: view, coordinator: context.coordinator)
        } else {
            view.stop()
        }
    }

    static func dismantleUIView(_ view: PreviewView, coordinator: Coordinator) {
        view.teardown()
    }

    @MainActor
    private func startIfAuthorized(view: PreviewView, coordinator: Coordinator) {
        guard coordinator.wantsActive else { return }
        // Only start the live tile preview when camera access is already granted;
        // undecided users are prompted only when they tap the camera tile.
        if AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
            view.start()
        }
    }

    final class PreviewView: UIView {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        private var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        private let session = AVCaptureSession()
        /// Serial, so configure/start/stop never race each other.
        private let sessionQueue = DispatchQueue(label: "dev.ondori.Digues.attachmentCamera", qos: .userInitiated)
        nonisolated(unsafe) private var isConfigured = false
        private var previewingObservation: NSKeyValueObservation?
        private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
        private var rotationObservation: NSKeyValueObservation?
        private var sessionObservers: [NSObjectProtocol] = []
        private var isActive = false

        func start() {
            isActive = true
            guard
                let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                    ?? AVCaptureDevice.default(for: .video)
            else { return }
            let preview = previewLayer
            if preview.session !== session {
                preview.session = session
                preview.videoGravity = .resizeAspectFill
            }
            if sessionObservers.isEmpty {
                let center = NotificationCenter.default
                sessionObservers = [
                    center.addObserver(
                        forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main
                    ) { [weak self] _ in
                        Task { @MainActor [weak self] in self?.alpha = 0 }
                    },
                    center.addObserver(
                        forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main
                    ) { [weak self] _ in
                        Task { @MainActor [weak self] in self?.alpha = 0 }
                    },
                    center.addObserver(
                        forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: .main
                    ) { [weak self] _ in
                        Task { @MainActor [weak self] in
                            guard let self, self.isActive, self.previewLayer.isPreviewing else { return }
                            UIView.animate(withDuration: 0.2) { self.alpha = 1 }
                        }
                    },
                ]
            }
            if previewingObservation == nil {
                previewingObservation = preview.observe(\.isPreviewing, options: [.initial, .new]) { [weak self] layer, _ in
                    let isPreviewing = layer.isPreviewing
                    Task { @MainActor [weak self] in
                        guard let self, self.isActive, isPreviewing else { return }
                        self.applyRotation()
                        if self.alpha < 1 {
                            UIView.animate(withDuration: 0.2) { self.alpha = 1 }
                        }
                    }
                }
            }
            if rotationCoordinator == nil {
                let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: preview)
                rotationCoordinator = coordinator
                rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) {
                    [weak self] _, _ in
                    Task { @MainActor [weak self] in self?.applyRotation() }
                }
            }
            let session = session
            sessionQueue.async { [weak self] in
                guard let self else { return }
                if !self.isConfigured {
                    guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return }
                    session.beginConfiguration()
                    session.sessionPreset = .high
                    session.addInput(input)
                    session.commitConfiguration()
                    self.isConfigured = true
                    Task { @MainActor [weak self] in self?.applyRotation() }
                }
                if !session.isRunning {
                    session.startRunning()
                }
            }
        }

        func stop() {
            isActive = false
            alpha = 0
            let session = session
            sessionQueue.async {
                if session.isRunning { session.stopRunning() }
            }
        }

        func teardown() {
            for observer in sessionObservers {
                NotificationCenter.default.removeObserver(observer)
            }
            sessionObservers.removeAll()
            previewingObservation?.invalidate()
            previewingObservation = nil
            rotationObservation?.invalidate()
            rotationObservation = nil
            rotationCoordinator = nil
            stop()
        }

        private func applyRotation() {
            guard let connection = previewLayer.connection, let coordinator = rotationCoordinator else { return }
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            if connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        }
    }
}

/// Limited-access banner: text and a MANAGE pill above the grid.
struct LimitedAccessBanner: View {
    @Environment(\.diguesTheme) private var theme
    @State private var showsOptions = false

    var body: some View {
        HStack(spacing: 10) {
            Text("You have limited Digues from accessing all of your photos.")
                .font(DiguesSystemFont.font(size: 15))
                .foregroundStyle(theme.list.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                showsOptions = true
            } label: {
                Text("MANAGE")
                    .font(DiguesSystemFont.font(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(Capsule().fill(theme.accentFill))
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.vertical, 12)
        .frame(minHeight: 64)
        .diguesAlert(isPresented: $showsOptions, layout: .vertical) {
            [
                DiguesAlertAction("Select More Photos...") { presentLimitedPicker() },
                DiguesAlertAction("Change Settings") { openSettings() },
                .cancel(),
            ]
        }
    }

    private func presentLimitedPicker() {
        if let top = UIApplication.shared.topViewController { PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top) }
    }
}

/// No-access placeholder: title, text and a "Go to Settings" button.
struct MediaAccessPlaceholder: View {
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 72, weight: .light))
                .foregroundStyle(theme.list.secondaryText)
                .frame(width: 144, height: 144)
                .padding(.bottom, 12)
            Text("Access Your Photos and Videos")
                .font(DiguesSystemFont.font(size: 17, weight: .medium))
                .foregroundStyle(theme.list.primaryText)
                .padding(.bottom, 8)
            Text("Share an unlimited number of photos and videos.")
                .font(DiguesSystemFont.font(size: 15))
                .foregroundStyle(theme.list.secondaryText)
                .padding(.bottom, 24)
            Button(action: openSettings) {
                Text("Go to Settings")
                    .font(DiguesSystemFont.font(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .diguesGlassPill(.tinted(theme.accentFill), interactive: true)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@MainActor private func openSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
}
