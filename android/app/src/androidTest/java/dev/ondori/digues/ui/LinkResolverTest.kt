package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.content.Intent
import android.net.Uri
import dev.ondori.digues.MainActivity
import dev.ondori.digues.domain.DeepLink
import dev.ondori.digues.relayQr

class LinkResolverTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext

    private fun resolves(url: String, mime: String? = null): Boolean {
        val intent = Intent(Intent.ACTION_VIEW).setPackage(context.packageName).setDataAndType(Uri.parse(url), mime)
        return intent.resolveActivity(context.packageManager)?.className == MainActivity::class.java.name
    }

    @Test fun packageHandlesLowercaseAndCoreGeneratedUppercaseLinks() {
        val fpr = "C".repeat(40)
        val links = listOf("mailto:example@example.org", relayQr("nine.testrun.org"),
            "dclogin://local@relay.example/?v=1", "openpgp4fpr:$fpr")
        val missing = links.flatMap { value ->
            val scheme = value.substringBefore(':')
            listOf(scheme.lowercase(), scheme.uppercase()).map { it + ":" + value.substringAfter(':') }
        }.filter { DeepLink.parse(it) == null || !resolves(it) }.map { it.substringBefore(':') }
        assertEquals(emptyList<String>(), missing)
        assertTrue(resolves("digues://chat?accountId=1&chatId=21"))
        assertTrue(resolves("https://i.digues.me/#$fpr"))
        assertFalse(resolves("https://example.org/"))
    }

    @Test fun xdcContentHasAMatchingIntentFilterWithGenericOrSpecificMime() {
        val provider = "content://local.provider/document/"
        for (name in listOf("Passeig.xdc", "Girona.catalog.xdc", "app.v1.7.0.xdc")) {
            assertTrue(name, resolves(provider + name, "application/octet-stream"))
        }
        assertTrue(resolves(provider + "12", "application/webxdc+zip"))
        assertTrue(resolves(provider + "13", "application/x-webxdc"))
        assertFalse(resolves(provider + "plain.pdf", "application/pdf"))
    }
}
