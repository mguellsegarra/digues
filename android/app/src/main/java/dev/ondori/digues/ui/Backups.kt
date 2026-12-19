package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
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
import android.app.Activity
import android.app.KeyguardManager
import android.hardware.biometrics.BiometricManager.Authenticators
import android.hardware.biometrics.BiometricPrompt
import android.net.Uri
import android.os.Build
import android.os.CancellationSignal
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextAlign
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import java.time.*
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.text.NumberFormat

@Composable
internal fun SecureSurface() {
    val store = LocalStore.current
    DisposableEffect(store) {
        store.privateSurfaces++
        onDispose { store.privateSurfaces-- }
    }
}

@Suppress("DEPRECATION")
@Composable
internal fun ownerCheck(reason: String, result: (Boolean) -> Unit): () -> Unit {
    val activity = requireNotNull(LocalActivity.current)
    val respond by rememberUpdatedState(result)
    val store = LocalStore.current
    val fallback = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        respond(it.resultCode == Activity.RESULT_OK)
    }
    val signal = remember { CancellationSignal() }
    DisposableEffect(signal) { onDispose { signal.cancel() } }
    return {
        store.action {
            val guard = requireNotNull(activity.getSystemService(KeyguardManager::class.java))
            when {
                !guard.isDeviceSecure -> respond(true)
                Build.VERSION.SDK_INT >= 30 -> {
                    val prompt = BiometricPrompt.Builder(activity).setTitle(reason)
                        .setAllowedAuthenticators(Authenticators.BIOMETRIC_STRONG or Authenticators.DEVICE_CREDENTIAL).build()
                    prompt.authenticate(signal, activity.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                        override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult?) {
                            if (!signal.isCanceled) respond(true)
                        }
                        override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) {
                            if (!signal.isCanceled) respond(false)
                        }
                    })
                }
                else -> fallback.launch(requireNotNull(guard.createConfirmDeviceCredentialIntent(reason, null)))
            }
        }
    }
}

@Composable
private fun SecretCopy(label: String, value: String) {
    val store = LocalStore.current
    var copied by remember(value) { mutableStateOf(false) }
    LaunchedEffect(copied) { if (copied) { delay(1500); copied = false } }
    TextButton(onClick = { store.action { store.secretClipboard.copy(value); copied = true } }) {
        Icon(if (copied) Icons.Outlined.Check else Icons.Outlined.ContentCopy, null, Modifier.size(18.dp))
        Spacer(Modifier.width(6.dp))
        Text(if (copied) s(R.string.d_copied) else label, fontSize = 15.sp)
    }
}

@Composable
internal fun RecoveryPanel(account: Long) {
    val store = LocalStore.current
    var secret by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val reveal = ownerCheck(s(R.string.d_show_the_recovery_key_for_your_backups)) { allowed ->
        if (allowed) scope.launch {
            val key = optional { store.secrets.backupKey(store.client.getContact(account, 1).address) }
            ensureActive()
            if (store.accountId != account || !store.foreground) return@launch
            if (key == null) store.error = R.string.d_couldn_t_save else secret = key
        }
    }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { secret = null }
    if (secret != null) SecureSurface()
    Section(s(R.string.d_recovery_key)) {
        val key = secret
        if (key != null) {
            Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 5.dp)) {
                Text(key, color = ink, fontFamily = FontFamily.Monospace, fontSize = 18.sp)
                SecretCopy(s(R.string.d_copy), key)
            }
            ActionRow(s(R.string.d_hide_recovery_key), Icons.Outlined.VisibilityOff) { secret = null }
        } else ActionRow(s(R.string.d_show_recovery_key), Icons.Outlined.Key, onClick = reveal)
    }
    Hint(s(R.string.android_recovery_advice))
}

@Composable
internal fun rememberBackupWriter(account: Long): () -> Unit {
    val store = LocalStore.current
    val destination = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/x-tar")) { uri: Uri? ->
        if (uri != null && account == store.accountId) store.action(R.string.d_the_backup_file_couldn_t_be_created) {
            store.saveBackup(account, uri)
        }
    }
    return {
        if (store.accountId == account && !store.changing) {
            store.action { destination.launch("Digues-" + LocalDate.now() + ".tar") }
        }
    }
}

@Composable
internal fun BackupSettings() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val account = nav.accountId
    val locale = appLocale()
    val working = account == store.savingBackup
    val last = store.options.profile(account).lastBackup
    val chooseBackup = rememberBackupPicker()
    val previous = rememberSaveable(account) { last ?: 0L }
    val saved = last != null && last != previous
    val write = rememberBackupWriter(account)
    SettingsPage(s(R.string.d_backup)) {
        RecoveryPanel(account)
        Section {
            ActionRow(s(if (working) R.string.d_saving else R.string.d_save_backup), Icons.Outlined.SaveAlt,
                detail = last?.let {
                    val stamp = Instant.ofEpochMilli(it).atZone(ZoneId.systemDefault())
                    s(R.string.d_last_backup_arg, DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)
                        .withLocale(locale).format(stamp))
                }, trailing = {
                    if (working) CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
                }, onClick = if (store.changing) null else write)
            if (working) {
                val n = store.setupProgress
                if (n in 1..999) LinearProgressIndicator({ n / 1000f }, Modifier.fillMaxWidth())
                else LinearProgressIndicator(Modifier.fillMaxWidth())
            } else if (saved) ActionRow(s(R.string.d_backup_saved), Icons.Outlined.CheckCircle)
        }
        Hint(s(R.string.d_your_chats_and_contacts_are_locked_with_your_recovery_key_photos_and_f_078c3422))
        Section {
            ActionRow(s(R.string.d_restore), Icons.Outlined.Restore, s(R.string.d_choose_backup_file)) {
                chooseBackup()
            }
        }
    }
}

@Composable
internal fun rememberBackupPicker(): () -> Unit {
    val store = LocalStore.current
    val owner = store.accountId
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) store.restoreBackup(owner, uri)
    }
    return {
        if (!store.changing && store.importing == null && owner == store.accountId) {
            store.action(R.string.d_couldn_t_read_the_selected_backup_file) { pick.launch(arrayOf("*/*")) }
        }
    }
}

@Composable
internal fun RestoreProgress(operation: BackupImport) {
    val phase = operation.phase
    val wrong = phase == BackupImport.Phase.WrongKey
    val asking = wrong || phase == BackupImport.Phase.Key
    var key by remember(operation, phase) { mutableStateOf("") }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { key = "" }
    fun submit() {
        operation.submit(key)
        key = ""
    }
    AlertDialog(
        onDismissRequest = operation::cancel,
        properties = androidx.compose.ui.window.DialogProperties(
            securePolicy = androidx.compose.ui.window.SecureFlagPolicy.SecureOn, dismissOnClickOutside = asking),
        containerColor = colors.surface,
        title = { Text(s(if (asking) R.string.d_recovery_key else R.string.d_restoring), fontSize = 20.sp,
            fontWeight = FontWeight.Medium) },
        text = {
            if (asking) {
                Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    Text(s(if (wrong) R.string.d_wrong_recovery_key_check_it_and_try_again
                        else R.string.d_enter_the_recovery_key_or_passphrase_for_this_backup),
                        color = if (wrong) colors.error else secondary, fontSize = 15.sp)
                    OutlinedTextField(key, { key = it }, Modifier.fillMaxWidth(), singleLine = true,
                        shape = RoundedCornerShape(14.dp), label = { Text(s(R.string.d_recovery_key)) },
                        keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(
                            keyboardType = androidx.compose.ui.text.input.KeyboardType.Password,
                            autoCorrectEnabled = false, imeAction = androidx.compose.ui.text.input.ImeAction.Done),
                        keyboardActions = androidx.compose.foundation.text.KeyboardActions(onDone = { submit() }),
                        visualTransformation = androidx.compose.ui.text.input.PasswordVisualTransformation())
                }
            } else {
                val n = LocalStore.current.setupProgress
                if (phase == BackupImport.Phase.Importing && n in 1..999)
                    LinearProgressIndicator({ n / 1000f }, Modifier.fillMaxWidth())
                else LinearProgressIndicator(Modifier.fillMaxWidth())
            }
        },
        confirmButton = {
            if (asking) TextButton(onClick = ::submit, enabled = key.isNotEmpty()) { Text(s(R.string.d_restore)) }
        },
        dismissButton = {
            TextButton(onClick = operation::cancel, enabled = !operation.cancelling) { Text(s(R.string.d_cancel)) }
        }
    )
}

@Composable
internal fun LinkDevice() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val id = nav.accountId
    val activity = LocalActivity.current
    val transfer = remember(id) { store.transfer?.takeIf { it.account == id && !it.stopping } ?: DeviceTransfer(store, id) }
    var confirmStop by remember { mutableStateOf(false) }
    val exit = { if (transfer.transferring) confirmStop = true else nav.back() }
    val link = ownerCheck(s(R.string.d_link_a_new_device_to_this_profile)) { accepted ->
        if (nav.current.screen == Screen.LinkDevice && store.accountId == id) {
            if (accepted) {
                store.transfer = transfer
                transfer.start()
            } else nav.back()
        }
    }
    SecureSurface()
    BackHandler { exit() }
    LaunchedEffect(transfer) {
        if (transfer !== store.transfer) link()
    }
    DisposableEffect(transfer) {
        onDispose { if (activity?.isChangingConfigurations != true) transfer.close() }
    }
    if (transfer.transferring) {
        val view = androidx.compose.ui.platform.LocalView.current
        DisposableEffect(view) {
            val keep = view.keepScreenOn
            view.keepScreenOn = true
            onDispose { view.keepScreenOn = keep }
        }
    }
    SettingsPage(s(R.string.d_link_a_device), exit) {
        val failure = transfer.failure
        val code = transfer.code
        Section {
            Column(Modifier.padding(22.dp).fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(18.dp)) {
                if (transfer.finished || failure != null) {
                    val done = transfer.finished
                    Icon(if (done) Icons.Outlined.CheckCircle else Icons.Outlined.ErrorOutline, null, Modifier.size(86.dp),
                        tint = if (done) Color(0xFF31B86F) else colors.error)
                    Text(s(if (done) R.string.d_device_linked else R.string.d_transfer_failed), fontSize = 22.sp,
                        fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                    Text(s(failure ?: R.string.d_your_profile_is_ready_on_the_new_device_you_can_leave_this_screen_now),
                        textAlign = TextAlign.Center, color = secondary)
                    Primary(s(if (done) R.string.d_done else R.string.d_try_again), onClick = if (done) nav::back else link)
                } else {
                    val transferring = transfer.transferring
                    Box(Modifier.size(232.dp), contentAlignment = Alignment.Center) {
                        if (transferring) {
                            val fraction = transfer.progress / 1000f
                            CircularProgressIndicator({ fraction }, Modifier.size(144.dp), color = accent, strokeWidth = 7.dp,
                                trackColor = colors.surfaceVariant)
                            Text(NumberFormat.getPercentInstance(appLocale()).format(fraction), fontSize = 24.sp)
                        } else if (code != null) QrImage(code, Modifier.fillMaxSize()) else Busy()
                    }
                    Text(s(if (transferring) R.string.d_transferring_profile else R.string.d_scan_on_your_new_device),
                        fontSize = 20.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                    val steps = listOf(R.string.d_on_the_new_device_choose_i_already_have_a_profile,
                        R.string.d_scan_this_code_or_copy_and_paste_it_there, R.string.android_transfer_advice)
                    for ((i, step) in steps.withIndex()) {
                        val done = i < 2 && transferring
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Box(Modifier.size(25.dp).background(accent, CircleShape), contentAlignment = Alignment.Center) {
                                if (done) Icon(Icons.Outlined.Check, null, tint = Color.White, modifier = Modifier.size(17.dp))
                                else Text((i + 1).toString(), fontSize = 14.sp, color = Color.White)
                            }
                            Text(s(step), color = if (done) secondary else ink, fontSize = 16.sp)
                        }
                    }
                    if (transferring) TextButton(onClick = { confirmStop = true }) {
                        Text(s(R.string.d_stop_transfer), color = colors.error)
                    } else if (code != null) SecretCopy(s(R.string.d_copy_code), code)
                }
            }
        }
        if (!transfer.finished && failure == null) Hint(s(R.string.d_anyone_with_this_code_gets_your_profile_chats_and_keys))
    }
    if (confirmStop) Confirm(s(R.string.d_stop_the_transfer), s(R.string.d_stop_transfer), { confirmStop = false },
        s(R.string.d_the_new_device_won_t_get_your_profile), true) { transfer.close(); nav.back() }
}
