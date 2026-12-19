package dev.ondori.digues.webxdc

import android.annotation.SuppressLint
import android.content.Context
import android.webkit.*
import androidx.webkit.WebStorageCompat
import androidx.webkit.WebViewFeature
import dev.ondori.digues.domain.AppOrigin
import kotlinx.coroutines.*

internal suspend fun clearSite(context: Context, site: AppOrigin) = withContext(Dispatchers.Main.immediate) {
    if (WebViewFeature.isFeatureSupported(WebViewFeature.DELETE_BROWSING_DATA)) {
        val done = CompletableDeferred<Unit>()
        val domain = WebStorageCompat.deleteBrowsingDataForSite(WebStorage.getInstance(), site.origin) {
            done.complete(Unit)
        }
        check(domain == site.host)
        checkNotNull(withTimeoutOrNull(15_000) { done.await() })
    } else {
        clearLegacySite(context, site)
    }
}

// Older WebViews only clear Web SQL with deleteOrigin. Run a fixed local document at this origin for the other stores.
@SuppressLint("SetJavaScriptEnabled")
internal suspend fun clearLegacySite(context: Context, site: AppOrigin) {
    val finished = CompletableDeferred<Boolean>()
    val view = WebView(context)
    try {
        view.settings.apply {
            blockNetworkLoads = true
            allowContentAccess = false
            allowFileAccess = false
            domStorageEnabled = true
            javaScriptEnabled = true
        }
        view.webChromeClient = object : WebChromeClient() {
            override fun onReceivedTitle(view: WebView, title: String?) {
                if (title == "done" || title == "error") finished.complete(title == "done")
            }
        }
        view.webViewClient = object : WebViewClient() {
            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                finished.complete(false)
                return true
            }
        }
        WebStorage.getInstance().deleteOrigin(site.origin)
        view.loadDataWithBaseURL(site.origin + "/", cleanup, "text/html", "utf-8", null)
        check(withTimeoutOrNull(15_000) { finished.await() } == true)
    } finally { view.destroy() }
}

private const val cleanup = """<!doctype html><meta charset="utf-8"><script>
(async () => {
    localStorage.clear()
    sessionStorage.clear()
    for (const cookie of document.cookie.split(';')) {
        const name = cookie.split('=')[0].trim()
        if (name) document.cookie = name+'=; Max-Age=0; Path=/'
    }
    if (window.caches) for (const name of await caches.keys()) await caches.delete(name)
    if (window.indexedDB) for (const db of await indexedDB.databases()) {
        await new Promise((resolve, reject) => {
            const request = indexedDB.deleteDatabase(db.name)
            request.onsuccess = resolve
            request.onerror = reject
        })
    }
})().then(() => document.title='done', () => document.title='error')
</script>"""
