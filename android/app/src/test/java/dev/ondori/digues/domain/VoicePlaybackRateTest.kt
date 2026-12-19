package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import kotlinx.serialization.json.Json
import kotlinx.serialization.encodeToString

class VoicePlaybackRateTest {
    @Test fun speedPersistsAcrossReloadAndSkipsUnsupportedValues() {
        val old = Json.decodeFromString<UserOptions>("{}")
        assertEquals(1f, old.voicePlaybackSpeed)
        val newer = old.copy(voicePlaybackSpeed = VoicePlaybackRate.next(old.voicePlaybackSpeed))
        val decoded = Json.decodeFromString<UserOptions>(Json.encodeToString(newer))
        assertEquals(1.5f, VoicePlaybackRate.valid(decoded.voicePlaybackSpeed))
        assertEquals(2f, VoicePlaybackRate.next(1.5f))
        assertEquals(1f, VoicePlaybackRate.next(2f))
        assertEquals(1f, VoicePlaybackRate.valid(Float.NaN))
        assertEquals(1f, VoicePlaybackRate.valid(1.8f))
        assertEquals(1.5f, VoicePlaybackRate.next(1.24f))
    }
}
