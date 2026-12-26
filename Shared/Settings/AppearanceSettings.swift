import ImageIO
import SwiftUI

/// User-selected appearance and chat wallpaper preferences stored as JSON in UserDefaults.
/// Resolves into `DiguesTheme` instances for neutral app chrome and per-conversation styling.
struct AppearanceSettings: Codable, Hashable, Sendable {
    static let defaultThemeId = "default"

    var mode: NewDesignMode = .system
    /// `nil` means the theme's paired accent (or Digues Magenta when no theme wallpaper is set).
    var accentId: String?
    var customAccentHex: UInt32?
    /// `nil` follows the default wallpaper (Grain).
    var wallpaper: NewDesignWallpaperChoice?
    /// Per-conversation overrides keyed by `chatKey(accountId:chatId:)`. Local to this device.
    var chatStyles: [String: NewDesignChatStyle] = [:]

    static func chatKey(accountId: Int, chatId: Int) -> String { "\(accountId):\(chatId)" }

    init(
        mode: NewDesignMode = .system,
        accentId: String? = nil,
        customAccentHex: UInt32? = nil,
        wallpaper: NewDesignWallpaperChoice? = nil,
        chatStyles: [String: NewDesignChatStyle] = [:]
    ) {
        self.mode = mode
        self.accentId = accentId
        self.customAccentHex = customAccentHex
        self.wallpaper = wallpaper
        self.chatStyles = chatStyles
    }

    var colorScheme: ColorScheme? { mode.colorScheme }

    var hasExplicitAccent: Bool {
        explicitAccentPair() != nil
    }

    func resolvedFlavour(systemIsDark: Bool) -> NewDesignThemeFlavour {
        let isDark = mode == .dark || (mode == .system && systemIsDark)
        return isDark ? .dark : .light
    }

    func explicitAccentPair() -> NewDesignAccentPair? {
        if let customAccentHex {
            return NewDesignThemeCatalog.derivedAccentPair(from: customAccentHex)
        }
        if let accentId, let option = NewDesignThemeCatalog.accentOption(id: accentId) {
            return option.pair
        }
        return nil
    }

    /// Effective built-in swatch id when no custom hex is set, so the global grid always highlights the active color.
    var effectiveAccentId: String? {
        guard customAccentHex == nil else { return nil }
        return accentId
            ?? NewDesignWallpaperCatalog.defaultAccentId(for: wallpaper)
            ?? NewDesignThemeCatalog.defaultAccentOption.id
    }

    /// Matches a pill in the global Themes strip by the active accent color.
    var selectedThemeId: String? {
        guard let effectiveAccentId else { return nil }
        if effectiveAccentId == NewDesignThemeCatalog.defaultAccentOption.id {
            return Self.defaultThemeId
        }
        return effectiveAccentId
    }

    /// Matches a pill in a chat's Themes strip (`"default"` when inheriting from the app, else by active accent).
    func selectedChatThemeId(for chatStyle: NewDesignChatStyle?) -> String? {
        guard let chatStyle else { return Self.defaultThemeId }
        guard chatStyle.customAccentHex == nil else { return nil }
        let chatAccentId =
            chatStyle.accentId
            ?? NewDesignWallpaperCatalog.defaultAccentId(for: chatStyle.wallpaper)
        guard let chatAccentId else { return Self.defaultThemeId }
        return chatAccentId
    }

    /// Selecting a theme in the hero strip applies its accent and resets the chat wallpaper to Default (`nil`).
    mutating func selectTheme(_ themeId: String?) {
        accentId =
            themeId.flatMap { id in
                NewDesignThemeCatalog.accentOption(id: id)?.id
                    ?? NewDesignWallpaperCatalog.preset(id: id)?.defaultAccentId
            }
        customAccentHex = nil
        wallpaper = nil
    }

    /// Selecting a wallpaper in the Wallpaper picker changes ONLY the wallpaper, keeping the current accent.
    mutating func selectWallpaperOnly(_ choice: NewDesignWallpaperChoice) {
        let previousWallpaper = wallpaper
        if accentId == nil, customAccentHex == nil {
            if let previousAccent = NewDesignWallpaperCatalog.defaultAccentId(for: previousWallpaper) {
                accentId = previousAccent
            } else if NewDesignWallpaperCatalog.defaultAccentId(for: choice) != nil {
                accentId = NewDesignThemeCatalog.defaultAccentOption.id
            }
        }
        wallpaper = choice
        if let paired = NewDesignWallpaperCatalog.defaultAccentId(for: choice),
            accentId == paired, customAccentHex == nil
        {
            accentId = nil
        }
    }

    mutating func selectAccent(_ option: NewDesignAccentOption) {
        let isUnpairedDefault =
            option.id == NewDesignThemeCatalog.defaultAccentOption.id
            && NewDesignWallpaperCatalog.defaultAccentId(for: wallpaper) == nil
        accentId = isUnpairedDefault ? nil : option.id
        customAccentHex = nil
    }

    mutating func selectCustomAccent(_ hex: UInt32) {
        accentId = nil
        customAccentHex = hex
    }

    /// What `Automatic` resolves to globally (fixed wallpaper match, else Digues Magenta).
    func globalAutoAccentPair() -> NewDesignAccentPair {
        if let id = NewDesignWallpaperCatalog.defaultAccentId(for: wallpaper),
            let option = NewDesignThemeCatalog.accentOption(id: id)
        {
            return option.pair
        }
        return NewDesignThemeCatalog.defaultAccentPair
    }

    /// Effective global accent (explicit pick, else global `Automatic`).
    func resolvedAccentPair() -> NewDesignAccentPair {
        explicitAccentPair() ?? globalAutoAccentPair()
    }

    /// What `Automatic` resolves to for a chat: chat fixed wallpaper match, else the global effective accent.
    func chatAutoAccentPair(for chat: NewDesignChatStyle?) -> NewDesignAccentPair {
        if let id = NewDesignWallpaperCatalog.defaultAccentId(for: chat?.wallpaper),
            let option = NewDesignThemeCatalog.accentOption(id: id)
        {
            return option.pair
        }
        return resolvedAccentPair()
    }

    /// Priority: chat explicit -> chat fixed wallpaper -> global explicit -> global fixed wallpaper -> Digues Magenta.
    func resolvedChatAccentPair(for chat: NewDesignChatStyle?) -> NewDesignAccentPair {
        chat?.explicitAccentPair() ?? chatAutoAccentPair(for: chat)
    }

    /// Neutral app chrome tinted solely with the global accent pair so wallpapers stay scoped to chats.
    func appTheme(isDark: Bool) -> DiguesTheme {
        NewDesignThemeFlavour.appChromeTheme(
            flavour: resolvedFlavour(systemIsDark: isDark),
            accentPair: resolvedAccentPair()
        )
    }

    func chatTheme(
        isDark: Bool,
        chat: String? = nil,
        photo: (String) -> WallpaperImage? = { _ in nil }
    ) -> DiguesTheme {
        let flavour = resolvedFlavour(systemIsDark: isDark)
        let style = chat.flatMap { chatStyles[$0] }
        let accentPair = resolvedChatAccentPair(for: style)
        let wallpaperChoice = style?.wallpaper ?? wallpaper

        let resolvedWallpaper: DiguesTheme.WallpaperPalette
        switch wallpaperChoice {
        case nil:
            resolvedWallpaper = NewDesignWallpaperCatalog.palette(forId: nil, flavour: flavour, accentDeep: accentPair.deep)
        case .plain:
            resolvedWallpaper = NewDesignWallpaperCatalog.palette(
                forId: NewDesignWallpaperCatalog.noneId, flavour: flavour, accentDeep: accentPair.deep)
        case .preset(let id):
            resolvedWallpaper = NewDesignWallpaperCatalog.palette(forId: id, flavour: flavour, accentDeep: accentPair.deep)
        case .photo(let file, let blurred, let dimmed):
            if let image = photo(file) {
                resolvedWallpaper = .init(
                    kind: .photo(image, blurred: blurred, dimmed: dimmed),
                    baseBackground: Color(hex: flavour.palette.canvas),
                    meshColors: [],
                    patternIntensity: 0,
                    patternId: "")
            } else {
                resolvedWallpaper = NewDesignWallpaperCatalog.palette(
                    forId: nil, flavour: flavour, accentDeep: accentPair.deep)
            }
        }
        return flavour.theme(accentPair: accentPair, wallpaper: resolvedWallpaper)
    }

    func theme(
        isDark: Bool,
        chat: String? = nil,
        photo: (String) -> WallpaperImage? = { _ in nil }
    ) -> DiguesTheme {
        if let chat {
            return chatTheme(isDark: isDark, chat: chat, photo: photo)
        }
        return appTheme(isDark: isDark)
    }

    /// A removed profile takes its conversation styles; the store then prunes photos nothing else uses.
    mutating func forget(accountId: Int) {
        let prefix = "\(accountId):"
        chatStyles = chatStyles.filter { !$0.key.hasPrefix(prefix) }
    }

    fileprivate var wallpaperFiles: Set<String> {
        var files: [String] = []
        if case .photo(let file, _, _) = wallpaper {
            files.append(file)
        }
        for style in chatStyles.values {
            if case .photo(let file, _, _) = style.wallpaper {
                files.append(file)
            }
        }
        return Set(files)
    }

    // MARK: - Codable

    private enum CodingKeys: String, CodingKey {
        case mode, accentId, customAccentHex, wallpaper, chatStyles
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let modeRaw = try? container.decodeIfPresent(String.self, forKey: .mode)
        self.mode = modeRaw.flatMap(NewDesignMode.init(rawValue:)) ?? .system
        if let rawAccent = try? container.decodeIfPresent(String.self, forKey: .accentId),
            NewDesignThemeCatalog.accentOption(id: rawAccent) != nil
        {
            self.accentId = rawAccent
        } else {
            self.accentId = nil
        }
        self.customAccentHex =
            self.accentId == nil ? (try? container.decodeIfPresent(UInt32.self, forKey: .customAccentHex)) : nil
        self.wallpaper = try? container.decodeIfPresent(NewDesignWallpaperChoice.self, forKey: .wallpaper)
        self.chatStyles = (try? container.decodeIfPresent([String: NewDesignChatStyle].self, forKey: .chatStyles)) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(mode, forKey: .mode)
        try container.encodeIfPresent(accentId, forKey: .accentId)
        try container.encodeIfPresent(customAccentHex, forKey: .customAccentHex)
        try container.encodeIfPresent(wallpaper, forKey: .wallpaper)
        if !chatStyles.isEmpty {
            try container.encode(chatStyles, forKey: .chatStyles)
        }
    }
}

enum NewDesignWallpaperChoice: Codable, Hashable, Sendable {
    case plain
    case preset(String)
    case photo(file: String, blurred: Bool, dimmed: Bool)

    private enum CodingKeys: String, CodingKey {
        case plain, preset, photo
    }

    private enum PresetKeys: String, CodingKey { case _0 }
    private enum PhotoKeys: String, CodingKey { case file, blurred, dimmed }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.plain) {
            self = .plain
        } else if let nested = try? container.nestedContainer(keyedBy: PresetKeys.self, forKey: .preset),
            let id = try? nested.decode(String.self, forKey: ._0)
        {
            let canonical = NewDesignWallpaperCatalog.canonicalId(id)
            if canonical == NewDesignWallpaperCatalog.noneId || !NewDesignWallpaperCatalog.isKnownPresetId(canonical) {
                self = .plain
            } else {
                self = .preset(canonical)
            }
        } else if let nested = try? container.nestedContainer(keyedBy: PhotoKeys.self, forKey: .photo),
            let file = try? nested.decode(String.self, forKey: .file)
        {
            let blurred = (try? nested.decode(Bool.self, forKey: .blurred)) ?? false
            let dimmed = (try? nested.decode(Bool.self, forKey: .dimmed)) ?? false
            self = .photo(file: file, blurred: blurred, dimmed: dimmed)
        } else {
            self = .plain
        }
    }
}

struct NewDesignChatStyle: Codable, Hashable, Sendable {
    var accentId: String?
    var customAccentHex: UInt32?
    var wallpaper: NewDesignWallpaperChoice?

    var hasExplicitAccent: Bool {
        explicitAccentPair() != nil
    }

    func explicitAccentPair() -> NewDesignAccentPair? {
        if let customAccentHex {
            return NewDesignThemeCatalog.derivedAccentPair(from: customAccentHex)
        }
        if let accentId, let option = NewDesignThemeCatalog.accentOption(id: accentId) {
            return option.pair
        }
        return nil
    }

    mutating func selectTheme(_ themeId: String?) {
        accentId =
            themeId.flatMap { id in
                NewDesignThemeCatalog.accentOption(id: id)?.id
                    ?? NewDesignWallpaperCatalog.preset(id: id)?.defaultAccentId
            }
        customAccentHex = nil
        wallpaper = nil
    }

    mutating func selectWallpaperOnly(
        _ choice: NewDesignWallpaperChoice,
        fallbackAccentId: String?,
        fallbackCustomHex: UInt32?
    ) {
        let previousWallpaper = wallpaper
        if accentId == nil, customAccentHex == nil {
            if let previousAccent = NewDesignWallpaperCatalog.defaultAccentId(for: previousWallpaper) {
                accentId = previousAccent
            } else if NewDesignWallpaperCatalog.defaultAccentId(for: choice) != nil {
                accentId = fallbackAccentId
                customAccentHex = fallbackCustomHex
            }
        }
        wallpaper = choice
        if let paired = NewDesignWallpaperCatalog.defaultAccentId(for: choice),
            accentId == paired, customAccentHex == nil
        {
            accentId = nil
        }
    }

    mutating func selectAccent(_ option: NewDesignAccentOption) {
        accentId = option.id
        customAccentHex = nil
    }

    mutating func selectCustomAccent(_ hex: UInt32) {
        accentId = nil
        customAccentHex = hex
    }
}

// MARK: - Store

/// Owns the persisted `AppearanceSettings` and the photos chat backgrounds use.
@MainActor @Observable
final class AppearanceStore {
    #if os(macOS)
        static let shared = AppearanceStore()
    #endif
    static let defaultsKey = "appearance"
    static let photoDirectory = URL.applicationSupportDirectory.appending(path: "Wallpapers", directoryHint: .isDirectory)

    var settings: AppearanceSettings {
        didSet {
            guard settings != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(settings), forKey: Self.defaultsKey)
            if settings.wallpaper != oldValue.wallpaper || settings.chatStyles != oldValue.chatStyles {
                discardPhotos(oldValue.wallpaperFiles.subtracting(settings.wallpaperFiles))
            }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    /// Pruning deletes unknown files here, so tests pass their own directory.
    @ObservationIgnored private let photoDirectory: URL
    /// Only prune orphaned files when stored settings existed and decoded cleanly.
    @ObservationIgnored private let canPruneOrphanedPhotos: Bool
    @ObservationIgnored private var photos: [String: WallpaperImage] = [:]
    @ObservationIgnored private var draftPhotos: [String: Data] = [:]

    init(defaults: UserDefaults = .standard, photoDirectory: URL = AppearanceStore.photoDirectory) {
        self.defaults = defaults
        self.photoDirectory = photoDirectory
        let decoded = defaults.data(forKey: Self.defaultsKey)
            .flatMap { try? JSONDecoder().decode(AppearanceSettings.self, from: $0) }
        settings = decoded ?? AppearanceSettings()
        canPruneOrphanedPhotos = decoded != nil
        if canPruneOrphanedPhotos {
            Task { [weak self] in
                await self?.pruneOrphanedPhotos()
            }
        }
    }

    func pruneOrphanedPhotos() async {
        guard canPruneOrphanedPhotos else { return }
        let existing = await Self.listPhotoFiles(in: photoDirectory)
        guard !existing.isEmpty else { return }
        let referenced = settings.wallpaperFiles.union(photos.keys).union(draftPhotos.keys)
        let orphans = existing.subtracting(referenced)
        guard !orphans.isEmpty else { return }
        await Self.removePhotos(orphans, directory: photoDirectory)
    }

    func update(_ change: (inout AppearanceSettings) -> Void) {
        var next = settings
        change(&next)
        settings = next
    }

    func updateChat(_ chat: String, _ change: (inout NewDesignChatStyle) -> Void) {
        var style = settings.chatStyles[chat] ?? NewDesignChatStyle()
        change(&style)
        settings.chatStyles[chat] = style == NewDesignChatStyle() ? nil : style
    }

    func theme(isDark: Bool, chat: String? = nil) -> DiguesTheme {
        settings.theme(isDark: isDark, chat: chat, photo: photo(named:))
    }

    func appTheme(isDark: Bool) -> DiguesTheme {
        settings.appTheme(isDark: isDark)
    }

    func chatTheme(isDark: Bool, chat: String? = nil) -> DiguesTheme {
        settings.chatTheme(isDark: isDark, chat: chat, photo: photo(named:))
    }

    func photo(named file: String) -> WallpaperImage? { photos[file] }

    /// Keep persisted photo handles ready before a chat or theme tile asks for its first frame.
    func prepareWallpapers() async {
        let needed = settings.wallpaperFiles.subtracting(photos.keys)
        guard !needed.isEmpty else { return }
        let loaded = await Self.readPhotos(needed, directory: photoDirectory)
        guard !Task.isCancelled else { return }
        let current = settings.wallpaperFiles
        for (file, image) in loaded where current.contains(file) { photos[file] = image }
    }

    @concurrent private static func readPhotos(_ files: Set<String>, directory: URL) async -> [String: WallpaperImage] {
        var images: [String: WallpaperImage] = [:]
        for file in files where !Task.isCancelled && isFileName(file) {
            images[file] = WallpaperImage.readWallpaper(at: directory.appending(path: file))
        }
        return images
    }

    func importPhoto(_ data: Data) async throws -> String {
        let (image, jpeg) = try await Self.preparePhoto(data)
        try Task.checkCancellation()
        let file = "\(UUID().uuidString).jpg"
        photos[file] = image
        draftPhotos[file] = jpeg
        return file
    }

    /// The draft stays in memory until Apply, so cancelling or quitting leaves no private photo on disk.
    func persistPhoto(file: String) async throws {
        guard Self.isFileName(file), let data = draftPhotos[file] else { return }
        try await Self.writePhoto(data, file: file, directory: photoDirectory)
        draftPhotos[file] = nil
        guard !Task.isCancelled else {
            discardPhotos([file])
            throw CancellationError()
        }
    }

    @concurrent private static func preparePhoto(_ data: Data) async throws -> (WallpaperImage, Data) {
        try Task.checkCancellation()
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let pixels = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }
        let image = WallpaperImage.fromWallpaperPixels(pixels)
        guard let jpeg = image.jpegData(compressionQuality: 0.85) else { throw CocoaError(.fileWriteUnknown) }
        try Task.checkCancellation()
        return (image, jpeg)
    }

    @concurrent private static func writePhoto(_ data: Data, file: String, directory: URL) async throws {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appending(path: file), options: .atomic)
    }

    func discardPhotos(_ candidates: Set<String>) {
        var files = candidates.subtracting(settings.wallpaperFiles).filter(Self.isFileName)
        for file in files {
            photos[file] = nil
            if draftPhotos.removeValue(forKey: file) != nil { files.remove(file) }
        }
        guard !files.isEmpty else { return }
        Task { [photoDirectory] in await Self.removePhotos(files, directory: photoDirectory) }
    }

    @concurrent private static func removePhotos(_ files: Set<String>, directory: URL) async {
        for file in files {
            try? FileManager.default.removeItem(at: directory.appending(path: file))
        }
    }

    @concurrent private static func listPhotoFiles(in directory: URL) async -> Set<String> {
        guard
            let entries = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        else { return [] }
        var files: Set<String> = []
        for url in entries {
            let isRegular = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            if isRegular { files.insert(url.lastPathComponent) }
        }
        return files
    }

    private nonisolated static func isFileName(_ value: String) -> Bool {
        !value.isEmpty && value != "." && value != ".." && value == (value as NSString).lastPathComponent
    }
}
