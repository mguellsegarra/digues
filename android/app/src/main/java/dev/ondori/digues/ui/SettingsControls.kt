package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import dev.ondori.digues.R
import androidx.compose.ui.graphics.vector.ImageVector

internal class ProfileConfig(private val store: AppStore, private val account: Long, values: Map<String, String?>) {
    private val entries = mutableStateMapOf<String, String?>().apply { putAll(values) }
    private val saving = mutableSetOf<String>()

    operator fun get(key: String) = entries.getValue(key)

    fun set(key: String, value: String?, restart: Boolean = false) {
        val old = entries.getValue(key)
        if (old == value || account != store.accountId || !saving.add(key)) return
        entries[key] = value
        store.action {
            try {
                store.client.setConfig(account, key, value)
                if (restart) store.reconcile(restart = true)
            } catch (e: Exception) {
                entries[key] = old
                throw e
            } finally {
                saving.remove(key)
            }
        }
    }

    @Composable
    fun Toggle(key: String, title: String, icon: ImageVector? = null, detail: String? = null, default: Boolean = false,
               inverted: Boolean = false, restart: Boolean = false) {
        val flag = get(key)?.let { it == "1" } ?: default
        ToggleRow(title, flag != inverted, icon, detail) { checked ->
            set(key, if (checked != inverted) "1" else "0", restart)
        }
    }
}

internal suspend fun AppStore.config(account: Long, vararg keys: String): ProfileConfig {
    val result = client.rpc<Map<String, String?>>("batch_get_config", account, keys.toList())
    require(keys.all { it in result })
    return ProfileConfig(this, account, result)
}

@Composable
internal fun <T : Any> SettingsContent(
    revision: Any? = null, load: suspend AppStore.(Long) -> T, content: @Composable (T) -> Unit
) {
    val account = LocalNav.current.accountId
    val store = LocalStore.current
    var round by remember { mutableIntStateOf(0) }
    var selected by remember(account, revision) { mutableStateOf<T?>(null) }
    var failed by remember(account, revision, round) { mutableStateOf(false) }
    LaunchedEffect(account, revision, round) {
        val loaded = optional { store.load(account) }
        ensureActive()
        if (store.accountId != account) return@LaunchedEffect
        if (loaded == null) failed = true else selected = loaded
    }
    val data = selected
    when {
        data != null -> content(data)
        failed -> Section {
            ActionRow(s(R.string.d_retry), Icons.Outlined.Refresh, s(R.string.d_couldn_t_load_some_settings_try_again_later)) { round++ }
        }
        else -> Box(Modifier.fillMaxWidth().height(104.dp)) { Busy() }
    }
}

@Composable
internal fun <K> SelectRow(
    title: String, value: K, options: Map<K, String>, icon: ImageVector? = null, detail: String? = null, select: (K) -> Unit
) {
    var choosing by remember { mutableStateOf(false) }
    ActionRow(title, icon, detail, trailing = {
        val text = options[value]
        if (text != null) Text(text, Modifier.widthIn(max = 144.dp), color = accent, fontSize = 15.sp, maxLines = 2,
            overflow = TextOverflow.Ellipsis)
    }) { choosing = true }
    if (choosing) Sheet({ choosing = false }) {
        Text(title, Modifier.padding(horizontal = 20.dp, vertical = 10.dp), fontSize = 20.sp,
            color = ink, fontWeight = FontWeight.SemiBold)
        Column(Modifier.verticalScroll(rememberScrollState())) {
            for ((key, label) in options) {
                ActionRow(label, trailing = {
                    if (key == value) Icon(Icons.Outlined.Check, null, tint = accent)
                }) { choosing = false; select(key) }
            }
        }
    }
}
