package dev.ondori.digues

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.background
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import dev.ondori.digues.domain.DeepLink
import dev.ondori.digues.ui.*

class MainActivity : ComponentActivity() {
    private val store get() = (application as DiguesApplication).store
    private val requests by viewModels<ExternalRequests>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        if (savedInstanceState == null) receive(intent)
        setContent {
            val language = store.options.language
            val configuration = LocalConfiguration.current
            val context = remember(configuration, language) { this.localized(language) }
            CompositionLocalProvider(
                LocalContext provides context,
                LocalConfiguration provides if (language.isBlank()) configuration else context.resources.configuration,
                // Dialogs install a new platform context. Keep the chosen language and track system changes there too.
                LocalResources providesComputed {
                    LocalConfiguration.currentValue
                    context.resources
                },
                LocalStore provides store
            ) {
                ObserveBattery()
                DiguesTheme(store.options) {
                    val isDark = dark
                    val savePower = store.power.active
                    LaunchedEffect(configuration, savePower) {
                        @Suppress("DEPRECATION")
                        val display = windowManager.defaultDisplay
                        val active = display.mode
                        val fastest = display.supportedModes.asSequence()
                            .filter { it.physicalWidth == active.physicalWidth && it.physicalHeight == active.physicalHeight }
                            .maxOfOrNull { it.refreshRate } ?: 0f
                        val requested = if (!savePower && fastest > 60.5f) fastest.coerceAtMost(120f) else 0f
                        if (window.attributes.preferredRefreshRate != requested)
                            window.attributes = window.attributes.apply { preferredRefreshRate = requested }
                    }
                    val hide = store.options.hideInRecents || store.privateSurfaces > 0 || store.importing != null
                    val call = store.calls.current
                    val chatBars = store.chatBars?.takeIf { it.key.accountId == store.accountId }?.icons
                    val darkBars = store.darkSurfaces > 0 || call != null && !call.minimized
                    SideEffect {
                        WindowCompat.getInsetsController(window, window.decorView).apply {
                            isAppearanceLightStatusBars = !darkBars && call == null && (chatBars?.lightStatusBar ?: !isDark)
                            isAppearanceLightNavigationBars = !darkBars && (chatBars?.lightNavigationBar ?: !isDark)
                        }
                        if (hide) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    val accountId = store.accountId
                    val backdrop = if (accountId == null || store.failed || !store.started)
                        Modifier.background(colors.surface) else Modifier
                    CallHost(call) {
                        Box(Modifier.fillMaxSize().then(backdrop)) {
                            val incoming = requests.intent
                            val welcome = store.welcome
                            val share = incoming != null && (incoming.action != Intent.ACTION_VIEW || incoming.data?.scheme == "content")
                            when {
                                store.failed -> Column(Modifier.fillMaxSize().padding(28.dp),
                                    verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically),
                                    horizontalAlignment = Alignment.CenterHorizontally) {
                                    Text(s(R.string.d_digues_couldn_t_start))
                                    Primary(s(R.string.d_retry)) { store.start() }
                                }
                                !store.started -> Busy()
                                accountId == null -> {
                                    val link = incoming?.dataString?.let(DeepLink::parse) as? DeepLink.Qr
                                    Welcome(initialCode = link?.code, received = { if (link != null) requests.consume(incoming) })
                                }
                                welcome != null && welcome.account == accountId -> key(welcome) {
                                    WelcomeFinish(welcome) {
                                        if (store.welcome === welcome) store.welcome = null
                                    }
                                }
                                else -> key(accountId) {
                                    DiguesRoot(accountId, incoming.takeUnless { share }) { requests.consume(incoming) }
                                    if (share) {
                                        LaunchedEffect(incoming) { requests.show(store, accountId, incoming) }
                                        requests.share?.let { active ->
                                            if (active.origin == accountId && call == null) {
                                                key(active) { ShareSheet(active) { requests.consume(incoming) } }
                                            } else if (active.origin != accountId) {
                                                LaunchedEffect(active) { requests.consume(incoming) }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    store.importing?.let { RestoreProgress(it) }
                    store.alert?.let { alert ->
                        AlertDialog(onDismissRequest = { store.alert = null }, text = { Text(alert.localized()) },
                            confirmButton = { TextButton(onClick = { store.error = null }) { Text(s(R.string.d_ok)) } })
                    }
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receive(intent)
    }

    private fun receive(intent: Intent) {
        if (intent.action == dev.ondori.digues.calls.CallService.ANSWER || intent.action == dev.ondori.digues.calls.CallService.OPEN)
            store.calls.open(intent)
        requests.receive(intent)
    }

    override fun onStart() {
        super.onStart()
        store.foreground = true
        store.checkSpeech()
        store.notifications.syncConnection()
        store.live.resume()
        if (store.started) store.refresh()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) store.secretClipboard.expire()
    }

    override fun onStop() {
        store.foreground = false
        super.onStop()
    }
}
