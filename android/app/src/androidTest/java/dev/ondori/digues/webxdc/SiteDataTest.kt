package dev.ondori.digues.webxdc

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.annotation.SuppressLint
import android.webkit.*
import dev.ondori.digues.core.MessageKey
import dev.ondori.digues.domain.AppOrigin
import java.util.concurrent.ThreadLocalRandom

internal class SiteDataTest {
    private val app get() = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext

    @SuppressLint("SetJavaScriptEnabled")
    private suspend fun store(site: AppOrigin, write: Boolean): String {
        val result = CompletableDeferred<String>()
        val page = WebView(app)
        try {
            page.settings.apply {
                allowContentAccess = false
                allowFileAccess = false
                blockNetworkLoads = true
                javaScriptEnabled = true
                domStorageEnabled = true
            }
            page.webChromeClient = object : WebChromeClient() {
                override fun onReceivedTitle(view: WebView, title: String?) {
                    if (title?.startsWith("output:") == true) result.complete(title.removePrefix("output:"))
                }
            }
            val script = """
                <!doctype html><meta charset="utf-8"><script>
                (async () => {
                    if ($write) {
                        localStorage.setItem('test','present')
                        document.cookie = 'test=1; Path=/'
                        await new Promise((ok,fail) => {
                            const request = indexedDB.open('notes', 1)
                            request.onsuccess = () => { request.result.close(); ok() }
                            request.onerror = fail
                        })
                    }
                    const found = (await indexedDB.databases()).some(it => it.name==='notes')
                    return [localStorage.getItem('test')!==null, document.cookie.includes('test=1'), found].join(',')
                })().then(s=>document.title='output:'+s, e=>document.title='output:'+e.name)
                </script>
            """
            page.loadDataWithBaseURL(site.origin + "/", script, "text/html", "utf-8", null)
            return withTimeout(12_000) { result.await() }
        } finally { page.destroy() }
    }

    private fun isolated(clear: suspend (AppOrigin) -> Unit) = runBlocking {
        withContext(Dispatchers.Main) {
            val random = ThreadLocalRandom.current()
            val key = MessageKey(random.nextLong(3_000_000_000, 4_000_000_000), random.nextLong(3_000_000_000, 4_000_000_000))
            val sites = listOf(AppOrigin(key), AppOrigin(key.copy(accountId = key.accountId + 65536)), AppOrigin(key.copy(messageId = key.messageId + 1)))
            try {
                for (site in sites) assertEquals("true,true,true", store(site, true))
                clear(sites.first())
                for ((i, site) in sites.withIndex()) {
                    assertEquals(if (i == 0) "false,false,false" else "true,true,true", store(site, false))
                }
            } finally { for (site in sites) clear(site) }
        }
    }

    @Test fun siteCleanupLeavesTheOtherProfileAndTheNextMessageUntouched() = isolated { clearSite(app, it) }

    @Test fun legacyCleanupUsesOnlyTheDeletedDocumentsOrigin() = isolated { clearLegacySite(app, it) }
}
