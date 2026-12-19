package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
class LinkCleanerTest {
    @Test fun globalAndScopedParametersKeepMeaning() {
        assertEquals("see https://youtu.be/42?t=18#p.", PastedLinkCleaner.clean("see https://youtu.be/42?si=x&utm_source=y&t=18#p."))
        assertEquals("https://site.org/?si=a&v=1", PastedLinkCleaner.clean("https://site.org/?si=a&gclid=q&v=1"))
        assertEquals("https://www.amazon.es/dp/5", PastedLinkCleaner.clean("https://www.amazon.es/dp/5/ref=a?tag=b"))
        assertEquals("https://notyoutube.com/?si=ok", PastedLinkCleaner.clean("https://notyoutube.com/?si=ok"))
        assertEquals("https://site.org/#q?gclid=ok", PastedLinkCleaner.clean("https://site.org/#q?gclid=ok"))
    }

    @Test fun codeIsLeftAlone() {
        val raw = "https://example.org/?utm_medium=a"
        val text = "`$raw`\n```\n$raw\n```\n$raw"
        assertEquals("`$raw`\n```\n$raw\n```\nhttps://example.org/", PastedLinkCleaner.clean(text))
        assertEquals(listOf("?utm_medium=a"), PastedLinkCleaner.removedRanges(text).map { text.substring(it) })
    }

    @Test fun wrapperAllowsOnlyAWalkablePublicWebLink() {
        val url = "https://www.google.com/url?q=https%3A%2F%2Fexample.org%2Fa%3Ffbclid%3D0#top"
        assertEquals("https://example.org/a#top", PastedLinkCleaner.clean(url))
        val hostile = "https://www.google.com/url?url=javascript%3Aalert%281%29"
        assertEquals(hostile, PastedLinkCleaner.clean(hostile))
        val fake = "https://www.google.com/url?q=https%3A%2F%2Fexample.org%2F%20evil"
        assertEquals(fake, PastedLinkCleaner.clean(fake))
    }

    @Test fun customFiltersHonorDomainExceptionInverseAndLifetimes() {
        val list = TrackingFilter.parse("! Expires: 2 hours\n||site.org^\$removeparam=ad\n@@||site.org/pay^\$removeparam=ad\n\$queryprune=/^ref_/i,domain=site.org|~docs.site.org")!!
        assertEquals(7200L, list.lifetime)
        assertEquals("https://site.org/page?a=1", list.clean("https://site.org/page?ad=1&Ref_tag=x&a=1", "site.org"))
        assertEquals("https://site.org/pay?ad=1", list.clean("https://site.org/pay?ad=1", "site.org"))
        assertEquals("https://docs.site.org/?ref_x=1", list.clean("https://docs.site.org/?ref_x=1", "docs.site.org"))
        val inverse = TrackingFilter.parse("\$removeparam=~id")!!
        assertEquals("https://a.org/?id=4", inverse.clean("https://a.org/?debug=1&id=4", "a.org"))
        assertNull(TrackingFilter.parse("\$removeparam=a,unknown"))
        assertNull(TrackingFilter.parse("\$removeparam=/broken[/"))
    }
}
