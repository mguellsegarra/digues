import Foundation
import Testing
import UIKit

@testable import Digues

struct MessageLinksTests {
    @Test func cleansTrackingOnlyOnMatchingHostsAndPreservesEscaping() {
        let text = "👀 https://youtu.be/abc?si=x&t=90#video and https://example.org/a?si=x&utm_source=y&q=a%2Bb."
        #expect(PastedLinkCleaner.clean(text) == "👀 https://youtu.be/abc?t=90#video and https://example.org/a?si=x&q=a%2Bb.")
    }

    @Test func customListAddsToBuiltinsAndHonorsExceptions() throws {
        let filter = try #require(
            TrackingFilter(
                """
                $removeparam=campaign
                ||example.org^$removeparam=/^ref_/
                @@||example.org/keep^$removeparam=campaign
                """))
        let text = "https://example.org/keep?campaign=7&ref_id=1&utm_source=x#top"
        #expect(PastedLinkCleaner.clean(text, filter: filter) == "https://example.org/keep?campaign=7#top")
        #expect(
            PastedLinkCleaner.clean("https://else.test/?campaign=7&ref_id=1", filter: filter) == "https://else.test/?ref_id=1")
        let teatsy =
            "https://teatsy.com/products/vortex-kit\u{2014}heat-resistant-glass-handled-teapot-with-rotating-strainer-travel-set?utm_source=fb&utm_medium=paid_social&utm_campaign=120241310391060169&utm_content=120254210706200169&new=1&utm_term=120241310391080169"
        #expect(
            PastedLinkCleaner.clean(teatsy, filter: filter)
                == "https://teatsy.com/products/vortex-kit\u{2014}heat-resistant-glass-handled-teapot-with-rotating-strainer-travel-set?new=1"
        )
        #expect(TrackingFilter("! empty list") == nil)
    }

    @Test func firstWebURLSkipsMailAndPhone() {
        let text =
            "Mail me at a@example.org or call +44 7700 900123, then see https://example.org/x?y=1 and http://second.example.net"
        #expect(MessageLinks.firstWebURL(in: text)?.absoluteString == "https://example.org/x?y=1")
        let schemes = MessageLinks.matches(in: text).map { $0.url.scheme }
        #expect(schemes.contains("mailto"))
        #expect(schemes.contains("tel"))
        #expect(MessageLinks.firstWebURL(in: "no links here") == nil)
    }

    @Test func onlyWebMailAndPhoneLinksLeaveTheApp() {
        for allowed in ["https://example.org", "HTTP://example.org", "mailto:a@example.org", "tel:+447700900123"] {
            #expect(MessageLinks.isAllowedExternal(URL(string: allowed)!), "\(allowed)")
        }
        for blocked in ["javascript:alert(1)", "file:///etc/hosts", "sms:123", "otherapp://x", "data:text/plain,hi"] {
            #expect(!MessageLinks.isAllowedExternal(URL(string: blocked)!), "\(blocked)")
        }
    }

    @Test func bareDomainBecomesWebLink() {
        #expect(MessageLinks.firstWebURL(in: "visit example.com today")?.host() == "example.com")
    }

    @Test(arguments: [
        ("Fem mulassa.cat.", "https://mulassa.cat"), ("see delta.chat/en/help, ok", "https://delta.chat/en/help"),
        ("ondori.dev", "https://ondori.dev"), ("x.eus i y.es", "https://x.eus"),
    ])
    func bareDomainsWithOtherTLDsBecomeWebLinks(text: String, url: String) {
        #expect(MessageLinks.webURLs(in: text).first?.absoluteString == url)
    }

    @Test(arguments: ["file.txt", "main.py", "v1.2", "e.g. this", "a@b.cat", "hola.que tal"])
    func fileNamesAndAddressesStayPlainText(text: String) {
        #expect(MessageLinks.webURLs(in: text).isEmpty)
    }

    @Test func cacheKeyIsStablePerURL() throws {
        let a = try #require(URL(string: "https://example.org/a"))
        let b = try #require(URL(string: "https://example.org/b"))
        #expect(LinkPreviewStore.key(for: a) == LinkPreviewStore.key(for: a))
        #expect(LinkPreviewStore.key(for: a) != LinkPreviewStore.key(for: b))
        #expect(LinkPreviewStore.key(for: a).count == 64)
    }

    @Test func longPressFindsTheLinkOnItsLine() {
        let text = "first line words https://example.org end"
        // Wide enough for one line: the URL starts after the leading words.
        #expect(MessageLinks.link(at: CGPoint(x: 5, y: 10), in: text, width: 1000) == nil)
        let start = CGFloat(("first line words " as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 17)]).width)
        #expect(MessageLinks.link(at: CGPoint(x: start + 20, y: 10), in: text, width: 1000)?.host() == "example.org")
        #expect(MessageLinks.link(at: CGPoint(x: start + 20, y: 60), in: text, width: 1000) == nil)
    }

    @Test func longPressOnFifthLineIncludesTheExtraMessageLeading() {
        let text = "first\nsecond\nthird\nfourth\nhttps://example.org\nsixth"
        #expect(MessageLinks.link(at: CGPoint(x: 10, y: 106), in: text, width: 300)?.host() == "example.org")
        #expect(MessageLinks.link(at: CGPoint(x: 10, y: 88), in: text, width: 300) == nil)
    }
}
