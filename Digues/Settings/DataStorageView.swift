import Chatmail
import SwiftUI
import UniformTypeIdentifiers

/// The active profile's download, sending and deletion settings, as core stores them.
@MainActor @Observable final class DataStorageSettings {
    static let downloadLimits = [0, 160 * 1024, 640 * 1024, 5 * 1024 * 1024, 25 * 1024 * 1024]
    /// Core's `media_quality`: 0 balanced, 1 worse.
    static let mediaQualities = [0, 1]
    static let deleteAfters = [0, 3600, 86_400, 604_800, 3_024_000, 31_536_000]

    let client: any CoreClient
    let accountId: Int
    /// nil until read, and after a failed read: a row without a value can't be changed.
    private(set) var downloadLimit: Int?
    private(set) var mediaQuality: Int?
    private(set) var deleteAfter: Int?
    var error: String?
    /// nil until measured; kept across a failed measurement so a good figure never blanks.
    private(set) var usage: StorageUsage?
    private(set) var usageFailed = false
    /// One write at a time, so a slow failure can't roll back over a newer choice.
    private(set) var writing = false
    @ObservationIgnored private let measuring = Coalescer()
    @ObservationIgnored let cacheDirectory: URL

    init(client: any CoreClient, accountId: Int, cacheDirectory: URL = StorageUsage.cacheDirectory) {
        self.client = client
        self.accountId = accountId
        self.cacheDirectory = cacheDirectory
    }

    /// Runs again each time the screen comes back; it only fills values not read yet, never clears one.
    func load() async {
        guard !writing else { return }
        async let limit = read("download_limit")
        async let quality = read("media_quality")
        async let delete = read("delete_device_after")
        let (newLimit, newQuality, newDelete) = await (limit, quality, delete)
        guard !Task.isCancelled, !writing else { return }
        downloadLimit = downloadLimit ?? newLimit
        mediaQuality = mediaQuality ?? newQuality
        deleteAfter = deleteAfter ?? newDelete
        let complete = downloadLimit != nil && mediaQuality != nil && deleteAfter != nil
        error = complete ? nil : String(localized: "Couldn't load some settings. Try again later")
    }

    func measureUsage() async {
        await measuring.run { [self] in
            let measured = await StorageUsage.measure(client, accountId: accountId, cacheDirectory: cacheDirectory)
            usageFailed = measured == nil
            if let measured { usage = measured }
        }.value
    }

    private func read(_ key: String) async -> Int? {
        // An unset key reads as nil, which is core's default 0; only a thrown read counts as failed.
        do { return Int(try await client.getConfig(accountId: accountId, key: key) ?? "0") } catch { return nil }
    }

    @discardableResult
    private func set(_ key: ReferenceWritableKeyPath<DataStorageSettings, Int?>, _ name: String, to value: Int) async -> Bool {
        guard !writing else { return false }
        writing = true
        defer { writing = false }
        let previous = self[keyPath: key]
        self[keyPath: key] = value
        do {
            try await client.setConfig(accountId: accountId, key: name, value: String(value))
            error = nil
            return true
        } catch {
            self[keyPath: key] = previous
            self.error = error.localizedDescription
            return false
        }
    }

    func setDownloadLimit(_ value: Int) async { await set(\.downloadLimit, "download_limit", to: value) }
    func setMediaQuality(_ value: Int) async { await set(\.mediaQuality, "media_quality", to: value) }
    /// Core deletes at once, so the sizes are measured again after it.
    func setDeleteAfter(_ value: Int) async {
        if await set(\.deleteAfter, "delete_device_after", to: value) { await measureUsage() }
    }

    /// Only a shorter age deletes messages straight away; turning deletion off or waiting longer doesn't.
    nonisolated static func needsWarning(from current: Int, to new: Int) -> Bool {
        new != 0 && (current == 0 || new < current)
    }

    /// Messages that a new deletion age would remove now; nil if core can't say.
    func deletionCount(olderThan seconds: Int) async -> Int? {
        try? await client.request("estimate_auto_deletion_count", [accountId, false, seconds], as: Int.self)
    }

    static func downloadLimitTitle(_ bytes: Int) -> String {
        bytes == 0
            ? String(localized: "Any Size")
            : String(localized: "Up to \(bytes.formatted(.byteCount(style: .binary)))")
    }

    static func mediaQualityTitle(_ value: Int) -> String {
        value == 1 ? String(localized: "Save Data") : String(localized: "Balanced")
    }

    static func deleteAfterTitle(_ seconds: Int) -> String {
        switch seconds {
        case 0: String(localized: "Never")
        case 3600: String(localized: "After 1 Hour")
        case 86_400: String(localized: "After 1 Day")
        case 604_800: String(localized: "After 1 Week")
        case 3_024_000: String(localized: "After 5 Weeks")
        case 31_536_000: String(localized: "After 1 Year")
        default: String(localized: "After \(age(seconds))")
        }
    }

    /// The age after "older than" in the deletion alert, so each language can inflect it there.
    static func ageTitle(_ seconds: Int) -> String {
        switch seconds {
        case 3600:
            String(
                localized: "olderThan.1hour", defaultValue: "1 hour",
                comment: "Follows \"older than\" in the Delete Old Messages alert")
        case 86_400:
            String(
                localized: "olderThan.1day", defaultValue: "1 day",
                comment: "Follows \"older than\" in the Delete Old Messages alert")
        case 604_800:
            String(
                localized: "olderThan.1week", defaultValue: "1 week",
                comment: "Follows \"older than\" in the Delete Old Messages alert")
        case 3_024_000:
            String(
                localized: "olderThan.5weeks", defaultValue: "5 weeks",
                comment: "Follows \"older than\" in the Delete Old Messages alert")
        case 31_536_000:
            String(
                localized: "olderThan.1year", defaultValue: "1 year",
                comment: "Follows \"older than\" in the Delete Old Messages alert")
        default: age(seconds)
        }
    }

    private static func age(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 1))
    }

    /// The fixed choices, plus a value set elsewhere so it still shows as selected.
    nonisolated static func choices(_ fixed: [Int], current: Int?) -> [Int] {
        guard let current, !fixed.contains(current) else { return fixed }
        return (fixed + [current]).sorted()
    }
}

/// Settings → Data and Storage.
struct DataStorageView: View {
    @Environment(\.diguesTheme) private var theme
    @State private var settings: DataStorageSettings

    init(client: any CoreClient, accountId: Int) {
        _settings = State(initialValue: DataStorageSettings(client: client, accountId: accountId))
    }

    var body: some View {
        List {
            Group {
                Section {
                    TabNavigationLink {
                        StorageView(settings: settings)
                    } label: {
                        SettingsValueRow(
                            title: "Storage",
                            value: settings.usage.map { $0.total.formatted(.byteCount(style: .file, spellsOutZero: false)) } ?? ""
                        )
                    }
                }
                Section {
                    TabNavigationLink {
                        SettingsChoiceView(
                            title: "Auto-Download",
                            choices: DataStorageSettings.choices(
                                DataStorageSettings.downloadLimits, current: settings.downloadLimit),
                            selected: { settings.downloadLimit }, label: DataStorageSettings.downloadLimitTitle,
                            footer: "Messages over the limit show a download button", error: { settings.error }
                        ) { value in Task { await settings.setDownloadLimit(value) } }
                    } label: {
                        SettingsValueRow(
                            title: "Auto-Download",
                            value: settings.downloadLimit.map(DataStorageSettings.downloadLimitTitle) ?? "")
                    }
                    .disabled(settings.downloadLimit == nil)
                } header: {
                    Text("Downloads")
                } footer: {
                    Text("Messages over the limit show a download button")
                }
                Section {
                    TabNavigationLink {
                        SettingsChoiceView(
                            title: "Media Quality", choices: DataStorageSettings.mediaQualities,
                            selected: { settings.mediaQuality }, label: DataStorageSettings.mediaQualityTitle,
                            footer: "Save Data sends smaller photos to use less data. Videos and voice messages aren't affected",
                            error: { settings.error }
                        ) { value in Task { await settings.setMediaQuality(value) } }
                    } label: {
                        SettingsValueRow(
                            title: "Media Quality", value: settings.mediaQuality.map(DataStorageSettings.mediaQualityTitle) ?? "")
                    }
                    .disabled(settings.mediaQuality == nil)
                } header: {
                    Text("Sending")
                } footer: {
                    Text("Save Data sends smaller photos to use less data. Videos and voice messages aren't affected")
                }
                if let error = settings.error {
                    Section { Text(error).foregroundStyle(theme.list.destructive) }
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Data and Storage")
        .navigationBarTitleDisplayMode(.inline)
        // Runs again on coming back from a pushed screen, after Clear Cache or a deletion there.
        .task {
            async let load: Void = settings.load()
            async let measure: Void = settings.measureUsage()
            _ = await (load, measure)
        }
    }
}

/// A list of values with a checkmark on the current one; picking one applies it at once.
struct SettingsChoiceView: View {
    let title: LocalizedStringKey
    let choices: [Int]
    /// Read in `body`, so the checkmark follows the settings while this screen is pushed.
    let selected: () -> Int?
    let label: (Int) -> String
    var footer: LocalizedStringKey?
    /// A failed save, shown here because the checkmark has already snapped back.
    var error: () -> String? = { nil }
    let pick: (Int) -> Void
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        List {
            Group {
                Section {
                    let selected = selected()
                    ForEach(choices, id: \.self) { value in
                        Button {
                            pick(value)
                        } label: {
                            HStack {
                                Text(label(value)).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                                Spacer()
                                // Always laid out, so choosing another row moves nothing.
                                Image(systemName: "checkmark")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(theme.accent)
                                    .opacity(value == selected ? 1 : 0)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(value == selected ? .isSelected : [])
                    }
                } footer: {
                    if let footer { Text(footer) }
                }
                if let error = error() {
                    Section { Text(error).foregroundStyle(theme.list.destructive) }
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What one profile keeps on this iPhone, by kind, plus the app's cache shared by every profile.
nonisolated struct StorageUsage: Equatable {
    var media: Int64 = 0
    var voice: Int64 = 0
    var files: Int64 = 0
    var apps: Int64 = 0
    /// The database: messages, contacts and keys.
    var messages: Int64 = 0
    var cache: Int64 = 0
    var total: Int64 { media + voice + files + apps + messages + cache }

    static var cacheDirectory: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0] }

    /// nil when core can't say where the profile keeps its files.
    static func measure(_ client: any CoreClient, accountId: Int, cacheDirectory: URL) async -> StorageUsage? {
        guard let path = try? await client.request("get_blob_dir", [accountId], as: String?.self) else { return nil }
        return await measure(blobs: URL(filePath: path, directoryHint: .isDirectory), cacheDirectory: cacheDirectory)
    }

    /// Logical sizes, as core counts them. The database and its write-ahead log sit beside the blob folder.
    @concurrent nonisolated static func measure(blobs: URL, cacheDirectory: URL) async -> StorageUsage {
        var usage = StorageUsage()
        var types: [String: UTType?] = [:]
        for (url, size) in files(in: blobs) {
            let ext = url.pathExtension.lowercased()
            let type = types[ext] ?? UTType(filenameExtension: ext)
            types[ext] = type
            if ext == "xdc" {
                usage.apps += size
            } else if type?.conforms(to: .image) == true || type?.conforms(to: .movie) == true {
                usage.media += size
            } else if type?.conforms(to: .audio) == true {
                usage.voice += size
            } else {
                usage.files += size
            }
        }
        let profile =
            (try? FileManager.default.contentsOfDirectory(
                at: blobs.deletingLastPathComponent(), includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])) ?? []
        usage.messages = profile.reduce(0) { sum, url in
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            return values?.isRegularFile == true ? sum + Int64(values?.fileSize ?? 0) : sum
        }
        usage.cache = files(in: cacheDirectory).reduce(0) { $0 + $1.size }
        return usage
    }

    nonisolated private static func files(in directory: URL) -> [(url: URL, size: Int64)] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        guard let walk = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys)) else {
            return []
        }
        return walk.compactMap { item in
            guard let url = item as? URL, let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true
            else { return nil }
            return (url, Int64(values.fileSize ?? 0))
        }
    }

    /// Link previews, the app catalogue and system caches; each comes back when needed.
    @concurrent nonisolated static func clearCache(in directory: URL) async {
        let items = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for item in items { try? FileManager.default.removeItem(at: item) }
    }
}

/// Settings → Data and Storage → Storage, for the active profile.
struct StorageView: View {
    let settings: DataStorageSettings
    @Environment(\.diguesTheme) private var theme
    @Environment(AppModel.self) private var model
    @State private var clearing = false

    /// nil when the profile has neither, so each sentence uses its own "this profile" wording.
    private var profileName: String? {
        let profile = model.profiles.profiles.first { $0.id == settings.accountId }
        return [profile?.name, profile?.address].compactMap { $0 }.first { !$0.isEmpty }
    }

    var body: some View {
        List {
            Group {
                Section {
                    row("Total", \.total)
                }
                Section {
                    ForEach(StorageKind.allCases, id: \.self) { kind in
                        TabNavigationLink {
                            StorageItemsView(settings: settings, kind: kind)
                        } label: {
                            row(kind.title, kind.usage)
                        }
                    }
                    row("Messages", \.messages)
                } header: {
                    Text("On This iPhone")
                } footer: {
                    // One line either way, so a failure moves nothing below.
                    if settings.usageFailed {
                        Text("Couldn't check storage for this profile")
                    } else if let profileName {
                        Text("Space \(profileName) uses on this iPhone")
                    } else {
                        Text("Space this profile uses on this iPhone")
                    }
                }
                Section {
                    row("Cache", \.cache)
                    Button {
                        clearing = true
                        Task {
                            LinkPreviewStore.clearCache()
                            URLCache.shared.removeAllCachedResponses()
                            await StorageUsage.clearCache(in: settings.cacheDirectory)
                            await settings.measureUsage()
                            clearing = false
                        }
                    } label: {
                        Text("Clear Cache").font(DiguesTypography.listRowTitle)
                    }
                    .disabled(clearing || (settings.usage?.cache ?? 0) == 0)
                } footer: {
                    Text(
                        "Link previews and other temporary files for all profiles. Your messages, photos, and files won't be deleted"
                    )
                }
                Section {
                    TabNavigationLink {
                        DeleteOldMessagesView(settings: settings, profileName: profileName)
                    } label: {
                        SettingsValueRow(
                            title: "Delete Old Messages",
                            value: settings.deleteAfter.map(DataStorageSettings.deleteAfterTitle) ?? "")
                    }
                    .disabled(settings.deleteAfter == nil)
                } footer: {
                    if let profileName { Text("Applies to \(profileName)") } else { Text("Applies to this profile") }
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Storage")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if settings.usage == nil {
                await settings.load()
                await settings.measureUsage()
            }
        }
    }

    /// A placeholder of the same height holds each row's place until the sizes arrive.
    private func row(_ title: LocalizedStringKey, _ size: KeyPath<StorageUsage, Int64>) -> some View {
        let value = settings.usage?[keyPath: size] ?? 0
        return HStack(spacing: 0) {
            Text(title).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
            Spacer(minLength: 8)
            Text(value.formatted(.byteCount(style: .file, spellsOutZero: false)))
                .font(DiguesTypography.listRowDetail).foregroundStyle(theme.list.secondaryText)
                .redacted(reason: settings.usage == nil ? .placeholder : [])
        }
    }
}

/// The deletion ages; a shorter age than the current one asks first, with how many messages it removes now.
private struct DeleteOldMessagesView: View {
    let settings: DataStorageSettings
    let profileName: String?
    @State private var pending: (seconds: Int, count: Int?)?
    /// The count for the last pick; a newer pick or leaving the screen cancels it.
    @State private var estimate: Task<Void, Never>?

    var body: some View {
        SettingsChoiceView(
            title: "Delete Old Messages",
            choices: DataStorageSettings.choices(DataStorageSettings.deleteAfters, current: settings.deleteAfter),
            selected: { settings.deleteAfter }, label: DataStorageSettings.deleteAfterTitle,
            footer:
                "Deletes messages from this iPhone after the chosen time. Saved Messages are kept. Your other devices and the people you chat with keep their messages",
            error: { settings.error }
        ) { pick($0) }
        .onDisappear { estimate?.cancel() }
        .alert(
            "Delete Old Messages?",
            isPresented: Binding {
                pending != nil
            } set: {
                if !$0 { pending = nil }
            },
            presenting: pending
        ) { pending in
            Button("Delete", role: .destructive) { Task { await settings.setDeleteAfter(pending.seconds) } }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            let age = DataStorageSettings.ageTitle(pending.seconds)
            let warning =
                profileName.map {
                    String(
                        localized: "Messages in \($0) older than \(age) will be deleted from this iPhone, now and in the future.")
                }
                ?? String(
                    localized:
                        "Messages in this profile older than \(age) will be deleted from this iPhone, now and in the future.")
            // Both parts are already localized; the count line is its own string so it needs no variant per profile wording.
            Text(verbatim: pending.count.map { warning + "\n\n" + String(localized: "Messages deleted now: \($0)") } ?? warning)
        }
    }

    private func pick(_ seconds: Int) {
        estimate?.cancel()
        guard DataStorageSettings.needsWarning(from: settings.deleteAfter ?? 0, to: seconds) else {
            Task { await settings.setDeleteAfter(seconds) }
            return
        }
        estimate = Task {
            let count = await settings.deletionCount(olderThan: seconds)
            guard !Task.isCancelled else { return }
            pending = (seconds, count)
        }
    }
}
