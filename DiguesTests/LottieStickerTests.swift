import Chatmail
import Foundation
import Testing
import UIKit

@testable import Digues

@MainActor
struct LottieStickerTests {
    /// A 512pt, 60-frame Lottie with no layers, gzipped.
    static let packed = Data([
        0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xff, 0xab, 0x56, 0x2a, 0x53, 0xb2, 0x52, 0x32, 0xd5, 0x33,
        0xd5, 0x33, 0x52, 0xd2, 0x51, 0x4a, 0x2b, 0x52, 0xb2, 0x32, 0x33, 0xd0, 0x51, 0xca, 0x2c, 0x50, 0xb2, 0x02, 0x52,
        0xf9, 0x05, 0x10, 0x6e, 0xb9, 0x92, 0x95, 0xa9, 0xa1, 0x91, 0x8e, 0x52, 0x06, 0x94, 0xce, 0xcb, 0x05, 0xea, 0x29,
        0x01, 0xaa, 0x4f, 0x49, 0x49, 0x01, 0x2b, 0x4c, 0x2c, 0x2e, 0x4e, 0x2d, 0x29, 0x56, 0xb2, 0x8a, 0x8e, 0xd5, 0x51,
        0xca, 0x49, 0xac, 0x4c, 0x2d, 0x02, 0xb3, 0x6b, 0x01, 0x39, 0x7e, 0x87, 0x7a, 0x5d, 0x00, 0x00, 0x00,
    ])

    /// A 256pt red square centred on the 512pt canvas, gzipped.
    static let redSquare = Data([
        0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xff, 0x65, 0x50, 0x5b, 0x0a, 0x83, 0x30, 0x10, 0xbc, 0xcb,
        0xf4, 0x77, 0x91, 0x28, 0x44, 0x4a, 0xae, 0x52, 0xf2, 0x91, 0x56, 0x45, 0xb1, 0x3e, 0xc8, 0x86, 0x16, 0x11, 0xef,
        0xde, 0x4d, 0x6a, 0x0b, 0xb6, 0x81, 0xcd, 0xec, 0xce, 0x23, 0x24, 0x59, 0xf1, 0x80, 0x81, 0xce, 0x74, 0x56, 0x80,
        0xd0, 0x78, 0x98, 0x52, 0x11, 0xba, 0x19, 0x46, 0x60, 0x9a, 0xdf, 0xe3, 0x13, 0x46, 0xe7, 0x05, 0xa1, 0xdd, 0x71,
        0x1c, 0x24, 0x13, 0xc4, 0x5f, 0x55, 0x55, 0x32, 0x3a, 0xe6, 0x3a, 0x30, 0xcc, 0xc5, 0x12, 0xee, 0x6e, 0xa9, 0x7d,
        0xec, 0xd7, 0xaf, 0xdc, 0x8d, 0x82, 0x39, 0x21, 0x2c, 0x09, 0x52, 0x9c, 0x25, 0xce, 0x3e, 0xcd, 0xbd, 0xb8, 0x57,
        0x4c, 0x71, 0x73, 0xc9, 0xdf, 0x0b, 0xad, 0xd4, 0x46, 0xf0, 0x07, 0x2e, 0x32, 0xf3, 0x81, 0xb9, 0x14, 0xba, 0xa4,
        0x58, 0xca, 0x8a, 0xe6, 0x8e, 0x5a, 0x5e, 0x9c, 0x29, 0x56, 0xd2, 0xf8, 0x47, 0x53, 0x8a, 0xf6, 0xb2, 0x5b, 0x8c,
        0x4e, 0x49, 0x62, 0x79, 0x69, 0x3c, 0x0e, 0xdc, 0x7e, 0x9a, 0x9b, 0xdc, 0xf5, 0xd4, 0x34, 0x4a, 0x16, 0xfe, 0x3e,
        0x86, 0x43, 0x1a, 0xaf, 0x43, 0xbc, 0x9c, 0xdd, 0x5e, 0xc2, 0xc9, 0xf4, 0x99, 0x4d, 0x01, 0x00, 0x00,
    ])

    @Test func theFirstFrameFillsTheRequestedSize() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "LottieStickerTests-\(UUID().uuidString).tgs")
        defer { try? FileManager.default.removeItem(at: file) }
        try Self.redSquare.write(to: file)
        let image = try #require(await LottieSticker.firstFrame(file.path, side: 64))
        let cgImage = try #require(image.cgImage)
        #expect(cgImage.width == 64)
        // RGBA of one pixel: the centre is the square, the corner is the transparent canvas.
        func pixel(_ x: Int, _ y: Int) -> [UInt8] {
            var rgba = [UInt8](repeating: 0, count: 4)
            let context = CGContext(
                data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(cgImage, in: CGRect(x: -x, y: -(64 - 1 - y), width: 64, height: 64))
            return rgba
        }
        #expect(pixel(32, 32)[0] > 200 && pixel(32, 32)[3] > 200)
        #expect(pixel(2, 2)[3] == 0)
    }

    @Test func unpacksAndParsesASticker() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "LottieStickerTests-\(UUID().uuidString).tgs")
        defer { try? FileManager.default.removeItem(at: file) }
        try Self.packed.write(to: file)
        let animation = try #require(await LottieSticker.animation(file.path))
        #expect(animation.size == CGSize(width: 512, height: 512))
        #expect(animation.endFrame == 60)
    }

    @Test func refusesWhatIsNotGzipOrUnpacksTooLarge() {
        #expect(LottieSticker.gunzip(Data("{\"v\":\"5.5.2\"}".utf8), limit: 1 << 20) == nil)
        #expect(LottieSticker.gunzip(Self.packed, limit: 92) == nil)
        #expect(LottieSticker.gunzip(Self.packed, limit: 93)?.count == 93)
    }

    @Test(arguments: [
        ("File", #""fileMime":"application/x-tgsticker","fileName":"a.bin","#),
        ("File", #""fileName":"Hi.TGS","#),
        ("Sticker", #""fileName":"a.tgs","#),
    ])
    func aReceivedLottieFileIsASticker(_ viewType: String, _ fields: String) throws {
        let json = """
            {"id":1,"chatId":10,"fromId":5,"text":"","state":10,"timestamp":1,"sortTimestamp":1,"receivedTimestamp":1,
             "sender":{"id":5,"displayName":"A","address":"a@example.org","color":"#876492"},
             "file":"/blobs/f.tgs","fileBytes":1000,\(fields)
             "viewType":"\(viewType)","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
            """
        let message = try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
        #expect(message.isLottieSticker)
        #expect(BubbleContentKind(message) == .sticker)
    }

    /// Too large to open, or refused when opened: the file row shows instead of an empty square.
    @Test func aLottieFileTooLargeOrRefusedStaysAFile() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "LottieStickerTests-\(UUID().uuidString).tgs")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("not gzip".utf8).write(to: file)
        func message(_ path: String, bytes: Int) throws -> ChatMessage {
            let json = """
                {"id":1,"chatId":10,"fromId":5,"text":"","state":10,"timestamp":1,"sortTimestamp":1,"receivedTimestamp":1,
                 "sender":{"id":5,"displayName":"A","address":"a@example.org","color":"#876492"},
                 "file":"\(path)","fileName":"f.tgs","fileBytes":\(bytes),
                 "viewType":"File","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
                """
            return try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
        }
        #expect(BubbleContentKind(try message("/blobs/big.tgs", bytes: LottieSticker.maxFileBytes + 1)) == .file)
        #expect(BubbleContentKind(try message(file.path, bytes: 8)) == .sticker)
        #expect(await LottieSticker.animation(file.path) == nil)
        #expect(BubbleContentKind(try message(file.path, bytes: 8)) == .file)
    }

    @Test func aLottieFileWithACaptionStaysAFile() throws {
        let json = """
            {"id":1,"chatId":10,"fromId":5,"text":"Look","state":10,"timestamp":1,"sortTimestamp":1,"receivedTimestamp":1,
             "sender":{"id":5,"displayName":"A","address":"a@example.org","color":"#876492"},
             "file":"/blobs/f.tgs","fileName":"f.tgs",
             "viewType":"File","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
            """
        let message = try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
        #expect(BubbleContentKind(message) == .file)
    }

    @Test func skipsAFileNameInTheHeader() {
        var named = Self.packed
        named[3] = 0x08
        named.insert(contentsOf: Array("a.json".utf8) + [0], at: 10)
        #expect(LottieSticker.gunzip(named, limit: 1 << 20) == LottieSticker.gunzip(Self.packed, limit: 1 << 20))
        // A name that never ends leaves no stream.
        named.removeSubrange(10...)
        named.append(contentsOf: Array(repeating: UInt8(ascii: "a"), count: 20))
        #expect(LottieSticker.gunzip(named, limit: 1 << 20) == nil)
    }

    @Test func aStreamLongerThanItsDeclaredSizeIsRefused() {
        var lying = Self.packed
        lying[lying.count - 4] = 92  // the declared size, one byte short of the real 93
        #expect(LottieSticker.gunzip(lying, limit: 1 << 20) == nil)
    }

    @Test(arguments: [
        #"{"layers":[],"assets":[{"id":"i","w":20000,"h":20000,"p":"data:image/png;base64,AA=="}]}"#,
        #"{"layers":[{"ty":0,"refId":"a"}],"assets":[{"id":"a","layers":[{"ty":0,"refId":"a"}]}]}"#,
        #"{"layers":[{"ty":4,"shapes":[{"ty":"gr","it":[{"ty":"rp","c":{"a":0,"k":1000000}}]}]}]}"#,
    ])
    func refusesImagesPrecompCyclesAndRepeaters(_ json: String) {
        #expect(!LottieSticker.isPlain(Data(json.utf8)))
    }

    @Test func refusesPrecompsThatExpandPastTheLayerBudget() {
        let leaves = Array(repeating: #"{"ty":4}"#, count: 50).joined(separator: ",")
        let refs = Array(repeating: #"{"ty":0,"refId":"b"}"#, count: 50).joined(separator: ",")
        let assets = #"[{"id":"a","layers":[\#(refs)]},{"id":"b","layers":[\#(leaves)]}]"#
        let nested = #"{"layers":[{"ty":0,"refId":"a"}],"assets":\#(assets)}"#
        #expect(!LottieSticker.isPlain(Data(nested.utf8)))
        let shallow = #"{"layers":[{"ty":0,"refId":"b"}],"assets":\#(assets)}"#
        #expect(LottieSticker.isPlain(Data(shallow.utf8)))
        // 50 layers that each reuse a precomp of 300 shapes expand to 15,000 shapes.
        let shapes = Array(repeating: #"{"ty":"el"}"#, count: 300).joined(separator: ",")
        let reuse = Array(repeating: #"{"ty":0,"refId":"s"}"#, count: 50).joined(separator: ",")
        let crowded = #"{"layers":[\#(reuse)],"assets":[{"id":"s","layers":[{"ty":4,"shapes":[\#(shapes)]}]}]}"#
        #expect(!LottieSticker.isPlain(Data(crowded.utf8)))
    }

    @Test(arguments: [
        (#""fr":60,"ip":0,"op":60,"w":512,"h":512"#, true),
        (#""fr":1000000,"ip":0,"op":10000000,"w":512,"h":512"#, false),
        (#""fr":60,"ip":60,"op":0,"w":512,"h":512"#, false),
        (#""fr":60,"ip":0,"op":60,"w":0,"h":512"#, false),
        (#""fr":1,"ip":0,"op":600,"w":512,"h":512"#, false),
        (#""fr":60,"ip":0,"op":60,"w":2048,"h":512"#, false),
    ])
    func fitsOnlyStickerSizedTimelines(_ fields: String, _ fits: Bool) {
        let json = Data(#"{"v":"5.5.2",\#(fields),"layers":[]}"#.utf8)
        #expect((LottieSticker.parseJSON(json) != nil) == fits)
    }

    @Test func aLandedCellKeepsTheFrameOfItsFlyingStandIn() throws {
        let context = try #require(
            CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let frame = try #require(context.makeImage())
        let standIn = LottieFramesPlayer()
        standIn.layer.contents = frame
        let cell = LottieFramesPlayer()
        cell.adopt(standIn)
        #expect(cell.layer.contents as AnyObject? === frame)
    }

    @Test(arguments: [
        (0.0, 60.0, 60, LottieFramesPlayer.Playback.loop, 0),
        (0.5, 60.0, 60, LottieFramesPlayer.Playback.loop, 30),
        (1.5, 60.0, 60, LottieFramesPlayer.Playback.loop, 30),
        (2.0, 30.0, 30, LottieFramesPlayer.Playback.once, 29),
        (0.5, 30.0, 30, LottieFramesPlayer.Playback.still, 0),
    ])
    func frameIndexAdvancesDeterministically(
        _ elapsed: CFTimeInterval, _ fps: Double, _ count: Int, _ playback: LottieFramesPlayer.Playback, _ expected: Int
    ) {
        #expect(LottieFramesPlayer.frameIndex(elapsed: elapsed, fps: fps, count: count, playback: playback) == expected)
    }

    @Test(arguments: [
        (30.0, true, Float(30), Float(30)),
        (60.0, true, Float(60), Float(60)),
        (60.0, false, Float(10), Float(5)),
    ])
    func displayClockSelectsAlignedProMotionRange(
        _ maxFPS: Double, _ anyVisible: Bool, _ expectedMax: Float, _ expectedPreferred: Float
    ) {
        let range = StickerDisplayClock.frameRateRange(maxRequestedFPS: maxFPS, anyVisible: anyVisible)
        #expect(range.maximum == expectedMax)
        #expect(range.preferred == expectedPreferred)
    }

    @Test(arguments: [
        ProcessInfo.thermalStateDidChangeNotification,
        Notification.Name.NSProcessInfoPowerStateDidChange,
    ])
    @MainActor func displayClockHandlesBackgroundEnvironmentNotifications(_ name: Notification.Name) async {
        _ = StickerDisplayClock.shared
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInteractive).async {
                NotificationCenter.default.post(name: name, object: ProcessInfo.processInfo)
                continuation.resume()
            }
        }
        // Drain the main queue so the queued observer block executes before the test ends.
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @Test(arguments: [
        (5, 5, 4, true),
        (5, 6, 4, true),
        (4, 5, 4, false),
        (5, 5, 5, true),
    ])
    func playerPresentsBothOnTimeAndCatchUpFrames(
        _ readyIndex: Int, _ targetIndex: Int, _ shownIndex: Int, _ expected: Bool
    ) {
        #expect(
            LottieFramesPlayer.shouldPresent(readyIndex: readyIndex, targetIndex: targetIndex, shownIndex: shownIndex) == expected
        )
    }

    @Test func cancelTokenMarksCancelled() {
        let token = StickerCancelToken()
        #expect(!token.isCancelled)
        token.cancel()
        #expect(token.isCancelled)
    }

    @Test func diskCacheRoundTripsCompressedFrames() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "StickerDiskCacheTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = StickerDiskCache(directory: dir)
        let frames = [Data([1, 2, 3, 4]), Data([5, 6, 7, 8, 9])]
        cache.storeSync(contentHash: "abc123", side: 64, rowBytes: 256, fps: 30, tag: "", frames: frames)
        let mapped = try #require(
            cache.load(contentHash: "abc123", side: 64, fps: 30, tag: "", expectedCount: 2, expectedRowBytes: 256))
        #expect(mapped.compressedFrame(at: 0).map { Data($0) } == frames[0])
        #expect(mapped.compressedFrame(at: 1).map { Data($0) } == frames[1])
        #expect(mapped.compressedFrame(at: 2) == nil)
    }

    @Test func rejectsLottieExpressionsAndCanonicalizesDuplicateKeys() throws {
        let withExpression = Data(
            #"{"v":"5.5.2","fr":60,"ip":0,"op":60,"w":512,"h":512,"layers":[{"ks":{"o":{"a":0,"k":100,"x":"while(1){}"}}}]}"#.utf8
        )
        #expect(LottieSticker.parseJSON(withExpression) == nil)

        let duplicateAssets = Data(
            #"{"v":"5.5.2","fr":60,"ip":0,"op":60,"w":512,"h":512,"assets":[],"layers":[],"assets":[{"id":"img","p":"evil.png"}]}"#
                .utf8)
        let parsed = try #require(LottieSticker.parseJSON(duplicateAssets))
        #expect(!parsed.json.contains("evil.png"))
    }
}
