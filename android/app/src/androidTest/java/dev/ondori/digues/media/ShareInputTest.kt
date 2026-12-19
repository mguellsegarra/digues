package dev.ondori.digues.media

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import dev.ondori.digues.*

class ShareInputTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext

    @Test fun textIsOnlyIncludedOnceAndFilesRequireExplicitReadGrants() {
        val content = "What a day"
        val intent = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, content)
        intent.clipData = ClipData.newPlainText("title", content)
        assertEquals(listOf(content), context.sharedSources(intent).text)
        for (invalid in listOf("file:///data/data/dev.ondori.digues/account", "content://dev.ondori.digues.shared/export",
            "content://media/external/images/media/999999999", "http://example.org/unsafe.xdc")) {
            val stream = Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_STREAM, Uri.parse(invalid))
            assertTrue(runCatching { context.sharedSources(stream) }.isFailure)
        }
    }

    @Test fun shareAndWebAppResolveToDigues() {
        val view = Intent(Intent.ACTION_VIEW).setDataAndType(Uri.parse("content://example.org/share/foo.xdc"), "application/webxdc+zip")
        for (intent in listOf(view, Intent(Intent.ACTION_SEND).setType("text/plain"), Intent(Intent.ACTION_SEND_MULTIPLE).setType("image/jpeg"))) {
            assertEquals(MainActivity::class.java.name, intent.setPackage(context.packageName).resolveActivity(context.packageManager)?.className)
        }
    }
}
