package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
class VoiceSettingsTest {
    @Test fun createsBothEndpointsWithoutDuplicatingTheVersion() {
        val urls = listOf("https://voice.example", "https://voice.example/v1/", "https://voice.example/v1/audio/speech", "https://voice.example/audio/transcriptions")
        for (url in urls) {
            val server = requireNotNull(SpeechServer.parse(url))
            assertEquals("https://voice.example/v1/audio/transcriptions", server.endpoint().toString())
            assertEquals("https://voice.example/v1/audio/speech", server.endpoint(true).toString())
        }
        val server = requireNotNull(SpeechServer.parse("https://voice.example:8443/subpath/"))
        assertEquals("/subpath/v1/audio/speech", server.endpoint(true).encodedPath)
        assertNotEquals(server.key, SpeechServer.parse(urls.first())?.key)
        assertNull(SpeechServer.parse("https://login@voice.example"))
        assertNull(SpeechServer.parse("file:///data/local"))
    }

    @Test fun configParsesEncodedAndLegacyQr() {
        val config = SpeechConfig("https://example.org/stt/", "local model", "ca", "a+b/c=")
        assertEquals(config, SpeechConfig.parse(config.encode()))
        assertEquals(config, SpeechConfig.parse("""{"server":"https://example.org/stt/","model":"local model","lang":"ca","key":"a+b/c="}"""))
        assertNull(SpeechConfig.parse("digues-stt://configure?url=javascript%3Aalert"))
        assertNull(SpeechConfig.parse("""{"server":{"invalid":true}}"""))
    }

    @Test fun appleQrKeepsLiteralPlusAndRejectsAmbiguousEndpoints() {
        val uri = "digues-stt://configure?url=https%3A%2F%2Fvoice.example&key=a+b%2Bc&lang=ca"
        val parsed = requireNotNull(SpeechConfig.parse(uri))
        assertEquals("a+b+c", parsed.apiKey)
        assertFalse(parsed.toString().contains("a+b+c"))
        assertNull(SpeechConfig.parse("$uri&URL=https%3A%2F%2Fexample.org"))
        assertNull(SpeechConfig.parse("$uri&server=https%3A%2F%2Fexample.org"))
        assertNull(SpeechConfig.parse("digues-stt://configure?url=https://voice.example&key=x%0Ay"))
        assertNotNull(SpeechConfig.parse(parsed.encode()))
    }

    @Test fun changingVoiceServerResetsTheReadAloudPermissionAndKeepsUnchangedFields() {
        val old = UserOptions(transcriptionLanguage = "ca", transcriptionModel = "custom",
            transcriptionUrl = "https://voice.example/v1", narrationOrigin = "https://voice.example/")
        val same = old.applySpeech(SpeechConfig("https://voice.example/a", null, null, null), true)
        assertTrue(same.dictationEnabled && same.dictationMode)
        assertEquals(old.narrationOrigin, same.narrationOrigin)
        assertEquals(old.transcriptionLanguage, same.transcriptionLanguage)
        val changed = same.copy(dictationMode = false).applySpeech(
            SpeechConfig("https://voice.example:8080/", null, "es", null), true)
        assertNull(changed.narrationOrigin)
        assertFalse(changed.dictationMode)
        assertEquals("es", changed.transcriptionLanguage)
        assertEquals(old.transcriptionModel, changed.transcriptionModel)
    }

    @Test fun readingAloudNeverSpeaksConcealedTextOrFormattingMarkers() {
        val message = MessageMarkup.format("**Meet me** at [the station](https://example.org) ||at noon||")
        assertEquals("Meet me at the station", message.spoken())
        assertEquals("Meet me at the station at noon", message.plain())
        assertEquals("", MessageMarkup.format("||hidden||").spoken())
    }

    @Test fun casualDictationPreservesUrlsAbbreviationsAndLocale() {
        fun casual(text: String, language: String = "") = DictationFormatter.format(text, true, language)
        assertEquals("bon dia", casual("Bon Dia."))
        assertEquals("bon dia...", casual("Bon Dia..."))
        assertEquals("les 9 a.m.", casual("Les 9 A.M."))
        assertEquals("escriu a Ada@Example.org", casual("Escriu a Ada@Example.org."))
        assertEquals("obre https://Example.org/AB", casual("Obre https://Example.org/AB."))
        assertEquals("ısparta", casual("ISPARTA.", "tr"))
        assertEquals("你好", casual("你好。"))
        assertEquals("Bon Dia.", DictationFormatter.format("Bon Dia.", false, "ca"))
    }

    @Test fun onlyLoopbackMayUseHttpAndUrlsMustBeUnambiguous() {
        for (host in listOf("localhost:9000", "127.0.0.1:8080", "[::1]", "[0:0:0:0:0:0:0:1]:8444")) {
            assertNotNull(SpeechServer.parse("http://$host/local"))
        }
        for (url in listOf("http://voice.example.com", "http://127.0.0.1.example.org", "http://localhost@voice.example",
            "https://secret:pwd@voice.example", "https://voice.example/#private", "https://voice.\r\nexample",
            "https:voice.example", "https://voice.example\\@other.example", "https://voice.example:0")) {
            assertNull(SpeechServer.parse(url))
        }
        val server = requireNotNull(SpeechServer.parse("https://VOICE.example:443/a/v1/audio/speech/?version=two"))
        assertEquals("https://voice.example/", server.origin)
        assertEquals("https://voice.example/a/v1/audio/transcriptions?version=two", server.endpoint().toString())
    }

    @Test fun qrRejectsRepeatedSecretsControlsAndNonStringOptionValues() {
        val uri = "digues-stt://configure?url=https%3A%2F%2Fvoice.example"
        for (suffix in listOf("&key=a&apiKEY=b", "&language=ca&lang=de", "&key=a%0D%0Ab", "&lang=fr%00y",
            "&model=some%0Delse", "&key=foo%7Fbar", "&key=" + "a".repeat(16_384))) {
            assertNull(SpeechConfig.parse(uri + suffix))
        }
        for (fields in listOf(""""key":"a","KEY":"b"""", """"key":"a","apiKey":"b"""",
            """"model":42""", """"language":false""")) {
            assertNull(SpeechConfig.parse("""{"url":"https://voice.example",$fields}"""))
        }
        val config = SpeechConfig("https://veu.example/à", "Reconeixement · català", "ca-ES", null)
        assertEquals(config, SpeechConfig.parse(config.encode()))
    }
}
