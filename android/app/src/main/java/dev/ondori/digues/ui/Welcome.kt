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
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.activity.compose.BackHandler
import androidx.compose.animation.*
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.semantics.password
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize

internal val welcomeSurface: Color @Composable get() = if (dark) Color(0xFF0D1117) else Color.White

private enum class Step { Welcome, Profile, Relay, Import, Invite }

@Composable
internal fun Minai(index: Int, modifier: Modifier = Modifier) {
    val image = rememberArtwork(if (dark) R.drawable.minai_sprites_dark else R.drawable.minai_sprites)
    val bounds = dev.ondori.digues.media.MinaiFrames.cells[index.coerceIn(0, 3)]
    Canvas(modifier.aspectRatio(bounds[2].toFloat() / bounds[3])) {
        if (image != null) drawImage(image, IntOffset(bounds[0], bounds[1]), IntSize(bounds[2], bounds[3]),
            IntOffset.Zero, IntSize(size.width.toInt(), size.height.toInt()))
    }
}

@Composable
internal fun Welcome(close: (() -> Unit)? = null, initialCode: String? = null, received: (() -> Unit)? = null) {
    val store = LocalStore.current
    val start = when {
        initialCode == null -> Step.Welcome
        initialCode.startsWith("dclogin:", true) -> Step.Import
        else -> Step.Invite
    }
    var step by remember(initialCode) { mutableStateOf(start) }
    var scanning by remember(initialCode) { mutableStateOf(false) }
    var invitation by remember(initialCode) { mutableStateOf(initialCode.takeIf { start == Step.Invite }.orEmpty()) }
    var transfer by remember(initialCode) { mutableStateOf(initialCode.takeIf { start == Step.Import }.orEmpty()) }
    var name by remember { mutableStateOf("") }
    var relay by remember { mutableStateOf("nine.testrun.org") }
    val photo = rememberAvatarDraft(store.accountId ?: 0L)
    val chooseBackup = rememberBackupPicker()
    fun scanned(value: String) {
        if (step == Step.Invite) invitation = value else if (step == Step.Import) transfer = value
        scanning = false
    }
    var chooseRelay by remember { mutableStateOf(false) }
    var preparing by remember { mutableStateOf(false) }
    val working = store.changing || preparing
    val back: () -> Unit = {
        if (scanning) scanning = false
        else if (working) store.cancelSetup()
        else when (step) {
            Step.Welcome -> close?.invoke()
            Step.Profile, Step.Import -> step = Step.Welcome
            Step.Invite -> step = if (start == Step.Invite) Step.Welcome else Step.Profile
            Step.Relay -> step = Step.Profile
        }
    }
    fun begin() {
        if (working) return
        val code = when (step) {
            Step.Invite -> ProfileCode.invite(invitation)
            Step.Import -> ProfileCode.link(transfer)
            else -> null
        }
        val displayName = name
        val server = relay
        preparing = true
        store.action {
            try {
                photo.usePhoto { store.create(displayName, server, it, code) }
                received?.invoke()
                close?.invoke()
            } finally {
                preparing = false
            }
        }
    }
    BackHandler(step != Step.Welcome || close != null, onBack = back)
    val context = LocalContext.current
    Column(Modifier.fillMaxSize().background(welcomeSurface).imePadding().navigationBarsPadding()) {
        if (scanning) {
            Scanner(back, ::scanned)
            return@Column
        }
        Row(Modifier.fillMaxWidth().statusBarsPadding().height(56.dp).padding(horizontal = 4.dp),
            verticalAlignment = Alignment.CenterVertically) {
            if (step != Step.Welcome || close != null) {
                Tool(if (working) Icons.Outlined.Close else Icons.AutoMirrored.Outlined.ArrowBack,
                    if (working) R.string.d_cancel else R.string.d_back, onClick = back)
            }
            if (close == null && (step == Step.Profile || step == Step.Relay)) {
                Box(Modifier.weight(1f).padding(horizontal = 12.dp), contentAlignment = Alignment.Center) {
                    WelcomeProgress(if (step == Step.Profile) 1 else 2)
                }
                Spacer(Modifier.width(48.dp))
            }
        }
        AnimatedContent(step, transitionSpec = {
            val sign = if (targetState.ordinal > initialState.ordinal) 1 else -1
            (slideInHorizontally(tween(300, easing = EaseOut)) { sign * it / 5 } + fadeIn(tween(200)))
                .togetherWith(slideOutHorizontally(tween(210)) { -sign * it / 6 } + fadeOut(tween(140)))
        }, label = "onboarding", modifier = Modifier.fillMaxSize()) { current ->
            Column(Modifier.fillMaxSize().wrapContentWidth(Alignment.CenterHorizontally)
                .widthIn(max = 480.dp).padding(horizontal = 28.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(vertical = 12.dp),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically)) {
                    when (current) {
                        Step.Welcome -> {
                            MinaiStory()
                            Minai(1, Modifier.height(150.dp))
                            Text(s(R.string.d_digues), fontSize = 36.sp, fontWeight = FontWeight.Bold, color = ink)
                            WelcomeText(s(R.string.d_private_encrypted_chat_without_a_phone_number))
                        }
                        Step.Profile -> {
                            PhotoChooser(photo, name, 100.dp, !working, accentHex)
                            WelcomeTitle(s(R.string.d_your_profile))
                            WelcomeText(s(R.string.d_choose_a_name_and_an_optional_photo_people_you_chat_with_will_see_them_4daf7ac2))
                            OutlinedTextField(name, { name = it }, Modifier.fillMaxWidth(),
                                label = { Text(s(R.string.d_your_name)) }, singleLine = true,
                                shape = RoundedCornerShape(14.dp), keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words))
                        }
                        Step.Relay -> {
                            Minai(2, Modifier.height(138.dp))
                            WelcomeTitle(s(R.string.d_choose_a_relay))
                            WelcomeText(s(R.string.d_relays_deliver_your_encrypted_messages_without_reading_them_you_can_ke_603f9acc))
                            Surface(shape = RoundedCornerShape(16.dp), color = colors.surfaceVariant) {
                                ActionRow(relay, Icons.Outlined.Dns, detail = relayLocations[relay]?.let { s(it) },
                                    trailing = { Text(s(R.string.d_change), color = accent) },
                                    onClick = if (working) null else ({ chooseRelay = true }))
                            }
                        }
                        Step.Import, Step.Invite -> {
                            val joining = current == Step.Invite
                            val chooseQr = rememberQrPicker({ if (current == step) scanned(it) })
                            WelcomeTitle(s(if (joining) R.string.d_use_invite_code else R.string.d_welcome_back))
                            if (!joining) {
                                WelcomeText(s(R.string.android_link_instructions, s(R.string.d_settings), s(R.string.d_link_a_device)))
                                WelcomeText(s(R.string.d_scan_its_qr_code_paste_the_code_text_here_or_pick_a_screenshot_of_the))
                            }
                            ActionRow(s(R.string.d_scan_qr_code), Icons.Outlined.QrCodeScanner,
                                onClick = if (working) null else ({ scanning = true }))
                            ActionRow(s(R.string.d_choose_qr_screenshot), Icons.Outlined.PhotoLibrary,
                                onClick = chooseQr.takeUnless { working })
                            if (joining) InviteCodeField(invitation, R.string.d_invitation_code) { invitation = it }
                            else {
                                InviteCodeField(transfer, R.string.d_qr_code) { transfer = it }
                                ActionRow(s(R.string.d_or_restore_from_a_backup), Icons.Outlined.FolderOpen,
                                    onClick = chooseBackup.takeUnless { working })
                            }
                        }
                    }
                }
                if (working && store.setupProgress in 1..999) LinearProgressIndicator(
                    { store.setupProgress / 1000f }, Modifier.fillMaxWidth().padding(vertical = 16.dp))
                val label = when (current) {
                    Step.Welcome -> R.string.d_get_started
                    Step.Profile -> R.string.d_continue
                    Step.Import -> R.string.d_link_this_device
                    Step.Relay, Step.Invite -> R.string.d_create_profile
                }
                Primary(s(label), enabled = when (current) {
                    Step.Profile -> name.isNotBlank() && !photo.loading
                    Step.Import -> transfer.isNotBlank()
                    Step.Invite -> invitation.isNotBlank() && !photo.loading
                    else -> true
                }, busy = working || photo.loading) {
                    when (current) {
                        Step.Welcome -> step = Step.Profile
                        Step.Profile -> step = Step.Relay
                        else -> begin()
                    }
                }
                if (current == Step.Welcome) TextButton(onClick = { step = Step.Import },
                    modifier = Modifier.padding(top = 8.dp).heightIn(min = 48.dp)) {
                    Text(s(R.string.d_i_already_have_a_profile), fontSize = 15.sp, textAlign = TextAlign.Center)
                }
                if (current == Step.Profile) TextButton(onClick = { step = Step.Invite },
                    modifier = Modifier.padding(top = 8.dp).heightIn(min = 48.dp)) {
                    Text(s(R.string.d_use_invite_code), fontSize = 15.sp, textAlign = TextAlign.Center)
                }
                if (current == Step.Relay) TextButton(onClick = {
                    store.action { context.browser(PRIVACY_URL, store.options.inAppBrowser, store.options.appLinks) }
                }, modifier = Modifier.padding(top = 8.dp).heightIn(min = 48.dp)) {
                    Text(s(R.string.d_privacy_policy), fontSize = 15.sp, textAlign = TextAlign.Center)
                }
                Spacer(Modifier.height(24.dp))
            }
        }
    }
    if (chooseRelay) RelayPicker(relay, { chooseRelay = false }) { relay = it; chooseRelay = false }
}

@Composable
internal fun InviteCodeField(value: String, label: Int, change: (String) -> Unit) {
    val secret = remember(value) { DeepLink.containsCredential(value) }
    if (secret) SecureSurface()
    OutlinedTextField(value, change, Modifier.fillMaxWidth().semantics { if (secret) password() }, maxLines = 4,
        label = { Text(s(label)) }, shape = RoundedCornerShape(14.dp),
        keyboardOptions = KeyboardOptions(keyboardType = if (secret) KeyboardType.Password else KeyboardType.Uri,
            autoCorrectEnabled = false),
        visualTransformation = if (secret) PasswordVisualTransformation() else VisualTransformation.None)
}

@Composable
internal fun WelcomeTitle(text: String) {
    Text(text, fontSize = 26.sp, fontWeight = FontWeight.SemiBold, color = ink, textAlign = TextAlign.Center)
}

@Composable
internal fun WelcomeText(text: String) {
    Text(text, Modifier.widthIn(max = 298.dp), fontSize = 17.sp, lineHeight = 24.sp, color = secondary,
        textAlign = TextAlign.Center, style = LocalTextStyle.current.copy(lineBreak = LineBreak.Heading))
}

@Composable
internal fun RelayPicker(current: String, close: () -> Unit, choose: (String) -> Unit) {
    var custom by remember { mutableStateOf("") }
    val relays = relayLocations.keys
    Sheet(close) {
        Text(s(R.string.d_choose_a_relay), Modifier.padding(horizontal = 18.dp), fontWeight = FontWeight.SemiBold, fontSize = 20.sp)
        OutlinedTextField(custom, { custom = it }, Modifier.fillMaxWidth().padding(16.dp), label = { Text(s(R.string.d_custom)) },
            singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
            trailingIcon = { Tool(Icons.Outlined.Check, R.string.d_done, enabled = runCatching { relayQr(custom) }.isSuccess) { choose(custom.trim()) } })
        Column(Modifier.heightIn(max = 400.dp).verticalScroll(rememberScrollState())) {
            relays.forEach { domain ->
                ActionRow(domain, detail = s(relayLocations.getValue(domain)), trailing = { RadioButton(domain == current, onClick = null) }) { choose(domain) }
            }
        }
    }
}

@Composable
private fun MinaiStory() {
    val reduceMotion = LocalStore.current.power.reduceMotion
    Column(Modifier.widthIn(max = 364.dp).fillMaxWidth().semantics(mergeDescendants = true) {},
        verticalArrangement = Arrangement.spacedBy(4.dp)) {
        repeat(3) { index ->
            val answer = index == 1
            val bubble = remember(answer) { BubbleShape(answer, false, false, 15f) }
            val tint = if (!answer) accent else if (dark) Color(0xFF9C87F0) else Color(0xFF6B4FD8)
            val text = s(when (index) {
                0 -> R.string.d_what_shall_we_do_what_shall_we_say
                1 -> R.string.d_say_we_re_minairons_pyrenean_sprites
                else -> R.string.d_and_that_digues_means_say_in_catalan
            })
            val entry = remember(reduceMotion) { Animatable(if (reduceMotion) 1f else 0f) }
            LaunchedEffect(entry) {
                if (!reduceMotion) {
                    delay(300L + 550L * index)
                    entry.animateTo(1f, spring(dampingRatio = .8f, stiffness = 330f))
                }
            }
            Column(Modifier.align(if (answer) Alignment.End else Alignment.Start).widthIn(max = 290.dp)
                .graphicsLayer {
                    alpha = entry.value.coerceIn(0f, 1f)
                    translationY = 8.dp.toPx() * (1f - entry.value)
                }.background(tint.copy(alpha = if (answer && !dark) .09f else .14f), bubble)
                .padding(start = if (answer) 12.dp else 18.dp, end = if (answer) 18.dp else 12.dp,
                    top = 7.dp, bottom = 8.dp)) {
                Text(if (answer) "Minairó" else "Minai", fontSize = 13.sp, lineHeight = 17.sp,
                    fontWeight = FontWeight.SemiBold, color = tint)
                Text(text, fontSize = 14.sp, lineHeight = 18.sp, color = ink)
            }
        }
    }
}
