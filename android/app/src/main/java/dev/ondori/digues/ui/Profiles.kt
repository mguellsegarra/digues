package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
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
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.browser.customtabs.CustomTabsIntent
import dev.ondori.digues.media.avatarFile
import dev.ondori.digues.media.discardAttachment
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.res.painterResource

@Composable
internal fun ProfileSheet(selectChats: (() -> Unit)?, close: () -> Unit) {
    val nav = LocalNav.current
    val store = LocalStore.current
    Sheet(close) {
        Column(Modifier.heightIn(max = viewportSize().height * .8f).verticalScroll(rememberScrollState())) {
            ProfileRows(false, close)
            HorizontalDivider(Modifier.padding(vertical = 6.dp), thickness = DividerDefaults.Thickness, color = colors.outlineVariant)
            ActionRow(s(R.string.d_select_chats), Icons.Outlined.Checklist,
                onClick = selectChats?.let { select -> { close(); select() } })
            val offline = store.options.offline
            ActionRow(s(if (offline) R.string.d_go_online else R.string.d_go_offline), Icons.Outlined.AirplanemodeActive) {
                close()
                store.update { it.copy(offline = !offline) }
            }
            ActionRow(s(R.string.d_add_profile), Icons.Outlined.Add) { close(); nav.go(Screen.Welcome) }
            ActionRow(s(R.string.d_profiles), Icons.Outlined.ManageAccounts) { close(); nav.go(Screen.Profiles) }
        }
    }
}

@Composable
private fun ProfileRows(edit: Boolean, close: () -> Unit) {
    val nav = LocalNav.current
    val store = LocalStore.current
    var selected by remember { mutableStateOf<Profile?>(null) }
    var removing by remember { mutableStateOf<Pair<Profile, Boolean>?>(null) }
    val profiles = store.profiles
    profiles.forEachIndexed { index, p ->
        key(p.id) {
            Row(Modifier.fillMaxWidth().semantics { this.selected = p.id == nav.accountId }.clickable(enabled = !store.changing) {
                close()
                if (p.id != store.accountId) store.action { store.switchTo(p.id) }
            }.heightIn(min = 70.dp).padding(horizontal = 16.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Avatar(p.name, p.color, p.photo, 46.dp)
                Column(Modifier.weight(1f)) {
                    Text(p.name, fontSize = 17.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.Medium)
                    if (p.address.isNotEmpty() && p.address != p.name)
                        Text(p.address, fontSize = 14.sp, color = secondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                if (p.id == nav.accountId) Icon(Icons.Outlined.CheckCircle, null, tint = accent)
                else Counter(p.unread, small = true)
                if (edit) Tool(Icons.Outlined.MoreVert, R.string.d_more) { selected = p }
            }
        }
    }
    selected?.let { p ->
        val index = profiles.indexOfFirst { it.id == p.id }
        var remote by remember(p.id) { mutableStateOf(false) }
        LaunchedEffect(p.id) {
            remote = optional { store.client.listTransports(p.id) }?.any { it.addr.endsWith("@chat.digues.me", true) } == true
        }
        fun move(to: Int) {
            selected = null
            store.action { store.moveProfile(p.id, to) }
        }
        Sheet({ selected = null }) {
            if (index > 0) ActionRow(s(R.string.d_move_up), Icons.Outlined.ArrowUpward) { move(index - 1) }
            if (index in 0 until profiles.lastIndex) ActionRow(s(R.string.d_move_down), Icons.Outlined.ArrowDownward) { move(index + 1) }
            ActionRow(s(R.string.d_remove_profile), Icons.Outlined.PersonRemove, danger = true) {
                selected = null; removing = p to false
            }
            if (remote) ActionRow(s(R.string.d_delete_account), Icons.Outlined.DeleteForever, danger = true) {
                selected = null; removing = p to true
            }
        }
    }
    removing?.let { (p, remote) ->
        Confirm(s(R.string.d_delete_profile_arg, p.name), s(if (remote) R.string.d_delete_account else R.string.d_remove_profile),
            { removing = null }, s(if (remote) R.string.android_delete_relay else R.string.android_remove_explanation), true) {
            store.action { store.removeProfile(p.id, remote) }
        }
    }
}

@Composable
internal fun ProfilesScreen() {
    val nav = LocalNav.current
    Column(Modifier.fillMaxSize().background(colors.background).navigationBarsPadding()) {
        Header(s(R.string.d_profiles), nav::back)
        Column(Modifier.verticalScroll(rememberScrollState())) {
            Section {
                ProfileRows(true) { }
                ActionRow(s(R.string.d_add_profile), Icons.Outlined.Add) { nav.go(Screen.Welcome) }
            }
        }
    }
}

internal const val PRIVACY_URL = "https://digues.me/privacy/"

internal fun Context.browser(url: String, inApp: Boolean, appLinks: Boolean = true) {
    val uri = Uri.parse(url)
    if (uri.scheme?.lowercase() !in setOf("https", "http") || uri.host.isNullOrEmpty()) throw UserError(R.string.d_can_t_open_link)
    if (!inApp) {
        startActivity(Intent(Intent.ACTION_VIEW, uri))
        return
    }
    if (appLinks && android.os.Build.VERSION.SDK_INT >= 30) {
        try {
            startActivity(Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE)
                .addFlags(Intent.FLAG_ACTIVITY_REQUIRE_NON_BROWSER or Intent.FLAG_ACTIVITY_REQUIRE_DEFAULT))
            return
        } catch (_: android.content.ActivityNotFoundException) {
            // No installed app owns this link. Open the custom tab below.
        }
    }
    val tab = CustomTabsIntent.Builder().setShowTitle(true).build()
    val browser = androidx.browser.customtabs.CustomTabsClient.getPackageName(this, null)
    if (browser != null) tab.intent.setPackage(browser)
    tab.launchUrl(this, uri)
}

internal val languages = linkedMapOf(
    "ca" to "Català", "oc" to "Aranés", "eu" to "Euskara", "gl" to "Galego", "es" to "Castellano", "en" to "English",
    "fr" to "Français", "it" to "Italiano", "ro" to "Română", "pt" to "Português", "de" to "Deutsch",
    "zh-Hans" to "简体中文", "ja" to "日本語", "uk" to "Українська", "ru" to "Русский", "ko" to "한국어"
)

@Composable
internal fun SettingsScreen(tab: Boolean = false, bottom: Int = 0) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val context = LocalContext.current
    val profile = store.profile ?: return
    val prefs = store.options
    var invite by remember { mutableStateOf(false) }
    var language by remember { mutableStateOf(false) }
    var draft by remember(profile.id) { mutableStateOf<ProfileDraft?>(null) }
    var saving by remember { mutableStateOf(false) }
    var picking by remember { mutableStateOf(false) }
    val scroll = rememberScrollState()
    val editor = draft
    fun finishEdit() {
        val temp = draft?.pickedPhoto
        draft = null
        if (temp != null) store.scope.launch { context.discardAttachment(profile.id, temp) }
    }
    DisposableEffect(profile.id) {
        onDispose { if (!saving) finishEdit() }
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri != null && draft != null && !picking && !saving) {
            picking = true
            val original = draft?.original
            store.action {
                try {
                    val file = context.avatarFile(profile.id, uri)
                    val current = draft
                    if (store.accountId != profile.id || current == null || current.original !== original) {
                        context.discardAttachment(profile.id, file.path)
                    } else {
                        draft = current.copy(photo = file.path)
                        context.discardAttachment(profile.id, current.pickedPhoto)
                    }
                } finally { picking = false }
            }
        }
    }
    fun open(url: String) { store.action { context.browser(url, prefs.inAppBrowser, prefs.appLinks) } }
    androidx.activity.compose.BackHandler(editor != null) { if (!saving) finishEdit() }
    fun pickPhoto() {
        if (picking || saving) return
        if (draft == null) draft = ProfileDraft(profile)
        picker.launch("image/*")
    }
    fun save() {
        if (editor == null || saving || picking || editor.name.isBlank()) return
        saving = true
        store.action(R.string.d_couldn_t_save) {
            try {
                store.saveProfile(editor)
                finishEdit()
            } finally { saving = false }
        }
    }
    val back: (() -> Unit)? = when {
        editor != null -> ({ if (!saving) finishEdit() })
        tab -> null
        else -> nav::back
    }
    SettingsFrame(scroll, back, editor != null, qr = { invite = true }, edit = { draft = ProfileDraft(profile) },
        canSave = editor != null && editor.name.isNotBlank() && !saving && !picking, save = ::save,
        profile = { collapse ->
            ProfileHeading(profile, editor, scroll, collapse, enabled = !picking && !saving,
                showProfiles = { nav.go(Screen.Profiles) }, changePhoto = ::pickPhoto,
                copyAddress = { context.copyText(profile.address) }) {
                if (editor != null) {
                    TextButton(onClick = ::pickPhoto, enabled = !picking && !saving) { Text(s(R.string.d_change_photo)) }
                    if (editor.photo != null) TextButton(onClick = {
                        draft = editor.copy(photo = null)
                        store.scope.launch { context.discardAttachment(profile.id, editor.pickedPhoto) }
                    }, enabled = !picking && !saving) { Text(s(R.string.d_remove_photo)) }
                    OutlinedTextField(editor.name, { draft = draft?.copy(name = it) }, Modifier.fillMaxWidth(), enabled = !saving,
                        label = { Text(s(R.string.d_display_name)) }, singleLine = true)
                    OutlinedTextField(editor.bio, { draft = draft?.copy(bio = it) }, Modifier.fillMaxWidth(), enabled = !saving,
                        label = { Text(s(R.string.d_bio)) }, maxLines = 6)
                }
            }
        }
    ) {
        ProfileSection(R.string.d_account) {
            SettingCell(R.string.d_profiles, SettingColor.Blue, painterResource(R.drawable.settings_account), trailing = {
                Counter(store.profiles.sumOf { if (it.id != profile.id) it.unread else 0 }, spoken = R.plurals.d_count_unread_in_other_profiles)
            }) { nav.go(Screen.Profiles) }
            SettingCell(R.string.d_add_profile, SettingColor.Green, painterResource(R.drawable.settings_invite)) { nav.go(Screen.Welcome) }
            SettingCell(R.string.d_link_a_device, SettingColor.Cyan, painterResource(R.drawable.settings_devices)) { nav.go(Screen.LinkDevice) }
            SettingCell(R.string.d_backup, SettingColor.Purple, rememberVectorPainter(Icons.Filled.CloudUpload)) { nav.go(Screen.Backup) }
            SettingCell(R.string.d_relays, SettingColor.Orange, rememberVectorPainter(Icons.Filled.Dns)) { nav.go(Screen.Relays) }
        }
        ProfileSection(R.string.d_chats) {
            SettingCell(R.string.d_notifications, SettingColor.Red, painterResource(R.drawable.settings_sounds)) { nav.go(Screen.Notifications) }
            SettingCell(R.string.d_privacy_and_security, SettingColor.Green, painterResource(R.drawable.settings_privacy)) { nav.go(Screen.Privacy) }
            SettingCell(R.string.d_data_and_storage, SettingColor.Cobalt, painterResource(R.drawable.settings_data)) { nav.go(Screen.Data) }
            SettingCell(R.string.d_chat_folders, SettingColor.Sky, painterResource(R.drawable.settings_folders)) { nav.go(Screen.Folders) }
        }
        ProfileSection(R.string.d_personalization) {
            SettingCell(R.string.d_appearance, SettingColor.Orange, painterResource(R.drawable.settings_chat)) { nav.go(Screen.Appearance) }
            SettingCell(R.string.d_stickers_and_gifs, SettingColor.Purple, rememberVectorPainter(Icons.Filled.EmojiEmotions)) { nav.go(Screen.Stickers) }
        }
        ProfileSection(R.string.d_general) {
            SettingCell(R.string.d_offline_mode, SettingColor.Gray, rememberVectorPainter(Icons.Filled.AirplanemodeActive),
                checked = prefs.offline) { store.update { it.copy(offline = !it.offline) } }
            SettingCell(R.string.d_power_saving, SettingColor.Tangerine, painterResource(R.drawable.settings_power)) { nav.go(Screen.Power) }
            SettingCell(R.string.d_voice_transcription, SettingColor.Cyan, rememberVectorPainter(Icons.Filled.GraphicEq),
                s(if (prefs.transcription == "server") R.string.d_custom else R.string.d_on_device)) { nav.go(Screen.Voice) }
            SettingCell(R.string.d_app_catalog, SettingColor.Blue, rememberVectorPainter(Icons.Filled.Widgets)) { nav.go(Screen.Catalog) }
            SettingCell(R.string.d_attachment_bar, SettingColor.Green, rememberVectorPainter(Icons.Filled.AttachFile)) { nav.go(Screen.AttachmentBar) }
            SettingCell(R.string.d_language, SettingColor.Purple, painterResource(R.drawable.settings_language), languages[prefs.language] ?: s(R.string.d_system)) { language = true }
            SettingCell(R.string.d_advanced, SettingColor.Gray, rememberVectorPainter(Icons.Filled.Tune)) { nav.go(Screen.Advanced) }
        }
        ProfileSection(R.string.d_about) {
            SettingCell(R.string.d_report_a_problem, SettingColor.Blue, painterResource(R.drawable.settings_ask)) { open("https://github.com/mguellsegarra/digues/issues/new") }
            SettingCell(R.string.d_privacy_policy, SettingColor.Green, painterResource(R.drawable.settings_policy)) { open(PRIVACY_URL) }
            SettingCell(R.string.d_star_on_github, SettingColor.Orange, rememberVectorPainter(Icons.Filled.Star)) { open("https://github.com/mguellsegarra/digues") }
            SettingCell(R.string.d_share_digues, SettingColor.Cyan, rememberVectorPainter(Icons.Filled.Share)) { context.shareText("https://digues.me") }
        }
        Text("Digues ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})", color = secondary, fontSize = 13.sp,
            textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            modifier = Modifier.fillMaxWidth().padding(top = 6.dp, bottom = (bottom + 42).dp))
    }
    if (invite) InviteSheet(nav.accountId) { invite = false }
    if (language) Sheet({ language = false }) {
        val system = s(R.string.d_system)
        LazyColumn(Modifier.heightIn(max = 580.dp)) {
            items((mapOf("" to system) + languages).toList(), key = { it.first }) { (code, title) ->
                ActionRow(title, trailing = { if (code == prefs.language) Icon(Icons.Outlined.Check, null, tint = accent) }) {
                    language = false
                    store.update { it.copy(language = code) }
                }
            }
        }
    }
}
