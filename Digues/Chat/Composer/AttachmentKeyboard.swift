// Adapted from Signal-iOS (AGPL-3.0-only), see NOTICE
//
// Copyright 2019 Signal Messenger, LLC
// Copyright 2025 Signal Messenger, LLC
// SPDX-License-Identifier: AGPL-3.0-only

import Photos
import SwiftUI
import UIKit

/// What the attachment keyboard shows and where its taps go. `ComposerBar` builds it and `ComposerLift` hands it to
/// `AttachmentKeyboardView` on every update, so the callbacks are always the latest.
struct AttachmentKeyboardConfig {
    var theme: DiguesTheme
    var supportsCamera: Bool
    var supportsGif: Bool
    var supportsContacts: Bool
    var supportsLocation: Bool
    var supportsApps: Bool
    var barEntries: [AttachmentBar.Entry]
    var reduceMotion: Bool
    var onSelectRecentPhoto: (PHAsset) async -> Bool
    var onTapPhotos: () -> Void
    var onTapCamera: () -> Void
    var onTapGif: () -> Void
    var onTapFile: () -> Void
    var onTapContact: () -> Void
    var onTapLocation: () -> Void
    var onTapApps: () -> Void
    var onTapBarEntry: (AttachmentBar.Entry) -> Void
    var onTapStickers: () -> Void
}

extension UIViewPropertyAnimator {
    /// A spring from its damping ratio and response (seconds per cycle), like SwiftUI's `.spring(response:dampingFraction:)`.
    static func springAnimator(duration: TimeInterval, dampingRatio: CGFloat, response: CGFloat) -> UIViewPropertyAnimator {
        let stiffness = pow(2 * .pi / response, 2)
        let damping = 4 * .pi * dampingRatio / response
        let timing = UISpringTimingParameters(mass: 1, stiffness: stiffness, damping: damping, initialVelocity: .zero)
        return UIViewPropertyAnimator(duration: duration, timingParameters: timing)
    }
}

/// The panel that takes the keyboard's place from the composer's `+`: recent photos on top, the attachment types below.
final class AttachmentKeyboardView: UIView {
    private let limitedPhotoPermissionsView = LimitedPhotoPermissionsView()
    private let recentPhotosCollectionView = RecentPhotosCollectionView()
    private let attachmentFormatPickerView = AttachmentFormatPickerView()
    private lazy var stack = UIStackView(arrangedSubviews: [
        limitedPhotoPermissionsView, recentPhotosCollectionView, attachmentFormatPickerView,
    ])
    private lazy var topConstraint = stack.topAnchor.constraint(equalTo: topAnchor)
    private lazy var bottomConstraint = bottomAnchor.constraint(equalTo: stack.bottomAnchor)
    private var config: AttachmentKeyboardConfig?
    private var permissionTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        // Rides the glass backdrop `ComposerLift` draws under it.
        backgroundColor = .clear
        stack.axis = .vertical
        stack.setCustomSpacing(16, after: limitedPhotoPermissionsView)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        recentPhotosCollectionView.setContentHuggingPriority(.defaultLow, for: .vertical)
        recentPhotosCollectionView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        for view in [limitedPhotoPermissionsView, attachmentFormatPickerView] {
            view.setContentHuggingPriority(.required, for: .vertical)
            view.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        NSLayoutConstraint.activate([
            topConstraint, bottomConstraint,
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        limitedPhotoPermissionsView.isHidden = true
        updateTopMargin()
        registerForTraitChanges([UITraitVerticalSizeClass.self]) { (self: Self, _) in self.updateTopMargin() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // The panel reaches the screen's bottom edge but moves with transforms, so its own safe area would shift mid-slide.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateBottomInset()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateBottomInset()
    }

    private func updateBottomInset() {
        let inset = window?.safeAreaInsets.bottom ?? 0
        if bottomConstraint.constant != inset { bottomConstraint.constant = inset }
    }

    private func updateTopMargin() {
        let compact = traitCollection.verticalSizeClass == .compact
        topConstraint.constant = limitedPhotoPermissionsView.isHidden ? (compact ? 14 : 20) : 14
    }

    func configure(_ config: AttachmentKeyboardConfig) {
        self.config = config
        recentPhotosCollectionView.theme = config.theme
        recentPhotosCollectionView.onSelectRecentPhoto = config.onSelectRecentPhoto
        limitedPhotoPermissionsView.apply(theme: config.theme)
        attachmentFormatPickerView.configure(kinds: Self.kinds(config), theme: config.theme) { [weak self] in self?.tapped($0) }
    }

    private static func kinds(_ config: AttachmentKeyboardConfig) -> [AttachmentFormatPickerView.Kind] {
        typealias Kind = AttachmentFormatPickerView.Kind
        var kinds: [Kind] = [.photos]
        if config.supportsCamera { kinds.append(.camera) }
        if config.supportsGif { kinds.append(.gif) }
        kinds.append(.file)
        kinds += config.barEntries.map(Kind.entry)
        if config.supportsContacts { kinds.append(.contact) }
        if config.supportsLocation { kinds.append(.location) }
        if config.supportsApps { kinds.append(.apps) }
        kinds.append(.stickers)
        return kinds
    }

    private func tapped(_ kind: AttachmentFormatPickerView.Kind) {
        guard let config else { return }
        switch kind {
        case .photos: config.onTapPhotos()
        case .camera: config.onTapCamera()
        case .gif: config.onTapGif()
        case .file: config.onTapFile()
        case .entry(let entry): config.onTapBarEntry(entry)
        case .contact: config.onTapContact()
        case .location: config.onTapLocation()
        case .apps: config.onTapApps()
        case .stickers: config.onTapStickers()
        }
    }

    // MARK: Presentation

    /// Frames are placed but not on screen yet: reads the photo permission and readies the entrance animation.
    func willPresent() {
        permissionTask?.cancel()
        permissionTask = nil
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        // Reading the library without the usage description crashes the app: it shows as having no access.
        if !PhotoLibrary.hasUsageDescription { status = .denied }
        apply(status)
        recentPhotosCollectionView.startObserving()
        if status == .notDetermined {
            permissionTask = Task { [weak self] in
                let granted = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                guard !Task.isCancelled else { return }
                self?.apply(granted)
                self?.recentPhotosCollectionView.startObserving()
            }
        }
        guard config?.reduceMotion != true else { return }
        recentPhotosCollectionView.prepareForPresentation()
        attachmentFormatPickerView.prepareForPresentation()
    }

    func didPresent() {
        guard config?.reduceMotion != true else { return }
        recentPhotosCollectionView.performPresentationAnimation()
        attachmentFormatPickerView.performPresentationAnimation()
    }

    func willDismiss() {
        permissionTask?.cancel()
        permissionTask = nil
        recentPhotosCollectionView.stopObserving()
        recentPhotosCollectionView.cancelSelection()
    }

    private func apply(_ status: PHAuthorizationStatus) {
        recentPhotosCollectionView.mediaLibraryAuthorizationStatus = status
        let limited = status == .limited
        limitedPhotoPermissionsView.isHidden = !limited
        attachmentFormatPickerView.shouldLeaveSpaceForPermissions = limited
        updateTopMargin()
    }
}

// MARK: - Recent photos

final class RecentPhotosCollectionView: UICollectionView, PHPhotoLibraryChangeObserver {
    static let maxRecentPhotos = 96
    static let itemSpacing: CGFloat = 12

    /// Flips in right-to-left languages, so the newest photo is always at the start.
    private final class PhotosLayout: UICollectionViewFlowLayout {
        override var flipsHorizontallyInOppositeLayoutDirection: Bool { true }
    }

    var theme: DiguesTheme? {
        didSet { if oldValue != theme { updateBackground() } }
    }
    var onSelectRecentPhoto: ((PHAsset) async -> Bool)?

    var mediaLibraryAuthorizationStatus = PHAuthorizationStatus.notDetermined {
        didSet {
            guard oldValue != mediaLibraryAuthorizationStatus else { return }
            reloadContents()
        }
    }

    private var fetch: PHFetchResult<PHAsset>?
    private var observing = false
    private let imageManager = PHCachingImageManager()
    /// The photo being fetched for the composer; tracked by id, as the list can change under it.
    private var fetchingAssetID: String?
    private var selectionTask: Task<Void, Never>?

    private static let initialCellSize = CGSize(width: 50, height: 50)
    private var cellSize = RecentPhotosCollectionView.initialCellSize {
        didSet {
            guard oldValue != cellSize else { return }
            // Replacing the layout is the only reliable way to change the item size.
            setCollectionViewLayout(Self.layout(itemSize: cellSize), animated: false)
            reloadData()  // thumbnails again at the new size
        }
    }
    private var lastKnownHeight: CGFloat = 0

    override var bounds: CGRect {
        didSet {
            let height = frame.height
            guard height != lastKnownHeight, height > 1 else { return }
            lastKnownHeight = height
            // Over 250pt (landscape iPad, tall panels) two rows fit; otherwise one photo fills the height.
            let side = height > 250 ? 0.5 * (height - Self.itemSpacing) : height
            cellSize = CGSize(width: side, height: side)
        }
    }

    private static func layout(itemSize: CGSize) -> UICollectionViewFlowLayout {
        let layout = PhotosLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = itemSpacing
        layout.minimumInteritemSpacing = itemSpacing
        layout.itemSize = itemSize
        return layout
    }

    init() {
        super.init(frame: .zero, collectionViewLayout: Self.layout(itemSize: Self.initialCellSize))
        dataSource = self
        delegate = self
        backgroundColor = .clear
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        contentInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        register(RecentPhotoCell.self, forCellWithReuseIdentifier: RecentPhotoCell.reuseIdentifier)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { PHPhotoLibrary.shared().unregisterChangeObserver(self) }

    // MARK: Presentation

    func prepareForPresentation() {
        UIView.performWithoutAnimation { alpha = 0 }
    }

    func performPresentationAnimation() {
        UIView.animate(withDuration: 0.3) { self.alpha = 1 }
    }

    func startObserving() {
        guard hasAccess, !observing else { return }
        observing = true
        PHPhotoLibrary.shared().register(self)
        reloadContents()
    }

    func stopObserving() {
        guard observing else { return }
        observing = false
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    // MARK: Contents

    private var hasAccess: Bool { [.authorized, .limited].contains(mediaLibraryAuthorizationStatus) }
    private var hasPhotos: Bool { hasAccess && (fetch?.count ?? 0) > 0 }

    private func reloadContents() {
        if hasAccess {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.predicate = NSPredicate(
                format: "mediaType == %d || mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
            options.fetchLimit = Self.maxRecentPhotos
            fetch = PHAsset.fetchAssets(with: options)
        } else {
            fetch = nil
        }
        reloadData()
        updateBackground()
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in
            guard let self, self.observing, self.hasAccess else { return }
            if let current = self.fetch, changeInstance.changeDetails(for: current) == nil { return }
            self.reloadContents()
        }
    }

    func cancelSelection() {
        selectionTask?.cancel()
    }

    // MARK: Empty and no-access states

    private func updateBackground() {
        guard !hasPhotos else {
            backgroundView = nil
            return
        }
        let content = hasAccess ? noPhotosView() : noAccessView()
        let container = UIView()
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            content.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            content.topAnchor.constraint(greaterThanOrEqualTo: container.layoutMarginsGuide.topAnchor),
            content.bottomAnchor.constraint(lessThanOrEqualTo: container.layoutMarginsGuide.bottomAnchor),
            content.widthAnchor.constraint(lessThanOrEqualTo: container.layoutMarginsGuide.widthAnchor, multiplier: 0.75),
        ])
        backgroundView = container
    }

    private var primaryColor: UIColor { theme.map { UIColor($0.composer.inputText) } ?? .label }
    private var secondaryColor: UIColor { theme.map { UIColor($0.composer.placeholderText) } ?? .secondaryLabel }

    private func noPhotosView() -> UIView {
        let title = UILabel()
        title.adjustsFontForContentSizeCategory = true
        title.font = UIFontMetrics(forTextStyle: .headline).scaledFont(
            for: .systemFont(ofSize: 17, weight: .semibold), maximumPointSize: 22)
        title.textColor = primaryColor
        title.textAlignment = .center
        title.numberOfLines = 2
        title.text = String(localized: "No Photos Yet")
        let stack = UIStackView(arrangedSubviews: [
            title, textLabel(String(localized: "Photos and videos from your library will appear here.")),
        ])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 4
        return stack
    }

    private func noAccessView() -> UIView {
        var configuration = UIButton.Configuration.gray()
        configuration.cornerStyle = .capsule
        configuration.buttonSize = .small
        configuration.title = String(localized: "Open Settings")
        configuration.baseForegroundColor = primaryColor
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in Self.openSettings() })
        let stack = UIStackView(arrangedSubviews: [
            textLabel(String(localized: "Allow access to Photos to pick recent media here.")), button,
        ])
        stack.axis = .vertical
        stack.spacing = 16
        stack.alignment = .center
        return stack
    }

    fileprivate static func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private func textLabel(_ text: String) -> UILabel {
        let label = UILabel()
        label.adjustsFontForContentSizeCategory = true
        label.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 15), maximumPointSize: 20)
        label.lineBreakMode = .byWordWrapping
        label.textColor = secondaryColor
        label.textAlignment = .center
        label.numberOfLines = 0
        label.text = text
        return label
    }
}

extension RecentPhotosCollectionView: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        hasPhotos ? fetch?.count ?? 0 : 0
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: RecentPhotoCell.reuseIdentifier, for: indexPath)
        guard let cell = cell as? RecentPhotoCell, let asset = fetch?.object(at: indexPath.item) else { return cell }
        let scale = traitCollection.displayScale
        cell.configure(
            asset: asset, manager: imageManager,
            thumbnailSize: CGSize(width: cellSize.width * scale, height: cellSize.height * scale),
            isLoading: asset.localIdentifier == fetchingAssetID)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard fetchingAssetID == nil, let asset = fetch?.object(at: indexPath.item), let onSelect = onSelectRecentPhoto else {
            return
        }
        setFetching(asset.localIdentifier)
        selectionTask = Task { [weak self] in
            defer { self?.setFetching(nil) }
            _ = await onSelect(asset)
        }
    }

    private func setFetching(_ identifier: String?) {
        fetchingAssetID = identifier
        // The spinner follows the cell, not a reload, so the photo doesn't blink.
        for case let cell as RecentPhotoCell in visibleCells {
            cell.setLoading(cell.representedAssetIdentifier == identifier && identifier != nil)
        }
    }

    func collectionView(
        _ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize { cellSize }
}

private final class RecentPhotoCell: UICollectionViewCell {
    static let reuseIdentifier = "RecentPhotoCell"

    private let imageView = UIImageView()
    private let loadingIndicator = UIActivityIndicatorView(style: .large)
    private let gifBadge = UILabel()
    private let durationLabel = UILabel()
    private let durationScrim = ScrimView()
    private var requestID: PHImageRequestID?
    private var manager: PHCachingImageManager?
    private(set) var representedAssetIdentifier: String?

    /// A radial shade behind the duration so white text reads on any photo.
    private final class ScrimView: UIView {
        override class var layerClass: AnyClass { CAGradientLayer.self }

        override init(frame: CGRect) {
            super.init(frame: frame)
            guard let gradient = layer as? CAGradientLayer else { return }
            gradient.type = .radial
            gradient.colors = [UIColor.black.withAlphaComponent(0.4).cgColor, UIColor.clear.cgColor]
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 0, y: 90.0 / 122)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.clipsToBounds = true
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .secondarySystemFill
        imageView.frame = contentView.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(imageView)

        durationLabel.textColor = .white
        durationLabel.adjustsFontForContentSizeCategory = true
        durationLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(
            for: .systemFont(ofSize: 13, weight: .semibold), maximumPointSize: 18)
        gifBadge.text = String(localized: "GIF")
        gifBadge.textColor = .white
        gifBadge.font = .systemFont(ofSize: 11, weight: .bold)
        gifBadge.textAlignment = .center
        gifBadge.backgroundColor = UIColor.black.withAlphaComponent(0.5)
        gifBadge.cornerConfiguration = .capsule()
        loadingIndicator.layer.shadowColor = UIColor.black.cgColor
        loadingIndicator.layer.shadowOffset = .zero
        loadingIndicator.layer.shadowOpacity = 0.7
        loadingIndicator.layer.shadowRadius = 3

        for view in [durationScrim, durationLabel, gifBadge, loadingIndicator] {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(view)
        }
        NSLayoutConstraint.activate([
            durationLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            durationLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            durationScrim.topAnchor.constraint(equalTo: durationLabel.topAnchor, constant: -10),
            durationScrim.leadingAnchor.constraint(equalTo: durationLabel.leadingAnchor, constant: -24),
            durationScrim.centerXAnchor.constraint(equalTo: contentView.trailingAnchor),
            durationScrim.centerYAnchor.constraint(equalTo: contentView.bottomAnchor),
            gifBadge.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            gifBadge.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            gifBadge.widthAnchor.constraint(equalToConstant: 34),
            gifBadge.heightAnchor.constraint(equalToConstant: 20),
            loadingIndicator.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
        updateCornerRadius()
        registerForTraitChanges([UITraitVerticalSizeClass.self]) { (self: Self, _) in self.updateCornerRadius() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Concentric with the panel's 30pt top corners and the glass buttons below.
    private func updateCornerRadius() {
        let radius: CGFloat = traitCollection.verticalSizeClass == .compact ? 20 : 36
        contentView.cornerConfiguration = .uniformCorners(radius: .fixed(radius))
    }

    func configure(asset: PHAsset, manager: PHCachingImageManager, thumbnailSize: CGSize, isLoading: Bool) {
        cancelRequest()
        self.manager = manager
        let sameAsset = representedAssetIdentifier == asset.localIdentifier
        representedAssetIdentifier = asset.localIdentifier
        if !sameAsset { imageView.image = nil }
        let isVideo = asset.mediaType == .video
        durationLabel.isHidden = !isVideo
        durationScrim.isHidden = !isVideo
        let durationText = isVideo ? BubbleFormat.duration(seconds: asset.duration) : nil
        if let durationText { durationLabel.text = durationText }
        gifBadge.isHidden = asset.playbackStyle != .imageAnimated
        setLoading(isLoading)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel =
            durationText.map { String(localized: "Video, \($0)") } ?? String(localized: "Photo")

        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        let identifier = asset.localIdentifier
        requestID = manager.requestImage(for: asset, targetSize: thumbnailSize, contentMode: .aspectFill, options: options) {
            [weak self] image, _ in
            guard let image else { return }
            Task { @MainActor [weak self] in
                guard let self, self.representedAssetIdentifier == identifier else { return }
                self.imageView.image = image
            }
        }
    }

    func setLoading(_ loading: Bool) {
        if loading { loadingIndicator.startAnimating() } else { loadingIndicator.stopAnimating() }
    }

    private func cancelRequest() {
        if let requestID { manager?.cancelImageRequest(requestID) }
        requestID = nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cancelRequest()
        representedAssetIdentifier = nil
        imageView.image = nil
        setLoading(false)
    }
}

// MARK: - Limited access strip

final class LimitedPhotoPermissionsView: UIView {
    private let label = UILabel()
    private let button = UIButton(configuration: .gray())

    init() {
        super.init(frame: .zero)
        layoutMargins = UIEdgeInsets(top: 0, left: 20, bottom: 0, right: 16)
        label.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 15), maximumPointSize: 20)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 2
        label.text = String(localized: "Limited photo access")
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.configuration?.cornerStyle = .capsule
        button.configuration?.buttonSize = .small
        button.configuration?.title = String(localized: "Manage")
        button.showsMenuAsPrimaryAction = true
        button.menu = UIMenu(children: [
            UIAction(title: String(localized: "Open Settings"), image: UIImage(systemName: "gear")) { _ in
                RecentPhotosCollectionView.openSettings()
            },
            UIAction(
                title: String(localized: "Select More Photos"), image: UIImage(systemName: "photo.on.rectangle.angled")
            ) { _ in
                guard let top = UIApplication.shared.topViewController else { return }
                PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top)
            },
        ])
        let stack = UIStackView(arrangedSubviews: [label, button])
        stack.axis = .horizontal
        stack.spacing = 8
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func apply(theme: DiguesTheme) {
        label.textColor = UIColor(theme.composer.placeholderText)
        button.configuration?.baseForegroundColor = UIColor(theme.composer.inputText)
    }
}

// MARK: - Attachment types

final class AttachmentFormatPickerView: UIView {
    enum Kind: Hashable {
        case photos, camera, gif, file, entry(AttachmentBar.Entry), contact, location, apps, stickers
    }

    var shouldLeaveSpaceForPermissions = false {
        didSet { if oldValue != shouldLeaveSpaceForPermissions { invalidateIntrinsicContentSize() } }
    }

    private let scrollView = UIScrollView()
    private let contentView = UIStackView()
    private var kinds: [Kind] = []
    private var onTap: (Kind) -> Void = { _ in }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.frame = bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(scrollView)
        contentView.spacing = 12
        contentView.axis = .horizontal
        contentView.alignment = .top
        contentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentView)
        NSLayoutConstraint.activate([
            contentView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            contentView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            contentView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
        ])
        registerForTraitChanges([UITraitVerticalSizeClass.self]) { (self: Self, _) in
            self.updateButtonHeights()
            self.invalidateIntrinsicContentSize()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The buttons are rebuilt only when the list of types changes; colours and the tap target follow every call.
    func configure(kinds: [Kind], theme: DiguesTheme, onTap: @escaping (Kind) -> Void) {
        self.onTap = onTap
        if kinds != self.kinds {
            self.kinds = kinds
            for view in contentView.arrangedSubviews { view.removeFromSuperview() }
            for kind in kinds {
                let view = AttachmentTypeView(kind: kind)
                view.button.addAction(
                    UIAction { [weak self] _ in
                        // A beat later, so the pressed state of the button shows.
                        DispatchQueue.main.async { self?.onTap(kind) }
                    }, for: .primaryActionTriggered)
                contentView.addArrangedSubview(view)
            }
            updateButtonHeights()
        }
        for case let view as AttachmentTypeView in contentView.arrangedSubviews { view.apply(theme: theme) }
    }

    private func updateButtonHeights() {
        let compact = traitCollection.verticalSizeClass == .compact
        for case let view as AttachmentTypeView in contentView.arrangedSubviews { view.isVerticallyCompact = compact }
    }

    override var intrinsicContentSize: CGSize {
        let height: CGFloat =
            switch (traitCollection.verticalSizeClass == .compact, shouldLeaveSpaceForPermissions) {
            case (false, false): 122
            case (false, true): 100
            case (true, false): 86
            case (true, true): 76
            }
        return CGSize(width: UIView.noIntrinsicMetric, height: height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Next turn, once the buttons have their final frames.
        DispatchQueue.main.async { [weak self] in self?.updateScrollViewContentInsets() }
    }

    /// Centres the row when it fits and leaves it scrolling, 16pt from the edge, when it doesn't.
    private func updateScrollViewContentInsets() {
        let scrollSize = scrollView.frame.size, contentSize = contentView.bounds.size
        guard scrollSize.width > 0, scrollSize.height > 0, contentSize.width > 0, contentSize.height > 0 else { return }
        let horizontal = max(16, 0.5 * (scrollSize.width - contentSize.width))
        let vertical = max(0, 0.5 * (scrollSize.height - contentSize.height))
        let inset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
        guard scrollView.contentInset != inset else { return }
        scrollView.contentInset = inset
        let rightToLeft = effectiveUserInterfaceLayoutDirection == .rightToLeft
        scrollView.contentOffset = CGPoint(
            x: rightToLeft ? contentSize.width + inset.right - scrollSize.width : -inset.left, y: -inset.top)
    }

    // MARK: Presentation

    /// Every button starts small and clear, ready to spring in.
    func prepareForPresentation() {
        UIView.performWithoutAnimation {
            for button in contentView.arrangedSubviews {
                button.alpha = 0
                button.transform = CGAffineTransform(scaleX: 0.5, y: 0.5)
            }
        }
    }

    /// The buttons spring in one after another across the animation.
    func performPresentationAnimation() {
        let buttons = contentView.arrangedSubviews
        guard !buttons.isEmpty else { return }
        let delay = 1 / CGFloat(buttons.count)
        let animator = UIViewPropertyAnimator.springAnimator(duration: 0.5, dampingRatio: 1, response: 0.2)
        for (index, button) in buttons.enumerated() {
            animator.addAnimations(
                {
                    button.alpha = 1
                    button.transform = .identity
                }, delayFactor: CGFloat(index) * delay)
        }
        animator.startAnimation()
    }

    private final class AttachmentTypeView: UIView {
        let button = UIButton(configuration: .glass())
        private let textLabel = UILabel()
        private let buttonHeight: NSLayoutConstraint
        private let kind: Kind

        var isVerticallyCompact = false {
            didSet { buttonHeight.constant = isVerticallyCompact ? 40 : 50 }
        }

        init(kind: Kind) {
            self.kind = kind
            buttonHeight = button.heightAnchor.constraint(equalToConstant: 50)
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = false
            button.configuration?.cornerStyle = .capsule
            button.translatesAutoresizingMaskIntoConstraints = false
            textLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(
                for: .systemFont(ofSize: 13, weight: .medium), maximumPointSize: 16)
            textLabel.adjustsFontForContentSizeCategory = true
            textLabel.textAlignment = .center
            textLabel.numberOfLines = 2
            textLabel.adjustsFontSizeToFitWidth = true
            textLabel.lineBreakMode = .byWordWrapping
            textLabel.translatesAutoresizingMaskIntoConstraints = false
            addSubview(button)
            addSubview(textLabel)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 76), buttonHeight,
                button.topAnchor.constraint(equalTo: topAnchor),
                button.leadingAnchor.constraint(equalTo: leadingAnchor),
                button.trailingAnchor.constraint(equalTo: trailingAnchor),
                textLabel.topAnchor.constraint(equalTo: button.bottomAnchor, constant: 8),
                textLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
                textLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
                textLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            let (title, image) = Self.content(kind)
            textLabel.text = title
            button.configuration?.image = image
            button.configuration?.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
                pointSize: 20, weight: .regular)
            isAccessibilityElement = true
            accessibilityLabel = title
            accessibilityTraits = .button
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func apply(theme: DiguesTheme) {
            button.configuration?.baseForegroundColor = UIColor(theme.composer.inputText)
            textLabel.textColor = UIColor(theme.composer.inputText)
        }

        // The button is a child of an accessibility element; activating the element taps it.
        override func accessibilityActivate() -> Bool {
            button.sendActions(for: .primaryActionTriggered)
            return true
        }

        private static func content(_ kind: Kind) -> (String, UIImage?) {
            switch kind {
            case .photos: (String(localized: "Photos"), UIImage(systemName: "photo.on.rectangle.angled"))
            case .camera: (String(localized: "Camera"), UIImage(systemName: "camera"))
            case .gif: (String(localized: "GIF"), UIImage(systemName: "photo.stack"))
            case .file: (String(localized: "File"), UIImage(systemName: "doc"))
            case .entry(let entry): (entry.displayName, icon(entry))
            case .contact: (String(localized: "Contact"), UIImage(systemName: "person.crop.circle"))
            case .location: (String(localized: "Location"), UIImage(systemName: "location"))
            case .apps: (String(localized: "Apps"), UIImage(systemName: "square.grid.2x2"))
            case .stickers: (String(localized: "Stickers"), ComposerStickerToggle.Control.stickerImage)
            }
        }

        /// The app's own icon (rounded, 24pt), its symbol or its emoji; the poll has no file and shows a chart.
        private static func icon(_ entry: AttachmentBar.Entry) -> UIImage? {
            let side: CGFloat = 24
            let rect = CGRect(x: 0, y: 0, width: side, height: side)
            switch entry.icon {
            case .app:
                guard let image = AttachmentBar.shared.iconImage(entry) else { return UIImage(systemName: "chart.bar") }
                return UIGraphicsImageRenderer(size: rect.size).image { _ in
                    UIBezierPath(roundedRect: rect, cornerRadius: 6).addClip()
                    image.draw(in: rect)
                }.withRenderingMode(.alwaysOriginal)
            case .symbol(let name):
                return UIImage(systemName: name) ?? UIImage(systemName: "square.grid.2x2")
            case .emoji(let emoji):
                let text = NSAttributedString(string: emoji, attributes: [.font: UIFont.systemFont(ofSize: 21)])
                let size = text.size()
                return UIGraphicsImageRenderer(size: rect.size).image { _ in
                    text.draw(at: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2))
                }.withRenderingMode(.alwaysOriginal)
            }
        }
    }
}
