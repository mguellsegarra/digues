import Compression
import Foundation
import Testing

@testable import Digues

@MainActor
struct AttachmentBarTests {
    /// A bar on a temporary folder and defaults suite; `clean` removes both.
    private func makeBar() throws -> (AttachmentBar, URL, UserDefaults, clean: () -> Void) {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = "attachment-bar-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let clean = {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        return (AttachmentBar(directory: directory, defaults: defaults), directory, defaults, clean)
    }

    private func add(_ bar: AttachmentBar, _ appId: String) async throws {
        try await bar.add(
            appId: appId, name: appId, summary: "", fileName: "\(appId).xdc", file: Data("zip".utf8), icon: Data("png".utf8))
    }

    @Test func startsWithThePollAndKeepsAddedAppsOnDiskAcrossLaunches() async throws {
        let (bar, directory, defaults, clean) = try makeBar()
        defer { clean() }
        #expect(bar.entries == [.poll])
        #expect(bar.isDefault)

        try await add(bar, "chess")
        let chess = try #require(bar.entries.last)
        let file = try #require(bar.fileURL(chess))
        #expect(file.lastPathComponent == "chess.xdc")
        #expect(try Data(contentsOf: file) == Data("zip".utf8))
        bar.setIcon(.emoji("♟️"), for: chess.id)

        let reopened = AttachmentBar(directory: directory, defaults: defaults)
        #expect(reopened.entries.map(\.appId) == [PollSchema.appId, "chess"])
        #expect(reopened.entries.last?.icon == .emoji("♟️"))
    }

    @Test func refusesAFourthAppAndTheSameAppTwice() async throws {
        let (bar, _, _, clean) = try makeBar()
        defer { clean() }
        try await add(bar, "a")
        await #expect(throws: AttachmentBar.AddError.self) { try await add(bar, "a") }
        try await add(bar, "b")
        await #expect(throws: AttachmentBar.AddError.self) { try await add(bar, "c") }
        #expect(bar.entries.map(\.appId) == [PollSchema.appId, "a", "b"])
    }

    @Test func removingThePollAndAddingItBackNeedsNoFile() async throws {
        let (bar, _, _, clean) = try makeBar()
        defer { clean() }
        bar.remove(atOffsets: [0])
        #expect(bar.entries.isEmpty)
        try await bar.add(appId: PollSchema.appId, name: "Poll", summary: "", fileName: "p.xdc", file: Data(), icon: nil)
        #expect(bar.entries == [.poll])
    }

    @Test func dropsAnAppWhoseFileIsGoneAndResetKeepsOnlyThePoll() async throws {
        let (bar, directory, defaults, clean) = try makeBar()
        defer { clean() }
        try await add(bar, "a")
        try await add(bar, "b")
        bar.move(fromOffsets: [2], toOffset: 0)
        #expect(bar.entries.map(\.appId) == ["b", PollSchema.appId, "a"])
        let a = try #require(bar.entries.last)
        try FileManager.default.removeItem(at: directory.appending(path: a.id.uuidString))
        #expect(AttachmentBar(directory: directory, defaults: defaults).entries.map(\.appId) == ["b", PollSchema.appId])

        bar.reset()
        #expect(bar.entries == [.poll])
    }

    @Test func changingTheAppOfAnEntryKeepsItsPlaceEvenWithAFullBar() async throws {
        let (bar, directory, defaults, clean) = try makeBar()
        defer { clean() }
        try await add(bar, "a")
        try await add(bar, "b")
        // The poll's place takes another app, and the poll can come back in the place of "b".
        let chess = try await bar.add(
            appId: "chess", name: "Chess", summary: "", fileName: "chess.xdc", file: Data("zip".utf8), icon: nil,
            replacing: AttachmentBar.Entry.poll.id)
        #expect(bar.entries.map(\.appId) == ["chess", "a", "b"])
        #expect(chess != AttachmentBar.Entry.poll.id)
        let b = try #require(bar.entries.last)
        try await bar.add(
            appId: PollSchema.appId, name: "", summary: "", fileName: "", file: Data(), icon: nil, replacing: b.id)
        #expect(bar.entries.map(\.appId) == ["chess", "a", PollSchema.appId])
        await #expect(throws: AttachmentBar.AddError.self) {
            try await bar.add(
                appId: "a", name: "", summary: "", fileName: "a.xdc", file: Data(), icon: nil, replacing: chess)
        }
        // Replacing an app gives the new one its own id and folder, in the same place.
        let a = try #require(bar.entries.first { $0.appId == "a" })
        try await bar.add(
            appId: "a2", name: "A2", summary: "", fileName: "a2.xdc", file: Data("v2".utf8), icon: nil, replacing: a.id)
        let a2 = try #require(bar.entries.first { $0.appId == "a2" })
        #expect(a2.id != a.id)
        #expect(try Data(contentsOf: #require(bar.fileURL(a2))) == Data("v2".utf8))
        #expect(
            AttachmentBar(directory: directory, defaults: defaults).entries.map(\.appId) == ["chess", "a2", PollSchema.appId])
    }

    @Test func skipsAnEntryItCantReadAndKeepsTheRest() throws {
        let (_, directory, defaults, clean) = try makeBar()
        defer { clean() }
        let poll = String(decoding: try JSONEncoder().encode([AttachmentBar.Entry.poll]), as: UTF8.self)
        defaults.set(Data("[{\"unknown\": 1}, \(poll.dropFirst().dropLast())]".utf8), forKey: "attachmentBarApps")
        #expect(AttachmentBar(directory: directory, defaults: defaults).entries == [.poll])
    }

    @Test(arguments: [("chess.xdc", "chess.xdc"), (".icon.png", "app.xdc"), ("../x.xdc", "x.xdc"), ("", "app.xdc")])
    func keepsTheStoredNameInsideTheFolderAndOffTheIcon(_ name: String, _ expected: String) {
        #expect(AttachmentBar.safeName(name) == expected)
    }

    @Test func refusesAnIconThatIsNotAnImage() {
        #expect(AttachmentBar.thumbnail(Data("png".utf8)) == nil)
    }

    @Test func replacingAMissingEntryThrowsWithoutAppending() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "AttachmentBarTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "AttachmentBarTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bar = AttachmentBar(directory: dir, defaults: defaults)
        let initialCount = bar.entries.count
        await #expect(throws: AttachmentBar.AddError.missingTarget) {
            try await bar.add(
                appId: "test-app", name: "Test", summary: "", fileName: "test.xdc",
                file: Data("zip".utf8), icon: nil, replacing: UUID())
        }
        #expect(bar.entries.count == initialCount)
    }

    @Test(arguments: [(4, false, 320), (5, false, 340), (6, false, 348), (7, true, 444), (8, true, 506)])
    func tabBarScrollsFromSevenTabs(_ count: Int, _ scrolls: Bool, _ width: CGFloat) {
        #expect(AttachmentTabBarLayout.scrolls(count: count) == scrolls)
        let measured =
            scrolls ? AttachmentTabBarLayout.contentWidth(count: count) : AttachmentTabBarLayout.staticWidth(count: count)
        #expect(measured == width)
    }

    @Test func scrollingRevealsTheSelectedTabWithItsMargin() {
        // 8 tabs (content 506) in a 343 pt viewport: at most 163 pt of scroll.
        #expect(AttachmentTabBarLayout.scrollTarget(index: 7, count: 8, offset: 0, viewport: 343) == 163)
        #expect(AttachmentTabBarLayout.scrollTarget(index: 0, count: 8, offset: 163, viewport: 343) == 0)
        #expect(AttachmentTabBarLayout.scrollTarget(index: 2, count: 8, offset: 0, viewport: 343) == nil)
        #expect(AttachmentTabBarLayout.scrollTarget(index: 5, count: 8, offset: 0, viewport: 343) == 74)
    }

    @Test func readsTheNameAndIconOfAnAppFile() throws {
        let zip = Self.storedZip([
            ("manifest.toml", Data("name = \"Checklist\"\nsource_code_url = \"x\"\n".utf8)),
            ("index.html", Data("<html>".utf8)),
            ("icon.png", Data([1, 2, 3])),
        ])
        #expect(XdcArchive.read(zip) == XdcArchive.Info(name: "Checklist", icon: Data([1, 2, 3])))
        #expect(XdcArchive.read(Self.storedZip([("readme.txt", Data("x".utf8))])) == nil)
        #expect(XdcArchive.read(Data("not a zip at all, but long enough to scan".utf8)) == nil)
    }

    @Test func readsADeflatedManifestAndRefusesOneLongerThanItClaims() throws {
        let manifest = Data(("name = \"Packed\"\n" + String(repeating: "# padding\n", count: 50)).utf8)
        let packed = try #require(Self.deflate(manifest))
        let zip = Self.zip([("manifest.toml", 8, packed, manifest.count), ("index.html", 0, Data("<html>".utf8), 6)])
        #expect(XdcArchive.read(zip)?.name == "Packed")
        let lying = Self.zip([("manifest.toml", 8, packed, 10), ("index.html", 0, Data("<html>".utf8), 6)])
        #expect(XdcArchive.read(lying)?.name == "")
    }

    @Test(
        arguments: [
            ("name = \"Poll\"", "Poll"),
            ("  name='Chess'  ", "Chess"),
            ("[section]\nname = \"Hidden\"", nil),
            ("names = \"No\"", nil),
            ("name = Unquoted", nil),
        ] as [(String, String?)])
    func readsTheManifestName(_ toml: String, _ expected: String?) {
        #expect(XdcArchive.manifestName(toml) == expected)
    }

    private static func storedZip(_ files: [(String, Data)]) -> Data {
        zip(files.map { ($0.0, 0, $0.1, $0.1.count) })
    }

    @Test func barOrderPutsTheFirstAppBeforeLocationAndTheOthersAfterApp() {
        let (a, b) = (UUID(), UUID())
        #expect(
            AttachmentSheet.Tab.order(entries: [a, b], contact: true, location: true, app: true)
                == [.gallery, .file, .contact, .entry(a), .location, .app, .entry(b)])
        #expect(
            AttachmentSheet.Tab.order(entries: [a], contact: false, location: false, app: false) == [.gallery, .file, .entry(a)])
    }

    private static func deflate(_ data: Data) -> Data? {
        var output = [UInt8](repeating: 0, count: data.count + 64)
        let written = data.withUnsafeBytes { source in
            guard let base = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_encode_buffer(&output, output.count, base, data.count, nil, COMPRESSION_ZLIB)
        }
        return written > 0 ? Data(output[..<written]) : nil
    }

    /// A zip of (name, method, packed bytes, unpacked size) members; the reader doesn't check CRCs.
    private static func zip(_ files: [(String, Int, Data, Int)]) -> Data {
        var out = Data()
        var central = Data()
        func le(_ value: Int, _ bytes: Int) -> Data { Data((0..<bytes).map { UInt8((value >> ($0 * 8)) & 0xff) }) }
        for (name, method, body, size) in files {
            let offset = out.count
            let nameData = Data(name.utf8)
            out += le(0x0403_4b50, 4) + le(20, 2) + le(0, 2) + le(method, 2) + le(0, 4) + le(0, 4)
            out += le(body.count, 4) + le(size, 4) + le(nameData.count, 2) + le(0, 2) + nameData + body
            central += le(0x0201_4b50, 4) + le(20, 2) + le(20, 2) + le(0, 2) + le(method, 2) + le(0, 4) + le(0, 4)
            central += le(body.count, 4) + le(size, 4) + le(nameData.count, 2) + le(0, 2) + le(0, 2)
            central += le(0, 2) + le(0, 2) + le(0, 4) + le(offset, 4) + nameData
        }
        let start = out.count
        out += central
        out += le(0x0605_4b50, 4) + le(0, 2) + le(0, 2) + le(files.count, 2) + le(files.count, 2)
        out += le(central.count, 4) + le(start, 4) + le(0, 2)
        return out
    }
}
