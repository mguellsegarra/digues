import Foundation
import Testing

@testable import Digues

struct StickerPackRefTests {
    private let fpr = "0123456789ABCDEF0123456789ABCDEF01234567"

    @Test func parsesValidMetaWithHttpsBotInvite() throws {
        let invite = "https://i.delta.chat/#\(fpr)&a=stickers%40nine.testrun.org&n=Animated+Stickers&i=abc123&s=xyz789"
        let json = try JSONSerialization.data(withJSONObject: [
            "v": "5.7.4",
            "meta": [
                "stickerPack": [
                    "v": 1,
                    "pack": "animated-emoji",
                    "part": "animated-emoji-2-4",
                    "n": "042",
                    "bot": invite,
                ]
            ],
        ])
        let ref = try #require(StickerPackRef.parse(json: json))
        #expect(ref.pack == "animated-emoji")
        #expect(ref.part == "animated-emoji-2-4")
        #expect(ref.number == "042")
        #expect(ref.command == "/pack animated-emoji 042")
        #expect(ref.botInvite?.fingerprint == fpr)
        #expect(ref.botInvite?.address == "stickers@nine.testrun.org")
        #expect(ref.botInvite?.qr == invite)
    }

    @Test func ignoresTheRetiredMetaKey() throws {
        let json = try JSONSerialization.data(withJSONObject: [
            "meta": ["digues": ["v": 1, "pack": "duck", "part": "duck"]]
        ])
        #expect(StickerPackRef.parse(json: json) == nil)
    }

    @Test func normalizesDiguesHostAndOpenPGP4FPRInvites() throws {
        let diguesHost = "https://i.digues.me/#\(fpr.lowercased())&a=bot%40example.org&i=inv&s=sec"
        let parsedHost = try #require(StickerPackRef.parseBotInvite(diguesHost))
        #expect(parsedHost.qr.hasPrefix("https://i.delta.chat/#"))
        #expect(parsedHost.fingerprint == fpr)
        #expect(parsedHost.address == "bot@example.org")

        let openpgp = "openpgp4fpr:\(fpr.lowercased())#a=bot%40example.org&i=inv&s=sec"
        let parsedOpenPGP = try #require(StickerPackRef.parseBotInvite(openpgp))
        #expect(parsedOpenPGP.fingerprint == fpr)
        #expect(parsedOpenPGP.address == "bot@example.org")
    }

    @Test(arguments: [
        // Group invite (`g=`)
        "https://i.delta.chat/#0123456789ABCDEF0123456789ABCDEF01234567&a=bot%40example.org&g=Group&i=inv&s=sec",
        // Broadcast/channel invite (`x=`, `b=`, `j=`)
        "https://i.delta.chat/#0123456789ABCDEF0123456789ABCDEF01234567&a=bot%40example.org&x=1&i=inv&s=sec",
        "https://i.delta.chat/#0123456789ABCDEF0123456789ABCDEF01234567&a=bot%40example.org&b=Channel&j=inv&s=sec",
        // Bidi override in address
        "https://i.delta.chat/#0123456789ABCDEF0123456789ABCDEF01234567&a=bot%E2%80%AE%40example.org&i=inv&s=sec",
        // Wrong separator on openpgp4fpr
        "openpgp4fpr:0123456789ABCDEF0123456789ABCDEF01234567?a=bot%40example.org&i=inv&s=sec",
        // Missing auth (`s=`)
        "https://i.delta.chat/#0123456789ABCDEF0123456789ABCDEF01234567&a=bot%40example.org&i=inv",
        // Short fingerprint
        "https://i.delta.chat/#01234567&a=bot%40example.org&i=inv&s=sec",
        // Untrusted host
        "https://evil.example/#0123456789ABCDEF0123456789ABCDEF01234567&a=bot%40example.org&i=inv&s=sec",
        // Missing address
        "https://i.delta.chat/#0123456789ABCDEF0123456789ABCDEF01234567&i=inv&s=sec",
    ])
    func rejectsNonContactOrMalformedBotInvites(_ invite: String) {
        #expect(StickerPackRef.parseBotInvite(invite) == nil)
    }

    @Test(arguments: [
        ("duck\n/status", "duck"),
        ("duck", "duck/evil"),
        ("DUCK", "duck"),
        ("-duck", "duck"),
        ("", "duck"),
    ])
    func rejectsUnsafeSlugs(_ pack: String, _ part: String) throws {
        let json = try JSONSerialization.data(withJSONObject: [
            "meta": ["stickerPack": ["v": 1, "pack": pack, "part": part]]
        ])
        #expect(StickerPackRef.parse(json: json) == nil)
    }

    @Test func matchesPackByIdOrSplitFallbackOrLegacyTitle() {
        let packWithId = StickerPackInstall.Pack(
            name: "Animated Emoji",
            stickers: [.init(path: "s/042.tgs", fileName: "Animated Emoji__😀__042.tgs")],
            id: "animated-emoji-2-4")
        let exactRef = StickerPackRef(pack: "animated-emoji", part: "animated-emoji-2-4", number: "042", botInvite: nil)
        let resplitRef = StickerPackRef(pack: "animated-emoji", part: "animated-emoji-3-5", number: "042", botInvite: nil)
        let otherPartRef = StickerPackRef(pack: "animated-emoji", part: "animated-emoji-1-4", number: "001", botInvite: nil)

        #expect(StickerPackInstall.matches(packWithId, ref: exactRef, packTitle: "Animated Emoji"))
        #expect(StickerPackInstall.matches(packWithId, ref: resplitRef, packTitle: "Animated Emoji"))
        #expect(!StickerPackInstall.matches(packWithId, ref: otherPartRef, packTitle: "Animated Emoji"))

        let prefixCollisionPack = StickerPackInstall.Pack(
            name: "Duck Tales",
            stickers: [.init(path: "s/001.tgs", fileName: "Duck Tales__🦆__001.tgs")],
            id: "duck-tales-1-2")
        let duckRef = StickerPackRef(pack: "duck", part: "duck", number: "001", botInvite: nil)
        #expect(!StickerPackInstall.matches(prefixCollisionPack, ref: duckRef, packTitle: "Duck"))

        let legacyPack = StickerPackInstall.Pack(
            name: "Duck",
            stickers: [.init(path: "s/001.tgs", fileName: "Duck__🦆__001.tgs")],
            id: nil)
        let legacyRef = StickerPackRef(pack: "duck", part: "duck", number: "001", botInvite: nil)
        #expect(StickerPackInstall.matches(legacyPack, ref: legacyRef, packTitle: "Duck"))
        #expect(StickerPackInstall.matches(legacyPack, ref: nil, packTitle: "Duck"))
        #expect(!StickerPackInstall.matches(legacyPack, ref: nil, packTitle: "Cats"))
    }
}
