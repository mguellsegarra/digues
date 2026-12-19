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
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign

@Composable
internal fun WelcomeProgress(step: Int, modifier: Modifier = Modifier) {
    val label = s(R.string.d_step_count_of_4, step)
    Row(modifier.widthIn(max = 364.dp).fillMaxWidth().semantics { contentDescription = label },
        horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        repeat(4) { index ->
            val fill by animateFloatAsState(if (index < step) 1f else 0f, tween(200), label = "progress")
            val active = accent
            val inactive = secondary.copy(alpha = .18f)
            Canvas(Modifier.weight(1f).height(4.dp)) {
                val r = androidx.compose.ui.geometry.CornerRadius(size.height / 2)
                drawRoundRect(inactive, cornerRadius = r)
                drawRoundRect(active, cornerRadius = r, alpha = fill)
            }
        }
    }
}

@Composable
internal fun WelcomeFinish(welcome: WelcomeSession, finish: () -> Unit) {
    val account = welcome.account
    val store = LocalStore.current
    val context = LocalContext.current
    var invite by rememberSaveable(account) { mutableStateOf(false) }
    val last = store.options.profile(account).lastBackup
    val initial = rememberSaveable(account) { last ?: 0L }
    val saved = last != null && last != initial
    val saving = store.savingBackup == account
    val write = rememberBackupWriter(account)
    val side = with(LocalDensity.current) { 180.dp.roundToPx() }
    var code by remember(account, side) { mutableStateOf<InviteCode?>(null) }
    var failed by remember(account, side) { mutableStateOf(false) }
    var retry by remember(account) { mutableIntStateOf(0) }
    LaunchedEffect(account, side, retry) {
        failed = false
        val rendered = optional {
            val raw = welcome.invite(store.client)
            renderInvites(context, raw, side).digues
        }
        ensureActive()
        if (store.welcome !== welcome || store.accountId != account) return@LaunchedEffect
        code = rendered
        failed = rendered == null
    }
    fun next() {
        if (saving || store.accountId != account) return
        if (invite) finish() else invite = true
    }
    BackHandler { next() }
    Column(Modifier.fillMaxSize().background(welcomeSurface).systemBarsPadding(),
        horizontalAlignment = Alignment.CenterHorizontally) {
        Column(Modifier.widthIn(max = 480.dp).fillMaxSize().padding(horizontal = 28.dp),
            horizontalAlignment = Alignment.CenterHorizontally) {
            WelcomeProgress(if (invite) 4 else 3, Modifier.padding(vertical = 26.dp))
            key(invite) {
                Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(vertical = 12.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically)) {
                    if (invite) {
                        Minai(0, Modifier.height(132.dp))
                        WelcomeTitle(s(R.string.d_your_profile_is_ready))
                        WelcomeText(s(R.string.d_send_an_invite_to_anyone_you_want_to_chat_with))
                        val shape = RoundedCornerShape(20.dp)
                        Box(Modifier.size(180.dp).clip(shape).background(Color.White)
                            .border(.5.dp, Color.Black.copy(.14f), shape), contentAlignment = Alignment.Center) {
                            val image = code?.image
                            when {
                                image != null -> Image(image.asImageBitmap(), s(R.string.d_qr_code),
                                    Modifier.fillMaxSize(), filterQuality = FilterQuality.None)
                                failed -> TextButton(onClick = { retry++ }) { Text(s(R.string.d_retry)) }
                                code != null -> Text(s(R.string.android_qr_failed), Modifier.padding(14.dp),
                                    textAlign = TextAlign.Center, color = Color(0xFF263440))
                                else -> Busy()
                            }
                        }
                    } else {
                        Minai(3, Modifier.height(112.dp))
                        WelcomeTitle(s(if (saved) R.string.d_backup_saved else R.string.android_welcome_backup))
                        WelcomeText(s(R.string.android_welcome_restore))
                        Column(Modifier.fillMaxWidth()) { RecoveryPanel(account) }
                        if (!saved) Hint(s(R.string.d_your_chats_and_contacts_are_locked_with_your_recovery_key_photos_and_f_078c3422))
                    }
                }
            }
            if (invite) {
                val message = code?.let { s(R.string.d_chat_with_me_on_digues_arg, it.link) }
                Primary(s(R.string.d_share_my_link), enabled = message != null) {
                    if (message != null && account == store.accountId) store.action {
                        if (account == store.accountId) context.shareText(message)
                    }
                }
            } else if (saved) {
                Primary(s(R.string.d_continue), onClick = ::next)
            } else {
                Primary(s(R.string.d_save_backup), enabled = !store.changing, busy = saving, onClick = write)
            }
            if (invite || !saved) TextButton(onClick = ::next, enabled = !saving,
                modifier = Modifier.fillMaxWidth().padding(top = 8.dp).heightIn(min = 48.dp)) {
                Text(s(R.string.d_not_now), fontSize = 15.sp, textAlign = TextAlign.Center)
            }
            Spacer(Modifier.height(24.dp))
        }
    }
}
