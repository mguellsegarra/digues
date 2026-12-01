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
}
