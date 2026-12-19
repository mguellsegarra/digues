package dev.ondori.digues.webxdc

import android.annotation.SuppressLint
import android.net.Uri
import android.util.LruCache
import android.webkit.*
import androidx.core.view.doOnLayout
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import dev.ondori.digues.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import java.io.ByteArrayInputStream
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.serialization.json.*

/** One local origin and one ordered core connection for each open message. */
internal class AppPage private constructor(
    private val store: AppStore, private val content: WebxdcContent, private val bridge: ByteArray, private val privacy: String,
    private val paths: Set<String>
) {
    private val key = content.key
    val origin = AppOrigin(key)
    private val closed = AtomicBoolean()
    private val inbound = Channel<String>(capacity = 24)
    private val cache = object : LruCache<String, ByteArray>(6 shl 20) {
        override fun sizeOf(key: String, value: ByteArray) = value.size.coerceAtLeast(1)
    }
    private var bound = false
    private var location: AppLocation? = null
    private var laidOut = false
    private var joined = false
    private var queued = 0
    var visible = true
    private var live: WebView? = null
    var fileRequest: ValueCallback<Array<Uri>>? = null
        private set

    fun files(selected: List<Uri>) {
        val pending = fileRequest
        fileRequest = null
        pending?.onReceiveValue(selected.filter { it.scheme == "content" }.take(100).takeIf {
            it.isNotEmpty() && visible && !closed.get()
        }?.toTypedArray())
    }

    private fun response(mime: String, bytes: ByteArray?, status: Int = 200): WebResourceResponse {
        val headers = mapOf("Content-Security-Policy" to AppOrigin.policy, "Cache-Control" to "no-store",
            "X-Content-Type-Options" to "nosniff", "Referrer-Policy" to "no-referrer", "X-DNS-Prefetch-Control" to "off",
            "Permissions-Policy" to "camera=(), microphone=(), geolocation=(), display-capture=()")
        return WebResourceResponse(mime, if (mime.startsWith("text/") || mime == "application/json") "utf-8" else null,
            status, if (status == 200) "OK" else "Unavailable", headers, ByteArrayInputStream(bytes ?: ByteArray(0)))
    }

    // WebView calls this synchronously on its resource thread.
    private fun serve(request: WebResourceRequest): WebResourceResponse {
        val path = origin.path(request.url.toString())
        if (closed.get() || request.method != "GET" || path == null) return response("text/plain", null, 403)
        if (path.substringAfterLast('/') == "webxdc.js") return response("text/javascript", bridge)
        return try {
            if (path == "webxdc-update.json") {
                val serial = request.url.query?.toLongOrNull()?.takeIf { it in 0..4294967295L } ?: return response("text/plain", null, 400)
                val data = runBlocking {
                    withTimeout(15_000) {
                        store.client.rpc<String>("get_webxdc_status_updates", key.accountId, key.messageId, serial)
                    }
                }
                response("application/json", data.toByteArray())
            } else {
                if (path !in paths) return response("text/plain", null, 404)
                val bytes = cache[path] ?: runBlocking {
                    withTimeout(15_000) { store.client.webxdcBlob(key, path) }
                }.also { if (it.size <= cache.maxSize()) cache.put(path, it) }
                response(AppOrigin.mime(path), bytes)
            }
        } catch (_: Exception) {
            response("text/plain", null, 503)
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    fun bind(view: WebView, initial: AppLocation, onFiles: (Array<String>, Boolean) -> Unit, onLink: (String) -> Unit,
             finished: () -> Unit, failed: () -> Unit) {
        if (closed.get() || bound || store.accountId != key.accountId) return failed()
        view.settings.apply {
            allowContentAccess = false
            allowFileAccess = false
            blockNetworkLoads = true
            javaScriptCanOpenWindowsAutomatically = false
            javaScriptEnabled = true
            domStorageEnabled = true
            setGeolocationEnabled(false)
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            cacheMode = WebSettings.LOAD_NO_CACHE
        }
        CookieManager.getInstance().setAcceptThirdPartyCookies(view, false)
        val trusted = setOf(origin.origin)
        if (WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
            WebViewCompat.addDocumentStartJavaScript(view, privacy, setOf("*"))
        } else return failed()
        if (WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
            WebViewCompat.addWebMessageListener(view, "DiguesNative", trusted) { _, message, source, mainFrame, _ ->
                if (mainFrame && source.toString().removeSuffix("/") == origin.origin && !closed.get() && visible &&
                    message.type == androidx.webkit.WebMessageCompat.TYPE_STRING) {
                    val text = message.data ?: return@addWebMessageListener
                    if (text.length > WebxdcAction.maxChars || queued > WebxdcAction.maxChars - text.length ||
                        !inbound.trySend(text).isSuccess) store.error = R.string.d_couldn_t_send
                    else queued += text.length
                }
            }
        } else return failed()
        live = view
        bound = true
        location = initial
        store.webxdc.opened(key)
        view.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest) = serve(request)
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val url = request.url.toString()
                if (request.isForMainFrame && origin.path(url) != null) return false
                if (!closed.get() && visible && request.isForMainFrame && request.hasGesture() && MessageLinks.isWeb(url)) onLink(url)
                return true
            }
            override fun onPageStarted(view: WebView, url: String, icon: android.graphics.Bitmap?) {
                files(emptyList())
            }
            override fun onPageFinished(view: WebView, url: String) {
                if (!closed.get() && origin.path(url) != null) finished()
            }
            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame && !closed.get()) failed()
            }
            override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) {
                if (request.isForMainFrame && !closed.get()) failed()
            }
            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                live = null
                if (!closed.get()) failed()
                return true
            }
        }
        view.webChromeClient = object : WebChromeClient() {
            override fun onPermissionRequest(request: PermissionRequest) = request.deny()
            override fun onShowFileChooser(view: WebView, callback: ValueCallback<Array<Uri>>, params: FileChooserParams): Boolean {
                if (closed.get() || !visible || fileRequest != null || origin.path(view.url.orEmpty()) == null) return false
                fileRequest = callback
                val types = params.acceptTypes.flatMap { it.split(',') }.mapNotNull { type ->
                    if ('/' in type) type else MimeTypeMap.getSingleton().getMimeTypeFromExtension(type.removePrefix("."))
                }
                onFiles(types.ifEmpty { listOf("*/*") }.toTypedArray(), params.mode == FileChooserParams.MODE_OPEN_MULTIPLE)
                return true
            }
        }
        view.doOnLayout {
            if (!closed.get() && live === view && store.accountId == key.accountId) {
                laidOut = true
                view.loadUrl(origin.navigate(location?.href))
            }
        }
    }

    fun navigate(target: AppLocation) {
        val view = live ?: return
        if (closed.get() || !visible || store.accountId != key.accountId || target === location) return
        location = target
        if (!laidOut || target.href.isNullOrBlank()) return
        val url = origin.navigate(target.href)
        if (view.url != url) view.loadUrl(url)
    }

    private suspend fun leave() {
        if (!joined) return
        joined = false
        optional { store.client.command("leave_webxdc_realtime", key.accountId, key.messageId) }
    }

    suspend fun process(share: (MiniAppShare) -> Unit) = coroutineScope {
        val events = launch {
            store.events.collect { event ->
                if (closed.get() || store.accountId != key.accountId) return@collect
                if (!event.overflow && (event.contextId != key.accountId || event.msgId != key.messageId)) return@collect
                if (event.kind == "WebxdcStatusUpdate" || event.overflow) {
                    live?.evaluateJavascript("window.__webxdcUpdate?.()", null)
                } else if (joined && event.kind == "WebxdcRealtimeData") {
                    val target = live ?: return@collect
                    val data = event.realtimeData ?: return@collect
                    val value = withContext(Dispatchers.Default) {
                        data.joinToString(",", "[", "]") { (it.toInt() and 255).toString() }
                    }
                    if (joined && !closed.get() && store.accountId == key.accountId && live === target) {
                        target.evaluateJavascript("window.__webxdcRealtime?.($value)", null)
                    }
                }
            }
        }
        try {
            for (source in inbound) {
                queued -= source.length
                if (closed.get() || store.accountId != key.accountId) break
                try {
                    val action = withContext(Dispatchers.Default) { WebxdcAction.parse(source, content.info.sendUpdateMaxSize) }
                    if (closed.get() || store.accountId != key.accountId) break
                    when (action) {
                        is WebxdcAction.Update -> {
                            store.client.webxdcUpdate(key, action.json)
                            if (!closed.get() && store.accountId == key.accountId) {
                                live?.evaluateJavascript("window.__webxdcUpdate?.()", null)
                            }
                        }
                        is WebxdcAction.Share -> if (visible) share(action.value)
                        WebxdcAction.LoadFailed -> if (visible) store.error = R.string.d_couldn_t_load_apps
                        WebxdcAction.Join -> if (!joined) withContext(NonCancellable) {
                            store.client.command("send_webxdc_realtime_advertisement", key.accountId, key.messageId)
                            joined = true
                        }
                        WebxdcAction.Leave -> leave()
                        is WebxdcAction.Send -> if (joined)
                            store.client.command("send_webxdc_realtime_data", key.accountId, key.messageId, action.bytes)
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    if (!closed.get() && store.accountId == key.accountId) {
                        store.error = e.userMessage(R.string.d_couldn_t_send)
                    }
                }
            }
        } finally {
            events.cancel()
            withContext(NonCancellable) { leave() }
        }
    }

    fun close() {
        if (!closed.compareAndSet(false, true)) return
        live = null
        if (bound) store.webxdc.closed(key)
        inbound.close()
        files(emptyList())
        cache.evictAll()
    }

    companion object {
        suspend fun create(store: AppStore, content: WebxdcContent, file: String): AppPage {
            val info = content.info
            val name = store.client.getConfig(content.key.accountId, "displayname")?.ifBlank { null } ?: "Unnamed"
            return withContext(Dispatchers.IO) {
                AppLibrary.validate(File(file))
                val paths = AppArchive.open(file) { it.entries.keys.toSet() }
                store.webxdc.rememberSite(content.key)
                val identity = buildJsonObject {
                    put("selfAddr", info.selfAddr)
                    put("selfName", name)
                    put("sendUpdateInterval", info.sendUpdateInterval)
                    put("sendUpdateMaxSize", info.sendUpdateMaxSize)
                    put("isAppSender", info.isAppSender)
                    put("isBroadcast", info.isBroadcast)
                }
                fun asset(name: String) = store.app.assets.open(name).bufferedReader().use { it.readText() }
                val bridge = asset("webxdc.js").replace("__DIGUES_PROFILE__", identity.toString()).toByteArray()
                val privacy = asset("webxdc-privacy.js")
                AppPage(store, content, bridge, privacy, paths)
            }
        }
    }
}
