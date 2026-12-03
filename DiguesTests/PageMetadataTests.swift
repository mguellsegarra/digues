import Foundation
import Testing

@testable import Digues

struct PageMetadataTests {
    private let base = URL(string: "https://video.example.com/watch?v=abc")!

    @Test func videoPageWithOpenGraphTags() {
        let html = """
            <!DOCTYPE html><html><head><title>Ignored title - VideoSite</title>
            <meta name="description" content="Plain description">
            <meta property="og:site_name" content="VideoSite">
            <meta property="og:url" content="https://video.example.com/watch?v=abc">
            <meta property="og:title" content="Band - Song (Official Music Video)">
            <meta property="og:image" content="https://img.example.com/vi/abc/maxresdefault.jpg">
            <meta property="og:image:width" content="1280">
            <meta property="og:description" content="Line one.
            Line two with a &quot;quote&quot;.">
            <META CONTENT='Card title' NAME='twitter:title'>
            </head><body>…</body></html>
            """
        let page = PageMetadata.parse(html: html, base: base)
        #expect(page.site == "VideoSite")
        #expect(page.title == "Band - Song (Official Music Video)")
        #expect(page.description == "Line one.\nLine two with a \"quote\".")
        #expect(page.image?.absoluteString == "https://img.example.com/vi/abc/maxresdefault.jpg")
    }

    @Test func pageWithOnlyATitle() {
        let page = PageMetadata.parse(html: "<html><head><TITLE lang=\"en\">\n  Just a title\n</TITLE></head></html>", base: base)
        #expect(page == PageMetadata(site: nil, title: "Just a title", description: nil, image: nil))
    }

    @Test func entitiesAreDecoded() {
        #expect(
            PageMetadata.decodeEntities("Tom &amp; Jerry &lt;3 &#8220;hi&#x201D; caf&eacute; &bogus; &#39;")
                == "Tom & Jerry <3 “hi” caf&eacute; &bogus; '")
        let page = PageMetadata.parse(
            html: #"<meta name="twitter:title" content="R&amp;D &#x2014; notes"><meta name="description" content="A &hellip;">"#,
            base: base)
        #expect(page.title == "R&D — notes")
        #expect(page.description == "A …")
    }

    @Test func relativeImagesResolveAndOtherSchemesAreDropped() {
        let relative = PageMetadata.parse(html: #"<meta property="og:image" content="/static/card.png">"#, base: base)
        #expect(relative.image?.absoluteString == "https://video.example.com/static/card.png")
        let schemeless = PageMetadata.parse(html: #"<meta name="twitter:image" content="//cdn.example.org/a.jpg">"#, base: base)
        #expect(schemeless.image?.absoluteString == "https://cdn.example.org/a.jpg")
        let script = PageMetadata.parse(html: #"<meta property="og:image" content="javascript:alert(1)">"#, base: base)
        #expect(script.image == nil)
    }

    @Test(arguments: [
        "https://example.org/a", "https://cafe.be/", "https://1e100.net/", "https://8.8.8.8/", "https://[2a00:1450::1]/",
    ])
    func previewsFetchPublicHTTPSHosts(_ link: String) {
        #expect(LinkPreviewStore.isFetchable(URL(string: link)!))
    }

    @Test(arguments: [
        "http://example.org/", "https://localhost/", "https://127.0.0.1/", "https://127.1/", "https://0x7f.1/",
        "https://10.0.0.1/", "https://172.16.4.2/", "https://192.168.1.1/", "https://169.254.169.254/",
        "https://100.64.0.1/", "https://0.0.0.0/", "https://[::1]/", "https://[fe80::1]/", "https://[fd00::1]/",
        "https://[::ffff:192.168.1.1]/", "https://[::192.168.1.1]/", "https://[2002:c0a8:101::1]/", "https://[2001::1]/",
        "https://[2001:db8::1]/", "https://[fec0::1]/", "https://router/", "https://printer.local/", "https://nas.home.arpa/",
        "file:///etc/hosts",
    ])
    func previewsNeverReachTheLocalNetwork(_ link: String) {
        #expect(!LinkPreviewStore.isFetchable(URL(string: link)!))
    }

    /// Names that look public but resolve to this device, as a rebinding attacker's would.
    @Test(arguments: ["https://localtest.me/", "https://127.0.0.1.nip.io/"])
    func previewsNeverFollowANameToTheLocalNetwork(_ link: String) {
        let url = URL(string: link)!
        #expect(LinkPreviewStore.isFetchable(url))
        #expect(!LinkPreviewStore.resolvesPublicly(url))
    }

    @Test func aLiteralLoopbackNeverResolvesAsPublic() {
        #expect(!LinkPreviewStore.resolvesPublicly(URL(string: "https://127.0.0.1/")!))
    }
}
