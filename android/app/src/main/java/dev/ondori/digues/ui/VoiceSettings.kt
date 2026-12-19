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
import android.os.SystemClock
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.style.TextAlign
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import dev.ondori.digues.media.Transcription

@Composable
internal fun VoiceSettings() {
    val store = LocalStore.current
    val opts = store.options
    val custom = opts.transcription == "server"
    val server = remember(opts.transcriptionUrl) { SpeechServer.parse(opts.transcriptionUrl) }
    var scanning by remember { mutableStateOf(false) }
    var sharing by remember { mutableStateOf(false) }
    var incoming by remember { mutableStateOf<SpeechConfig?>(null) }
    var manual by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf(false) }
    var revision by remember { mutableIntStateOf(0) }
    var saving by remember { mutableStateOf(false) }
    val available = custom && server != null || !custom && store.deviceSpeech
    val device = s(R.string.d_this_device)
    val cloud = s(R.string.d_custom_server)
    fun propose(config: SpeechConfig, entered: Boolean) {
        incoming = config
        manual = entered
    }
    if (scanning) {
        Scanner({ scanning = false }) { raw ->
            scanning = false
            val config = SpeechConfig.parse(raw)
            if (config != null) propose(config, false)
            else store.error = R.string.d_not_a_transcription_qr_code
        }
        return
    }
    SettingsPage(s(R.string.d_voice_transcription)) {
        Section {
            ToggleRow(s(R.string.d_voice_dictation), opts.dictationEnabled, Icons.Outlined.Mic,
                enabled = available || opts.dictationEnabled) { v ->
                store.update { it.copy(dictationEnabled = v, dictationMode = v) }
            }
            if (available) DictationGuide()
        }
        Hint(s(if (available) R.string.d_tap_the_microphone_button_to_switch_between_voice_messages_and_dictati_016c642f
            else if (custom) R.string.d_enter_a_valid_transcription_server_url_in_settings
            else R.string.d_transcription_isn_t_available_for_your_language))
        Section(s(R.string.d_dictation_style)) {
            val example = s(R.string.d_hi_marc_i_m_on_my_way_see_you_at_8)
            for (casual in listOf(false, true)) {
                VoiceChoice(s(if (casual) R.string.d_casual else R.string.d_original),
                    DictationFormatter.format(example, casual, opts.language), opts.dictationCasual == casual) {
                    store.update { it.copy(dictationCasual = casual) }
                }
            }
        }
        Hint(s(R.string.d_applies_to_messages_you_dictate_voice_messages_you_receive_stay_as_the_47d23955))
        Section(s(R.string.d_transcribe_on)) {
            VoiceChoice(device, s(R.string.d_audio_stays_on_this_device), !custom) {
                store.update { it.copy(transcription = "device") }
            }
            VoiceChoice(cloud, s(R.string.d_openai_compatible_v1_audio_transcriptions), custom) {
                when {
                    server == null -> editing = true
                    !custom -> propose(SpeechConfig(opts.transcriptionUrl, null, null, null), true)
                }
            }
        }
        if (custom) {
            ServerSettings(server, revision, { editing = true }) { revision++ }
        }
        Section {
            val choices = linkedMapOf("" to s(R.string.d_automatic)).apply { putAll(languages) }
            if (opts.transcriptionLanguage !in choices) choices[opts.transcriptionLanguage] = opts.transcriptionLanguage
            SelectRow(s(R.string.d_language), opts.transcriptionLanguage, choices, Icons.Outlined.Language) { code ->
                store.update { it.copy(transcriptionLanguage = code) }
            }
        }
        Hint(s(R.string.d_used_for_dictation_and_received_voice_messages))
        Section {
            ActionRow(s(R.string.d_scan_server_qr_code), Icons.Outlined.QrCodeScanner) { scanning = true }
            if (custom && server != null) ActionRow(s(R.string.d_share_server_qr_code), Icons.Outlined.QrCode2) { sharing = true }
        }
    }
    if (editing) StringPrompt(s(R.string.d_custom_server), opts.transcriptionUrl, { editing = false },
        label = "https://", valid = { SpeechServer.parse(it) != null }) { value ->
        editing = false
        if (!custom || value != opts.transcriptionUrl) propose(SpeechConfig(value, null, null, null), true)
    }
    incoming?.let { config ->
        val next = requireNotNull(SpeechServer.parse(config.url))
        var remove by remember(config, server, revision) { mutableStateOf<Boolean?>(null) }
        LaunchedEffect(config, server, revision) {
            remove = if (server == null || server.origin == next.origin || config.apiKey != null) false
                else optional { !store.secrets.get(server.key).isNullOrEmpty() }
            if (remove == null) {
                incoming = null
                store.error = R.string.d_something_went_wrong
            }
        }
        if (remove == null) return@let
        val warning = listOfNotNull(s(R.string.d_voice_messages_and_dictation_will_be_sent_to_arg, next.origin.trimEnd('/')),
            if (remove == true) s(R.string.d_your_saved_api_key_will_be_removed) else null,
            if (!next.base.isHttps) s(R.string.d_this_server_uses_plain_http_audio_and_the_api_key_travel_unencrypted)
            else null).joinToString("\n\n")
        val activate = !manual
        Confirm(s(R.string.d_use_this_transcription_server), s(R.string.d_use_server), { incoming = null }, warning) {
            if (!saving) {
                saving = true
                store.action {
                    try {
                        store.setSpeechServer(config, activate)
                        revision++
                    } finally { saving = false }
                }
            }
        }
    }
    if (sharing && custom && server != null) ShareSpeechCode(server) { sharing = false }
}

@Composable
private fun VoiceChoice(title: String, detail: String, selected: Boolean, set: () -> Unit) {
    ActionRow(title, detail = detail, trailing = {
        RadioButton(selected, onClick = null, modifier = Modifier.size(26.dp))
    }, onClick = set)
}

@Composable
private fun ServerSettings(server: SpeechServer?, revision: Int, editUrl: () -> Unit, changed: () -> Unit) {
    val store = LocalStore.current
    val options = store.options
    var editingModel by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    var request by remember { mutableStateOf<Job?>(null) }
    val settings = listOf(options.transcriptionUrl, options.transcriptionModel, options.transcriptionLanguage)
    var elapsed by remember(settings, revision) { mutableStateOf<Long?>(null) }
    var error by remember(settings, revision) { mutableStateOf<ErrorText?>(null) }
    DisposableEffect(settings, revision) { onDispose { request?.cancel(); request = null } }
    Section(s(R.string.d_server)) {
        ActionRow(s(R.string.d_url), Icons.Outlined.Language, options.transcriptionUrl, onClick = editUrl)
        ActionRow(s(R.string.d_model), Icons.Outlined.Tune, options.transcriptionModel) { editingModel = true }
        if (server != null) {
            key(server.key, revision) { SecretSetting(server.key, s(R.string.d_api_key), changed) }
            val status = error?.localized() ?: elapsed?.let { s(R.string.d_connected_count_ms, it) }
            ActionRow(s(R.string.d_test_connection), Icons.Outlined.NetworkCheck, status, trailing = {
                if (request != null) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                else if (elapsed != null) Icon(Icons.Outlined.Check, null, tint = accent)
            }) {
                if (request == null) request = scope.launch(start = CoroutineStart.LAZY) {
                    error = null
                    elapsed = null
                    val start = SystemClock.elapsedRealtime()
                    try {
                        Transcription.test(store, options)
                        ensureActive()
                        elapsed = SystemClock.elapsedRealtime() - start
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        error = e.errorText()
                    } finally {
                        if (isActive) request = null
                    }
                }
                request?.start()
            }
        }
    }
    if (server != null && !server.base.isHttps)
        Hint(s(R.string.d_this_server_uses_plain_http_audio_and_the_api_key_travel_unencrypted))
    Hint(s(R.string.android_key_local))
    if (server != null) {
        Section(s(R.string.d_read_aloud)) {
            ToggleRow(s(R.string.d_read_messages_on_server), options.narrationOrigin == server.origin,
                Icons.Outlined.RecordVoiceOver, s(R.string.d_uses_your_server_for_speak_with_automatic_language_detection)) { v ->
                store.update { it.copy(narrationOrigin = server.origin.takeIf { v }) }
            }
        }
    }
    if (editingModel) StringPrompt(s(R.string.d_model), options.transcriptionModel, { editingModel = false },
        valid = { it.length <= 512 && it.none(Char::isISOControl) }) { value ->
        store.update { it.copy(transcriptionModel = value.ifBlank { UserOptions().transcriptionModel }) }
        editingModel = false
    }
}

@Composable
private fun ShareSpeechCode(server: SpeechServer, close: () -> Unit) {
    val store = LocalStore.current
    val opts = store.options
    var hasKey by remember(server) { mutableStateOf(false) }
    var token by remember(server) { mutableStateOf<String?>(null) }
    var request by remember(server) { mutableStateOf(false) }
    val confirm = ownerCheck(s(R.string.d_include_api_key)) { authorized -> if (authorized) request = true }
    LaunchedEffect(server) {
        val exists = optional { !store.secrets.get(server.key).isNullOrEmpty() }
        if (exists == null) store.error = R.string.d_something_went_wrong
        else hasKey = exists
    }
    if (request) LaunchedEffect(server, request) {
        token = optional { store.secrets.get(server.key) }
        if (token == null) store.error = R.string.d_something_went_wrong
        request = false
    }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { request = false; token = null }
    val code = remember(opts.transcriptionUrl, opts.transcriptionModel, opts.transcriptionLanguage, token) {
        SpeechConfig(opts.transcriptionUrl, opts.transcriptionModel, opts.transcriptionLanguage.ifBlank { null }, token).encode()
    }
    SecureSurface()
    Sheet(close) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp),
            horizontalAlignment = Alignment.CenterHorizontally) {
            Text(server.base.host, fontSize = 20.sp, fontWeight = FontWeight.SemiBold, color = ink)
            QrImage(code, Modifier.padding(vertical = 12.dp).widthIn(max = 280.dp).fillMaxWidth(.9f))
            Text(s(R.string.d_scan_on_another_device_to_use_this_transcription_server), color = secondary,
                fontSize = 14.sp, lineHeight = 19.sp, textAlign = TextAlign.Center)
            if (hasKey) ToggleRow(s(R.string.d_include_api_key), token != null, Icons.Outlined.Key) {
                if (it) confirm() else token = null
            }
            TextButton(close) { Text(s(R.string.d_done)) }
        }
    }
}

@Composable
private fun DictationGuide() {
    val options = LocalStore.current.options
    val motion = !LocalStore.current.power.reduceMotion
    val sample = s(R.string.d_hi_marc_i_m_on_my_way_see_you_at_8)
    val words = remember(sample, options.dictationCasual) {
        DictationFormatter.format(sample, options.dictationCasual, options.language).split(' ')
    }
    var count by remember(words) { mutableIntStateOf(0) }
    var dictating by remember { mutableStateOf(false) }
    var holding by remember { mutableStateOf(false) }
    LaunchedEffect(words, motion) {
        if (!motion) {
            count = words.size
            holding = false
            dictating = true
            return@LaunchedEffect
        }
        while (isActive) {
            count = 0
            dictating = false
            delay(1000)
            dictating = true
            delay(650)
            holding = true
            delay(600)
            for (i in 1..words.size) { count = i; delay(210) }
            holding = false
            delay(3000)
        }
    }
    val scale by animateFloatAsState(if (holding) 1.13f else 1f, tween(200, easing = EaseOut), label = "voice")
    val typed = words.take(count).joinToString(" ")
    Row(Modifier.fillMaxWidth().clearAndSetSemantics {}.padding(horizontal = 18.dp, vertical = 6.dp)
        .clip(RoundedCornerShape(18.dp)).background(colors.background).padding(10.dp),
        horizontalArrangement = Arrangement.spacedBy(9.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f).background(colors.surface, RoundedCornerShape(20.dp)).heightIn(min = 40.dp)
            .padding(horizontal = 12.dp, vertical = 7.dp), contentAlignment = Alignment.CenterStart) {
            Text(typed.ifBlank { s(R.string.d_message) }, color = if (typed.isBlank()) secondary else ink, fontSize = 15.sp,
                lineHeight = 20.sp, maxLines = 1, overflow = TextOverflow.StartEllipsis)
        }
        Box(Modifier.size(40.dp), contentAlignment = Alignment.Center) {
            Box(Modifier.size((34 * scale).dp).background(accent, CircleShape), contentAlignment = Alignment.Center) {
                Icon(if (dictating) Icons.Outlined.GraphicEq else Icons.Outlined.Mic, null, Modifier.size(22.dp), tint = Color.White)
            }
        }
    }
}

