import Photos
import SwiftUI

/// The photo library as the media picker shows it: images and videos, newest first, live updates.
@MainActor @Observable
final class PhotoLibrary: NSObject, PHPhotoLibraryChangeObserver {
    private(set) var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    private(set) var assets: [PHAsset] = []
    /// nil = Recents (the whole library).
    private(set) var album: PHAssetCollection?
    private(set) var albums: [Album] = []
    @ObservationIgnored private var fetch: PHFetchResult<PHAsset>?

    struct Album { let collection: PHAssetCollection; let count: Int }
    @ObservationIgnored let imageManager = PHCachingImageManager()
    /// Thumbnails of the newest assets, decoded before the sheet shows so its first frame has them.
    @ObservationIgnored private(set) var thumbnails: [String: UIImage] = [:]

    /// Reading the library without NSPhotoLibraryUsageDescription crashes the app, so the sheet falls back to PhotosUI.
    static var hasUsageDescription: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription") != nil
    }

    func start() async {
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        guard status == .authorized || status == .limited, fetch == nil else { return }
        PHPhotoLibrary.shared().register(self)
        reload()
        reloadAlbums()
    }

    /// Starts the library and decodes the first `count` grid thumbnails at the grid's cell size.
    func prepare(count: Int, side: CGFloat, scale: CGFloat) async {
        await start()
        let size = CGSize(width: side * scale, height: side * scale)
        for asset in assets.prefix(count) {
            thumbnails[asset.localIdentifier] = await MediaPickerCell.thumbnail(asset, manager: imageManager, size: size)
        }
    }

    func select(_ collection: PHAssetCollection) {
        album = collection.assetCollectionSubtype == .smartAlbumUserLibrary ? nil : collection
        reload()
    }

    static func title(_ collection: PHAssetCollection?) -> String {
        guard let collection, collection.assetCollectionSubtype != .smartAlbumUserLibrary else { return "Recents" }
        return collection.localizedTitle ?? ""
    }

    func stop() {
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    private func reload() {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(format: "mediaType == %d || mediaType == %d",
                                        PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        let result = album.map { PHAsset.fetchAssets(in: $0, options: options) } ?? PHAsset.fetchAssets(with: options)
        fetch = result
        assets = result.objects(at: IndexSet(integersIn: 0..<result.count))
    }

    /// Album list: Recents and Favorites, the supported smart albums, then user albums
    /// newest first; empty ones are left out. shortcut: no Hidden album (it needs Face ID), no cover thumbnails.
    private func reloadAlbums() {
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
        albums = collections.compactMap { c in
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
    let assets: [PHAsset]
    let imageManager: PHCachingImageManager
    var thumbnails: [String: UIImage] = [:]
    let selection: [String]
    let showsCamera: Bool
    var showsLimitedBanner = false
    /// Content starts below the sheet's floating header and scrolls beneath it.
    var topInset: CGFloat = 0
    let onToggle: (PHAsset) -> Void
    let onCamera: () -> Void
    var onScroll: (CGFloat) -> Void = { _ in }

    private let spacing: CGFloat = 1

    var body: some View {
        GeometryReader { geometry in
            let side = (geometry.size.width - spacing * 2) / 3
            ScrollView {
                VStack(spacing: spacing) {
                    if showsLimitedBanner { LimitedAccessBanner() }
                    if showsCamera {
                        HStack(alignment: .top, spacing: spacing) {
                            CameraTile(action: onCamera)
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
                .padding(.bottom, 110) // clears the floating tab bar / caption panel
            }
            .contentMargins(.top, topInset, for: .scrollContent)
            .scrollEdgeEffectHidden(true, for: .all) // the sheet draws its own edge effects
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { onScroll($1) }
        }
    }

    private func columns(_ side: CGFloat, count: Int) -> [GridItem] {
        Array(repeating: GridItem(.fixed(side), spacing: spacing), count: count)
    }

    private func cells(_ slice: ArraySlice<PHAsset>, side: CGFloat) -> some View {
        ForEach(slice, id: \.localIdentifier) { asset in
            MediaPickerCell(asset: asset, imageManager: imageManager, side: side,
                            number: selection.firstIndex(of: asset.localIdentifier).map { $0 + 1 },
                            cached: thumbnails[asset.localIdentifier])
                .onTapGesture { onToggle(asset) }
        }
    }
}

struct MediaPickerCell: View {
    let asset: PHAsset
    let imageManager: PHCachingImageManager
    let side: CGFloat
    let number: Int?
    @State private var image: UIImage?
    @Environment(\.displayScale) private var scale

    init(asset: PHAsset, imageManager: PHCachingImageManager, side: CGFloat, number: Int?, cached: UIImage? = nil) {
        self.asset = asset
        self.imageManager = imageManager
        self.side = side
        self.number = number
        _image = State(initialValue: cached)
    }

    var body: some View {
        Color(uiColor: .secondarySystemFill)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .overlay {
                if asset.mediaType == .video { videoDecorations }
            }
            .frame(width: side, height: side)
            .clipped()
            .overlay(alignment: .topTrailing) {
                SelectionCheck(number: number).padding(3)
            }
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel(asset.mediaType == .video ? "Video" : "Photo")
            .accessibilityAddTraits(number != nil ? [.isButton, .isSelected] : .isButton)
            .task(id: asset.localIdentifier) {
                // A prepared thumbnail is replaced by the same picture at the exact cell size, never by a placeholder.
                if let sharp = await Self.thumbnail(asset, manager: imageManager, size: CGSize(width: side * scale, height: side * scale)) {
                    image = sharp
                }
            }
    }

    /// MediaPickerGridCellLayer: 19pt type icon at (0, 1) over a top-left corner shadow, 11pt semibold duration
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
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 2)
                .padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .allowsHitTesting(false)
    }

    static func thumbnail(_ asset: PHAsset, manager: PHCachingImageManager, size: CGSize) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            manager.requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: options) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }
}

/// Media grid shadow (120pt): a soft elliptical shade, peak black 0.15 about 24pt in from
/// the right edge and 8pt up from the bottom, fading out over ~96pt horizontally and ~32pt vertically.
private struct CornerShadow: View {
    var body: some View {
        EllipticalGradient(stops: [
            .init(color: .black.opacity(0.15), location: 0), .init(color: .black.opacity(0.105), location: 0.5),
            .init(color: .black.opacity(0.035), location: 0.75), .init(color: .clear, location: 1),
        ], center: .center, endRadiusFraction: 0.5)
        .frame(width: 192, height: 64)
        .offset(x: 36, y: 12) // moves the centre from (60, 20) to the peak at (96, 32)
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
                Circle().fill(theme.accent).padding(3.5)
                Text("\(number)")
                    .font(.system(size: number < 10 ? 16 : number < 100 ? 15 : 13, weight: .medium, design: .rounded))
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

/// First grid cell. shortcut: static icon instead of a live camera preview; upgrade with AVCaptureSession.
private struct CameraTile: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Color(white: 0.11)
                .overlay {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.white)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Camera")
    }
}

/// Limited-access banner: text and a MANAGE pill above the grid.
struct LimitedAccessBanner: View {
    @Environment(\.diguesTheme) private var theme
    @State private var showsOptions = false

    var body: some View {
        HStack(spacing: 10) {
            Text("You have limited Digues from accessing all of your photos.")
                .font(.system(size: 15))
                .foregroundStyle(theme.list.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { showsOptions = true } label: {
                Text("MANAGE")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(Capsule().fill(theme.accent))
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.vertical, 12)
        .frame(minHeight: 64)
        .confirmationDialog("", isPresented: $showsOptions) {
            Button("Select More Photos...") { presentLimitedPicker() }
            Button("Change Settings") { openSettings() }
        }
    }

    private func presentLimitedPicker() {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        if let top { PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top) }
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
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(theme.list.primaryText)
                .padding(.bottom, 8)
            Text("Share an unlimited number of photos and videos.")
                .font(.system(size: 15))
                .foregroundStyle(theme.list.secondaryText)
                .padding(.bottom, 24)
            Button(action: openSettings) {
                Text("Go to Settings")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .diguesGlassPill(.tinted(theme.accent), interactive: true)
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
