package dev.ondori.digues.core

import androidx.test.platform.app.InstrumentationRegistry
import dev.ondori.digues.domain.*
import dev.ondori.digues.media.*
import java.io.File
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test

/** Only invoked after the explicit two-device fixture exchange in the dedicated emulator. */
class PeerDeliveryTest {
    @Test fun encryptedPeerExchange() = runBlocking {
        assumeTrue(InstrumentationRegistry.getArguments().getString("diguesPeer") == "true")
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val session = CoreSession.open(File(context.filesDir, "accounts"))
        val client = session.client
        val id = requireNotNull(client.getSelectedAccountId())
        check(client.getConfig(id, "displayname") == "Ada Digues")
        val chat = client.loadDialogs(id).all.single { it.name == "Test Peer" && it.isEncrypted }
        val key = ChatKey(id, chat.id)
        suspend fun messages(): List<ChatMessage> {
            val ids = client.getMessageIds(key)
            return client.getMessages(id, ids).values.mapNotNull { (it as? MessageResult.Message)?.message }
        }
        val fixture = messages()
        val outgoing = fixture.first { it.isOutgoing && it.text.contains("Acabo d’arribar") }
        assertTrue(outgoing.state >= 26)
        assertTrue(outgoing.reactions?.reactions?.any { it.emoji == "🔥" && !it.isFromSelf } == true)
        assertTrue(fixture.any { it.quote?.messageId == outgoing.id && !it.isOutgoing })
        assertFalse(fixture.any { it.text.contains("Reserva confirmada") || it.text.contains("Reserva provisional") })
        for (i in 1..5) assertTrue(fixture.any { it.text == "burst $i/5" })
        val rich = fixture.first { !it.isOutgoing && it.text.contains("Girona, dissabte") }
        val body = MessageMarkup.format(rich.text)
        assertTrue(body.blocks.any { it is MessageBlock.Table })
        assertTrue(body.blocks.any { it is MessageBlock.Code && it.language == "diff" })
        assertTrue(body.firstWebUrl?.contains("girona.cat") == true)
        assertTrue(client.rpc<List<Long>>("search_messages", id, "Girona", key.chatId).contains(rich.id))
        val pending = fixture.filter { it.needsDownload }
        val completed = if (pending.isEmpty()) fixture else coroutineScope {
            val collector = session.dispatcher.start(this)
            try {
                session.reconcile(true)
                for (msg in pending) client.downloadFullMessage(MessageKey(id, msg.id))
                withTimeout(120_000L) {
                    session.dispatcher.events.filter { it.affects(key) }.map { messages() }
                        .onStart { emit(messages()) }.first { rows -> rows.none { it.needsDownload } }
                }
            } finally {
                collector.cancel()
                session.reconcile(false)
            }
        }
        val media = completed.filter { !it.isOutgoing && it.file != null }
        val types = media.groupingBy { it.viewType }.eachCount()
        for (kind in listOf("Image", "Gif", "Sticker", "Video", "File", "Voice", "Audio")) {
            assertTrue("Missing $kind, received $types", types.getOrDefault(kind, 0) >= if (kind == "Image") 2 else 1)
        }
        assertTrue(media.any { it.text == "El camí cap al riu" })
        assertTrue(media.all { File(requireNotNull(it.file)).length() > 0 })
        val files = MediaCache.describeAll(id, media)
        for (m in media.filter { it.visual }) {
            val file = requireNotNull(files[m.id])
            if (file.tgs) continue
            assertTrue("No image dimensions for ${m.viewType}", file.size.width > 0 && file.size.height > 0)
            val image = MediaCache.thumbnail(file, 800)
            assertNotNull("No preview for ${m.viewType}", image)
            assertSame(image, MediaCache.warm(file, 800))
            assertNull(MediaCache.warm(file.copy(account = -id), 800))
            assertNull(MediaCache.warm(file.copy(modified = file.modified + 1), 800))
        }
        for (m in media.filter { it.viewType == "Voice" || it.viewType == "Audio" }) {
            val file = requireNotNull(files[m.id])
            val wave = AudioDecoding.waveform(file)
            assertTrue("Missing duration for ${m.viewType}", wave.durationMs > 0)
            assertEquals(128, wave.peaks.size)
            assertTrue("Silent fixture for ${m.viewType}", wave.peaks.any { it > .1f })
            assertSame(wave, AudioDecoding.warm(file))
            assertNull(AudioDecoding.warm(file.copy(account = -id)))
        }
    }
}
