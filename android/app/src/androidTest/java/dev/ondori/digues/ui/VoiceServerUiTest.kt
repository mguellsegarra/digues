package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.Manifest
import android.security.NetworkSecurityPolicy
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.*
import dev.ondori.digues.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import dev.ondori.digues.media.*
import java.io.File
import java.net.InetAddress
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlinx.serialization.json.*
import okhttp3.mockwebserver.*
import okio.Buffer
import okio.ByteString.Companion.toByteString
import okio.ByteString.Companion.encodeUtf8

@OptIn(ExperimentalTestApi::class)
internal class VoiceServerUiTest : DualProfileFlow() {
    private val direct = "127.0.0.1"
    private val warning get() = value(R.string.d_this_server_uses_plain_http_audio_and_the_api_key_travel_unencrypted)
    private fun tab(id: Int) = text(id) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)
    private fun row(id: Int) = text(id) and hasClickAction()
    private fun toVoice() {
        click(tab(R.string.d_settings))
        ui.onNode(row(R.string.d_advanced)).performScrollTo()
        ui.onNode(row(R.string.d_voice_transcription)).performScrollTo().assertIsDisplayed().performClick()
        visible(text(R.string.d_voice_dictation))
    }

    private fun setText(text: String) {
        visible(hasSetTextAction() and hasAnyAncestor(isDialog())).performTextReplacement(text)
        click(row(R.string.d_save) and hasAnyAncestor(isDialog()))
    }

    private fun setting(id: Int) {
        ui.waitUntilExactlyOneExists(row(id), 8000)
        ui.onNode(row(id)).performScrollTo().assertIsDisplayed().performClick()
        ui.waitForIdle()
    }

    private fun fixture(action: (ChatKey, MockWebServer, String, SpeechServer) -> Unit) {
        val owner = store.profiles.single { it.name == first && it.address.endsWith("@nine.testrun.org") }
        if (owner.id != store.accountId) switch(first)
        val old = store.options
        require(old.transcription == "device" && old.transcriptionUrl.isEmpty() && !old.offline)
        val peer = requireNotNull(store.dialogs).all.single { it.isEncrypted && it.name == "Test Peer" }
        val chat = ChatKey(owner.id, peer.id)
        val policy = NetworkSecurityPolicy.getInstance()
        assertTrue(policy.isCleartextTrafficPermitted(direct))
        assertFalse(policy.isCleartextTrafficPermitted("voice.example.org"))
        MockWebServer().use { server ->
            server.start(InetAddress.getByName(direct), 0)
            val url = "http://$direct:${server.port}/voice"
            val endpoint = requireNotNull(SpeechServer.parse(url))
            val key = endpoint.key
            check(runBlocking { store.secrets.get(key) } == null)
            try {
                action(chat, server, url, endpoint)
            } finally {
                ui.runOnIdle {
                    store.update { current ->
                        current.copy(transcription = old.transcription, transcriptionUrl = old.transcriptionUrl,
                            transcriptionModel = old.transcriptionModel, transcriptionLanguage = old.transcriptionLanguage,
                            narrationOrigin = old.narrationOrigin, dictationEnabled = old.dictationEnabled,
                            dictationMode = old.dictationMode, dictationCasual = old.dictationCasual, offline = old.offline)
                    }
                }
                runBlocking { store.secrets.set(key, null) }
            }
        }
    }

    private fun MockWebServer.post(path: String = "transcriptions", token: String? = null): Buffer {
        val request = requireNotNull(takeRequest(8, TimeUnit.SECONDS))
        assertEquals("POST", request.method)
        assertEquals("/voice/v1/audio/$path", request.path)
        check(request.getHeader("Authorization") == token?.let { "Bearer $it" })
        val type = requireNotNull(request.getHeader("Content-Type"))
        assertTrue(if (path == "speech") type.startsWith("application/json") else type.startsWith("multipart/form-data"))
        return request.body
    }

    @Test fun confirmOriginBeforeUsingServerAndWarnOnlyWhenAKeyExists() = launch("diguesSpeechSettings") {
        fixture { _, server, url, endpoint ->
            toVoice()
            setting(R.string.d_custom_server)
            setText(url)
            visible(hasText(warning, substring = true) and hasAnyAncestor(isDialog()))
            click(row(R.string.d_cancel) and hasAnyAncestor(isDialog()))
            assertEquals(0, server.requestCount)
            assertEquals("device", store.options.transcription)
            setting(R.string.d_custom_server)
            setText(url)
            click(row(R.string.d_use_server))
            ui.waitUntil(5_000) { store.options.transcription == "server" }
            setting(R.string.d_url)
            setText("https://voice.example.org")
            visible(text(R.string.d_use_this_transcription_server))
            val removing = hasText(value(R.string.d_your_saved_api_key_will_be_removed), substring = true)
            ui.onNode(removing).assertDoesNotExist()
            click(row(R.string.d_cancel) and hasAnyAncestor(isDialog()))

            server.enqueue(MockResponse().setBody("""{"text":""}"""))
            setting(R.string.d_test_connection)
            val body = server.post()
            val wave = body.indexOf("RIFF".encodeUtf8())
            check(wave > 0)
            val info = body.readUtf8(wave)
            assertTrue(info.contains("response_format") && info.contains("json") && info.contains("test.wav"))
            assertTrue(info.contains(store.options.transcriptionModel))
            assertTrue(info.contains("audio/wav"))
            assertArrayEquals(waveHeader(16_000, 8000), body.readByteArray(44L))
            assertTrue(body.readByteArray(8000L).all { it == 0.toByte() })
            ui.waitUntilExactlyOneExists(hasText("Connected (", substring = true), 8_000)

            val token = UUID.randomUUID().toString()
            setting(R.string.d_api_key)
            setText(token)
            ui.waitUntilExactlyOneExists(hasText("••••••••"), 8_000)
            check(runBlocking { store.secrets.get(endpoint.key) } == token)
            server.enqueue(MockResponse().setResponseCode(401))
            setting(R.string.d_test_connection)
            server.post(token = token)
            ui.waitUntilExactlyOneExists(text(R.string.d_the_transcription_server_rejected_your_api_key), 10_000)
            server.enqueue(MockResponse().setResponseCode(429).setBody("""{"error":{"message":"private response"}}"""))
            setting(R.string.d_test_connection)
            server.post(token = token)
            ui.waitUntilExactlyOneExists(hasText(app.getString(R.string.d_transcription_server_returned_http_count, 429)), 8_000)
            ui.onNode(hasText("private response", substring = true)).assertDoesNotExist()
            setting(R.string.d_read_messages_on_server)
            assertEquals(endpoint.origin, store.options.narrationOrigin)
            setting(R.string.d_url)
            setText("https://voice.example.org")
            visible(removing)
            click(row(R.string.d_use_server))
            ui.waitUntil(8_000) { store.options.transcriptionUrl == "https://voice.example.org" }
            assertNull(store.options.narrationOrigin)
            assertNull(runBlocking { store.secrets.get(endpoint.key) })
            assertEquals(3, server.requestCount)
            assertNull(store.error)
        }
    }

    @Test fun serverReceivesOnlyRequestedAudioAndTextAndDictationStaysInComposer() =
        launch("diguesSpeechLoop", listOf(Manifest.permission.RECORD_AUDIO)) {
            fixture { chat, server, url, endpoint ->
                val token = UUID.randomUUID().toString()
                val initial = runBlocking { history(chat) }
                val voice = initial.maxBy { it.id }
                check(!voice.isOutgoing && voice.viewType == "Voice")
                val audio = initial.first { it.viewType == "Audio" && !it.isOutgoing }
                val source = runBlocking { requireNotNull(MediaCache.describe(chat.accountId, voice)) }
                val reply = runBlocking { requireNotNull(MediaCache.describe(chat.accountId, audio)) }
                check(runBlocking { store.client.getDraft(chat) } == null)
                runBlocking {
                    withContext(Dispatchers.Main) {
                        store.setSpeechServer(SpeechConfig(url, "local-test", "ca-ES", token), true)
                        store.update { it.copy(dictationMode = true, dictationCasual = true, narrationOrigin = endpoint.origin) }
                    }
                }
                server.enqueue(MockResponse().setBody("""{"text":"La parada del tren."}"""))
                click(hasText("Test Peer") and hasClickAction())
                visible(icon(R.string.d_attach))
                val show = icon(R.string.d_transcribe_voice_message)
                val hide = icon(R.string.d_hide_transcription)
                latest(show).performClick()
                visible(hide)
                visible(hasText("La parada del tren."))
                val posted = server.post(token = token)
                val start = posted.indexOf(File(source.path).readBytes().toByteString())
                check(start > 0)
                val parts = posted.readUtf8(start)
                assertTrue(parts.contains("local-test") && parts.contains("\r\nca\r\n"))
                assertTrue(parts.contains("audio/mp4") && parts.contains("voice.m4a"))
                assertFalse(parts.contains(source.path))
                click(hide)
                ui.waitUntilDoesNotExist(hasText("La parada del tren."), 4_000)
                latest(show).performClick()
                visible(hasText("La parada del tren."))
                assertEquals(1, server.requestCount)
                click(hide)

                val mic = icon(R.string.d_dictate_message)
                visible(mic).performTouchInput { swipe(center, center - Offset(0f, height * 3.5f), 540) }
                val elapsed = SemanticsMatcher("dictation has captured at least a second") { node ->
                    node.config.getOrNull(SemanticsProperties.Text)?.any {
                        Regex("""0:(0[1-9]|[1-5]\d)\.\d""").matches(it.text)
                    } == true
                }
                visible(elapsed)
                server.enqueue(MockResponse().setBody("""{"text":"Ens veiem al Pont."}"""))
                click(icon(R.string.d_finish_dictation))
                visible(hasSetTextAction() and hasText("ens veiem al pont")).performTextReplacement("")
                val dictation = server.post(token = token)
                val offset = dictation.indexOf("RIFF".encodeUtf8())
                check(offset > 0)
                val headers = dictation.readUtf8(offset)
                assertTrue(headers.contains("audio/wav") && headers.contains("voice.wav"))
                val wave = dictation.readByteArray(44L)
                val size = ByteBuffer.wrap(wave).order(ByteOrder.LITTLE_ENDIAN).getInt(40)
                assertArrayEquals(waveHeader(16_000, size), wave)
                assertTrue(size >= 16_000 && size <= dictation.size)
                visible(mic)
                assertEquals(initial.map { it.id }.sorted(), runBlocking { history(chat).map { it.id }.sorted() })
                click(icon(R.string.d_back))
                visible(tab(R.string.d_settings))
                assertNull(runBlocking { store.client.getDraft(chat) })

                val self = requireNotNull(store.dialogs).all.single { it.isSelfTalk }
                visibleDialog(self.name).performClick()
                visible(icon(R.string.d_attach))
                val trip = "Prova de Digues · Passeig"
                latest(hasText(trip, substring = true)).performTouchInput { longClick() }
                server.enqueue(MockResponse().setHeader("Content-Type", "audio/mpeg")
                    .setBody(Buffer().write(File(reply.path).readBytes())))
                ui.onNode(row(R.string.d_read_aloud)).performScrollTo().performClick()
                val speech = Json.parseToJsonElement(server.post("speech", token).readUtf8()).jsonObject
                assertEquals("tts-1", speech.getValue("model").jsonPrimitive.content)
                assertEquals("mp3", speech.getValue("response_format").jsonPrimitive.content)
                assertTrue(speech.getValue("input").jsonPrimitive.content.startsWith(trip))
                val active = SemanticsMatcher("remote audio is playing") {
                    val v = it.config.getOrNull(SemanticsProperties.ProgressBarRangeInfo)
                    v != null && v.current > 0f && v.current < 1f
                }
                visible(active)
                click(icon(R.string.d_pause))
                click(hasText("1×"))
                visible(hasText("1.5×"))
                click(icon(R.string.d_stop))
                ui.waitUntilDoesNotExist(icon(R.string.d_stop), 4_000)
                assertEquals(3, server.requestCount)
                assertNull(store.error)
            }
        }

    @Test fun noRetryToAnotherServerOrResultFromSupersededSettings() = launch("diguesSpeechIsolation") {
        fixture { chat, server, url, _ ->
            val token = UUID.randomUUID().toString()
            val voice = runBlocking {
                val message = history(chat).last { !it.isOutgoing && it.viewType == "Voice" }
                requireNotNull(MediaCache.describe(chat.accountId, message))
            }

            runBlocking {
                withContext(Dispatchers.Main) {
                    store.setSpeechServer(SpeechConfig(url, "one", "ca", token), false)
                    store.update { it.copy(offline = true) }
                }
                val denied = runCatching { Transcription.transcribe(store, voice) }.exceptionOrNull()
                assertEquals(R.string.d_offline_mode, (denied as UserError).resource)
                assertEquals(0, server.requestCount)
                withContext(Dispatchers.Main) { store.update { it.copy(offline = false) } }

                MockWebServer().use { other ->
                    other.start(InetAddress.getByName(direct), 0)
                    server.enqueue(MockResponse().setResponseCode(307).setHeader("Location", "http://$direct:${other.port}/wrong"))
                    val refused = runCatching { Transcription.transcribe(store, voice) }.exceptionOrNull()
                    assertEquals(307, (refused as UserError).status)
                    server.post(token = token)
                    assertEquals(0, other.requestCount)
                }

                server.enqueue(MockResponse().setBody("""{"text":"    "}"""))
                val empty = runCatching { Transcription.transcribe(store, voice) }.exceptionOrNull()
                assertEquals(R.string.d_no_speech_detected, (empty as UserError).resource)
                server.post(token = token)

                val release = java.util.concurrent.CountDownLatch(1)
                server.dispatcher = object : okhttp3.mockwebserver.Dispatcher() {
                    override fun dispatch(request: RecordedRequest): MockResponse {
                        check(release.await(10, TimeUnit.SECONDS))
                        return MockResponse().setBody("""{"text":"obsolete"}""")
                    }
                }
                val answer = async(Dispatchers.Main) { Transcription.transcribe(store, voice) }
                try {
                    server.post(token = token)
                    withContext(Dispatchers.Main) {
                        store.update { it.copy(transcription = "device") }
                    }
                } finally {
                    release.countDown()
                }
                assertTrue(runCatching { answer.await() }.exceptionOrNull() is CancellationException)
                assertEquals(3, server.requestCount)
            }
        }
    }

    @Test fun accessibleVoiceActionsLockSwitchAndCancelWithoutSending() =
        launch("diguesVoiceActions", listOf(Manifest.permission.RECORD_AUDIO)) {
            fixture { chat, server, url, _ ->
                check(runBlocking { store.client.getDraft(chat) } == null)
                val before = runBlocking { history(chat) }.map { it.id }
                val record = icon(R.string.d_record_voice_message)
                val dictate = icon(R.string.d_dictate_message)
                val discard = icon(R.string.d_discard_voice_message)
                val locked = text(R.string.d_pause) or icon(R.string.d_pause)
                ui.runOnIdle { store.update { it.copy(dictationEnabled = false, dictationMode = false) } }
                visibleDialog("Test Peer").performClick()
                visible(icon(R.string.d_attach))
                visible(record).assert(SemanticsMatcher.keyNotDefined(SemanticsActions.CustomActions))
                runBlocking(Dispatchers.Main) {
                    store.setSpeechServer(SpeechConfig(url, "local-test", "ca", null), true)
                    store.update { it.copy(dictationMode = false, dictationEnabled = true) }
                }
                fun change(from: SemanticsMatcher, label: Int) {
                    val show = SemanticsMatcher.keyIsDefined(SemanticsActions.CustomActions)
                    val action = visible(from and show).fetchSemanticsNode().config[SemanticsActions.CustomActions]
                        .single { it.label == value(label) }
                    assertTrue(ui.runOnIdle { action.action() })
                }
                change(record, R.string.d_switch_to_dictation)
                visible(dictate).performSemanticsAction(SemanticsActions.OnClick)
                visible(locked)
                visible(icon(R.string.d_finish_dictation))
                click(discard)
                change(dictate, R.string.d_switch_to_voice_messages)
                visible(record).performSemanticsAction(SemanticsActions.OnClick)
                visible(locked)
                visible(icon(R.string.d_send))
                click(discard)
                visible(record)
                assertFalse(store.options.dictationMode)
                assertNull(store.error)
                assertEquals(0, server.requestCount)
                assertEquals(before, runBlocking { history(chat) }.map { it.id })
                assertNull(runBlocking { store.client.getDraft(chat) })
            }
        }
}
