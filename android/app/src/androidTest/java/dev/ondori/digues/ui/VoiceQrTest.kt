package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import com.google.zxing.RGBLuminanceSource
import dev.ondori.digues.DeviceSecrets
import dev.ondori.digues.domain.SpeechConfig
import dev.ondori.digues.domain.SpeechServer
import java.io.File
import java.util.UUID

class VoiceQrTest {
    @Test fun roundTripThroughRealQrImageAndScanner() = runBlocking {
        val token = UUID.randomUUID().toString() + "+/="
        val payload = SpeechConfig("https://voice.example.org/api", "Dictat en català", "ca", token)
        val image = requireNotNull(qrBitmap(payload.encode()))
        val pixels = IntArray(image.width * image.height)
        image.getPixels(pixels, 0, image.width, 0, 0, image.width, image.height)
        val source = RGBLuminanceSource(image.width, image.height, pixels)
        val result = SpeechConfig.parse(requireNotNull(readQr(source)))
        image.recycle()
        assertTrue(payload == result)
        assertNull(qrBitmap("z".repeat(4_000)))
    }

    @Test fun switchingServerNeverReusesTokensAndFailedReadsKeepTheOriginal() = runBlocking {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val folder = File(app.cacheDir, "voice-test-" + UUID.randomUUID())
        check(folder.mkdir())
        try {
            val files = DeviceSecrets(app, folder)
            val a = requireNotNull(SpeechServer.parse("https://server.example.org")).key
            val b = requireNotNull(SpeechServer.parse("https://server.example.org:8443")).key
            val one = UUID.randomUUID().toString()
            val two = UUID.randomUUID().toString()
            files.switchServer(null, a, one)
            assertTrue(files.get(a) == one)
            assertTrue(runCatching { files.replaceSecret(a, "", two) }.isFailure)
            assertTrue(files.get(a) == one)
            files.switchServer(a, b, null)
            assertTrue(runCatching { files.replaceSecret(a, one, two) }.isFailure)
            assertNull(files.get(a))
            assertNull(files.get(b))
            files.switchServer(b, b, two)
            assertTrue(files.get(b) == two)
            val target = requireNotNull(folder.listFiles()).single()
            val backup = File(target.path + ".bak")
            assertTrue(target.renameTo(backup))
            assertTrue(files.get(b) == two)
            assertTrue(target.isFile)
            val damaged = target.readBytes().also { it[it.lastIndex] = (it.last().toInt() xor 1).toByte() }
            target.writeBytes(damaged)
            assertTrue(runCatching { files.switchServer(b, a, one) }.isFailure)
            assertTrue(target.readBytes().contentEquals(damaged))
            assertNull(files.get(a))
        } finally { folder.deleteRecursively() }
    }
}
