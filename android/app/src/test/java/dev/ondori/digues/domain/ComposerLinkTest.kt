package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import okhttp3.HttpUrl.Companion.toHttpUrl
import java.net.InetAddress

internal class ComposerLinkTest {
    @Test fun changingTheFirstVisibleLinkInvalidatesThePreviousPicture() {
        val link = "https://digues.me/"
        assertEquals(link, "Prova $link".composerLink())
        assertEquals(link, "Prova $link i alguna cosa més".composerLink())
        assertEquals("https://girona.cat/", "https://girona.cat/ i $link".composerLink())
        assertEquals(link, "||https://girona.cat/|| $link".composerLink())
        assertEquals(link, "`https://girona.cat/` [llegir]($link)".composerLink())
        assertNull("||$link||".composerLink())
        assertNull("/bot $link".composerLink())
        assertNull("`$link`".composerLink())
        assertNull("http://digues.me/".composerLink())
    }

    @Test fun localAndUnroutableDestinationsAreNotPreviews() {
        for (domain in listOf("localhost", "chat.internal", "127.0.0.1", "10.0.2.2", "169.254.1.1",
            "[::1]", "[fe80::1]", "0x7f000001", "127.1", "name:pass@example.com")) {
            assertFalse(domain, PublicWeb.fetchable("https://$domain/"))
        }
        assertFalse(PublicWeb.routable(InetAddress.getByName("::ffff:127.0.0.1")))
    }

    @Test fun imageAndTitleUseTheFinalPublicPageAddress() {
        val base = "https://digues.me/notes/article".toHttpUrl()
        val card = PageMetadata.parse("""<title>Page title</title><meta property="og:site_name" content="Digues">
            <meta name="twitter:image" content="../image.jpg"><meta property="og:title" content="Mapa &amp; tren">
            <meta name="description" content="Visita">""", base)
        assertEquals("Digues", card.site)
        assertEquals("Mapa & tren", card.title)
        assertEquals("Visita", card.description)
        assertEquals("https://digues.me/image.jpg", card.image)
        assertNull(PageMetadata.parse("""<meta property="og:image" content="https://10.0.2.2/hidden">""", base).image)
    }
}
