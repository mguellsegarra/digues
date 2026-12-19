package dev.ondori.digues.core

import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class NativeCoreTest {
    @Test fun opensRealCoreAndRoundTripsUnicode() = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val dir = File(context.cacheDir, "core-test-" + System.nanoTime())
        try {
            val transport = NativeTransport(dir)
            RPCClient(transport).use { client ->
                assertTrue(client.getAllAccountIds().isEmpty())
                val id = client.addAccount()
                client.setConfig(id, "displayname", "Minai 🐱 雪")
                assertEquals("Minai 🐱 雪", client.getConfig(id, "displayname"))
                assertEquals(id, client.getSelectedAccountId())
                assertEquals("Unconfigured", client.getAccountInfo(id).kind)
                transport.startIo()
                transport.networkChanged(true)
                transport.stopIo()
                client.removeAccount(id)
                assertTrue(client.getAllAccountIds().isEmpty())
            }
        } finally {
            dir.deleteRecursively()
        }
        Unit
    }
}
