package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.MessageKey
import java.util.Base64

class MiniAppsTest {
    private val page = AppOrigin(MessageKey(2, 34))

    @Test fun originAndRelativeNavigationAreScopedToOneProfileAndMessage() {
        val root = page.origin
        assertNotEquals(AppOrigin(MessageKey(1, 34)).origin, root)
        assertNotEquals(AppOrigin(MessageKey(2, 35)).origin, root)
        assertEquals("$root/index.html#today", page.navigate("#today"))
        assertEquals("$root/map/new%20place.html?p=3", page.navigate("/map/new place.html?p=3"))
        assertEquals("map/new place.html", page.path("$root/map/new%20place.html?lang=de#now"))
        assertEquals("index.html", page.path("$root/"))
        assertEquals("application/wasm", AppOrigin.mime("js/tool.wasm"))
        assertEquals("text/javascript", AppOrigin.mime("browser.mjs"))
        assertEquals("text/css", AppOrigin.mime("colors.CSS"))
    }

    @Test fun externalNavigationAndArchiveTraversalNeverReachCore() {
        listOf("https://elsewhere.org", "data:text/html,test", "file:///test", "//elsewhere.org",
            "/../test", "dir/%2e%2e/test", "dir%2F..%2Ftest", "test%00", "test\\doc",
            "https://acc2-msg34.localhost@elsewhere.org/test", "https://acc2-msg34.localhost.evil.org/test",
            "https://acc2-msg34.localhost:443/test").forEach {
            assertEquals(it, page.index, page.navigate(it))
        }
        assertNull(page.path("http://${page.host}/index.html"))
        assertNull(page.path("${page.origin}/%2fetc/passwd"))
        assertNull(page.path("${page.origin}/asset%5Cname.png"))
    }

    @Test fun bridgeChecksPayloadAndEncodedByteLimit() {
        val source = """{"method":"update","body":{"payload":"🙂"}}"""
        val action = WebxdcAction.parse(source, 18)
        assertEquals(WebxdcAction.Update("""{"payload":"🙂"}"""), action)
        assertThrows(IllegalArgumentException::class.java) { WebxdcAction.parse(source, 17) }
        assertThrows(IllegalArgumentException::class.java) { WebxdcAction.parse("""{"method":"update","body":{}}""", 100) }
        val channel = WebxdcAction.parse("""{"method":"realtime","body":[0,128,255]}""", 1) as WebxdcAction.Send
        assertEquals("[0,128,255]", channel.bytes.toString())
        for (invalid in listOf("-1", "256", "0.5", "null", "\"1\"")) assertThrows(IllegalArgumentException::class.java) {
            WebxdcAction.parse("""{"method":"realtime","body":[$invalid]}""", 1)
        }
    }

    @Test fun fileSharesAreReducedToBasenamesAndDecodedExactly() {
        val bytes = byteArrayOf(0, -1, 17, 7)
        val data = Base64.getEncoder().encodeToString(bytes)
        val share = WebxdcAction.parse("""{"method":"share","body":{"name":"../dir/test.bin","base64":"$data"}}""", 1)
            as WebxdcAction.Share
        assertEquals("test.bin", share.value.filename)
        assertArrayEquals(bytes, share.value.bytes())
        assertNull(MiniAppShare(text = "hello").bytes())
        for (bad in listOf(".config", "/", "..", "a\u0000b", "image\u202E.jpg")) {
            assertThrows(IllegalArgumentException::class.java) { MiniAppShare(null, bad, data).bytes() }
        }
        assertThrows(IllegalArgumentException::class.java) { MiniAppShare().bytes() }
    }

    @Test fun catalogOnlyLoadsNamesBelowTheChosenSecureBase() {
        val base = requireNotNull(AppCatalog.base(" https://test.example.org/apps/xdcget-lock.json?version=1#heading "))
        assertEquals("https://test.example.org/apps/", base)
        assertNull(AppCatalog.base("http://example.org"))
        assertNull(AppCatalog.base("https://127.0.0.1/"))
        assertNull(AppCatalog.base("https://me:private@example.org"))
        assertNull(AppCatalog.base("https://instance.local/"))
        for (name in listOf("a/b.xdc", "//wrong.net", "..", "%2e%2e", "data:x", "?name", "a#frag", "a\\b"))
            assertNull(AppCatalog.resolve(base, name))
        assertEquals(base + "test.xdc", AppCatalog.resolve(base, "test.xdc"))
        val json = """[
            {"app_id":"a","name":"Beta","cache_relname":"a.xdc","date":"2026-03-10"},
            {"app_id":"a","name":"Old","cache_relname":"old.xdc","date":"2025-02-01"},
            {"app_id":"b","name":"Alfa","cache_relname":"b.xdc","date":"2026-03-11","category":"game"},
            {"app_id":"c","name":"No file","cache_relname":"../../file.xdc"},
            false,
            {"name":"Missing fields"}]"""
        val items = AppCatalog.parse(json.toByteArray(), base)
        assertEquals(listOf("Alfa", "Beta"), items.map { it.name })
        assertTrue(items.first().matches("GAME"))
        assertFalse(items.last().matches("Old"))
    }

    @Test fun attachmentBarLimitsDuplicatesAndConflictingReplacements() {
        val a = AppPin("f53bef65-a7fb-456e-a6ab-cca4141fc904", "a", "App A", "a.xdc")
        val b = a.copy(token = "483ddfa1-4522-40c3-9296-c1e177fcbdc5", appId = "b", filename = "b.xdc")
        val c = a.copy(token = "6a0054df-3cf8-476d-a878-c18dc4d8c482", appId = "c", filename = "c.xdc")
        val pins = listOf(AppPin.poll, a, b)
        assertNull(AppPin.place(pins, c, null))
        assertNull(AppPin.place(pins, c, "stale"))
        assertNull(AppPin.place(pins, AppPin.poll, a.token))
        assertEquals(listOf(AppPin.poll, c, b), AppPin.place(pins, c, a.token))
        assertFalse(a.copy(filename = "../../../data.xdc").valid)
        assertFalse(b.copy(token = "../../cache").valid)
    }

    @Test fun appSearchIgnoresTextAccentsPaddingAndProductDetailsOutsideTheCard() {
        val app = CatalogApp("dev.example.sun", "Què fem?  ☀", "\n  Demà a Girona  \nPrivacitat", "tool", "", null, "sun.xdc", null)
        assertEquals("Demà a Girona", app.summary)
        assertTrue(app.matches("  QUE   FEM?   "))
        assertTrue(app.matches("dema\u0300 a girona"))
        assertTrue(app.matches(" \u00a0  "))
        assertFalse(app.matches("Privacitat"))
    }
}
