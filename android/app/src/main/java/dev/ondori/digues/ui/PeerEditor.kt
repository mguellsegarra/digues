// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.*
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.*
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import dev.ondori.digues.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.PeerDraft
import dev.ondori.digues.domain.channel
import dev.ondori.digues.media.avatarFile
import dev.ondori.digues.media.discardAttachment
import kotlinx.coroutines.*

@Composable
internal fun PeerEditor(p: PeerController, info: ChatInfo, contact: ContactInfo?, close: () -> Unit) {
    val context = LocalContext.current
    val store = p.store
    val title = when {
        contact != null -> R.string.d_edit_contact
        info.channel -> R.string.d_edit_channel
        else -> R.string.d_edit_group
    }
    var draft by remember(p, contact?.id) { mutableStateOf(PeerDraft.start(p.key, info, contact, p.description)) }
    var saving by remember(p) { mutableStateOf(false) }
    var picking by remember(p) { mutableStateOf(false) }
    var remove by remember(p) { mutableStateOf(false) }
    var error by remember(p) { mutableStateOf<Int?>(null) }
    var temporary by remember(p) { mutableStateOf<String?>(null) }
    var attached by remember(p) { mutableStateOf(true) }
    val idle = !saving && !picking
    val focus = remember(p) { FocusRequester() }
    val descriptionFocus = remember(p) { FocusRequester() }
    LaunchedEffect(p.description) { draft = draft.seedDescription(p.description) }

    fun discardPhoto() {
        val path = temporary ?: return
        temporary = null
        store.scope.launch { context.discardAttachment(p.account, path) }
    }
    DisposableEffect(p) {
        onDispose {
            attached = false
            if (!saving) discardPhoto()
        }
    }

    val photo = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri != null && !picking && !saving && store.accountId == p.account && draft.details) {
            picking = true
            error = null
            store.scope.launch {
                try {
                    val file = context.avatarFile(p.account, uri)
                    if (attached && store.accountId == p.account) {
                        discardPhoto()
                        temporary = file.path
                        draft = draft.picture(file.path)
                    } else context.discardAttachment(p.account, file.path)
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    error = R.string.d_couldn_t_read_that_image
                } finally {
                    picking = false
                }
            }
        }
    }
    fun save() {
        if (saving || picking || !draft.canSave || store.accountId != p.account) return
        saving = true
        error = null
        store.scope.launch {
            try {
                p.save(draft) { draft = it }
                if (attached && store.accountId == p.account) close()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                error = e.userMessage(R.string.d_couldn_t_save)
            } finally {
                saving = false
                if (!attached) discardPhoto()
            }
        }
    }

    Sheet(close, dismissible = !saving) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp).heightIn(min = 52.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Tool(Icons.Outlined.Close, R.string.d_cancel, enabled = !saving, onClick = close)
            Text(s(title), Modifier.weight(1f).padding(horizontal = 8.dp), color = ink, fontSize = 20.sp,
                fontWeight = FontWeight.Medium, overflow = TextOverflow.Ellipsis, maxLines = 1)
            if (saving || picking) {
                CircularProgressIndicator(Modifier.padding(12.dp).size(24.dp), color = accent, strokeWidth = 2.dp)
            } else Tool(Icons.Outlined.Check, R.string.d_done, enabled = draft.canSave, tint = accent, onClick = ::save)
        }
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 12.dp)) {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 23.dp, top = 12.dp, bottom = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
                val photoLabel = s(if (draft.photo == null) R.string.d_set_photo else R.string.d_change_photo)
                val pick = if (!draft.details) Modifier else Modifier.clip(CircleShape)
                    .clickable(enabled = idle, role = Role.Button, onClickLabel = photoLabel) { photo.launch("image/*") }
                    .semantics { contentDescription = photoLabel }
                Box {
                    Avatar(draft.name, contact?.color ?: info.color, draft.photo, 64.dp, pick)
                    if (draft.details) Box(
                        Modifier.align(Alignment.BottomEnd).size(25.dp).background(accent, CircleShape)
                            .border(2.dp, colors.surface, CircleShape), contentAlignment = Alignment.Center
                    ) {
                        Icon(Icons.Outlined.PhotoCamera, null, Modifier.size(14.dp), tint = colors.onPrimary)
                    }
                }
                val next = draft.description != null
                val name = s(R.string.d_name)
                BasicTextField(draft.name, { draft = draft.rename(it); error = null },
                    Modifier.weight(1f).focusRequester(focus).semantics { contentDescription = name }
                        .heightIn(min = 48.dp).padding(vertical = 12.dp),
                    enabled = idle, singleLine = true,
                    textStyle = TextStyle(fontSize = 18.sp, lineHeight = 24.sp, color = ink),
                    cursorBrush = SolidColor(accent),
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words,
                        imeAction = if (next) ImeAction.Next else ImeAction.Done),
                    keyboardActions = KeyboardActions(onNext = { if (next) descriptionFocus.requestFocus() }, onDone = { save() })
                ) { field ->
                    Box {
                        if (draft.name.isEmpty()) Text(name, color = secondary, fontSize = 18.sp)
                        field()
                    }
                }
            }
            draft.description?.let { value ->
                HorizontalDivider(Modifier.padding(start = 23.dp), color = colors.outlineVariant)
                val label = s(R.string.d_description)
                BasicTextField(value, { draft = draft.describe(it); error = null },
                    Modifier.fillMaxWidth().focusRequester(descriptionFocus).semantics { contentDescription = label }
                        .padding(horizontal = 23.dp).padding(top = 15.dp, bottom = 9.dp),
                    enabled = idle, minLines = 3, maxLines = 8,
                    textStyle = TextStyle(fontSize = 16.sp, lineHeight = 21.sp, color = ink),
                    cursorBrush = SolidColor(accent),
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences)
                ) { field ->
                    Box {
                        if (value.isEmpty()) Text(s(R.string.d_add_a_description), fontSize = 16.sp, color = secondary)
                        field()
                    }
                }
            }
            if (draft.details && draft.photo != null) {
                ActionRow(s(R.string.d_remove_photo), Icons.Outlined.DeleteOutline, danger = true,
                    onClick = if (idle) ({ remove = true }) else null)
            }
            error?.let {
                Text(s(it), Modifier.padding(horizontal = 23.dp, vertical = 8.dp).semantics { liveRegion = LiveRegionMode.Polite },
                    color = colors.error, fontSize = 15.sp)
            }
        }
        LaunchedEffect(p) { if (draft.description != null) descriptionFocus.requestFocus() else focus.requestFocus() }
    }
    if (remove) Confirm(s(R.string.d_remove_photo_b7aa34dc), s(R.string.d_remove), { remove = false }, danger = true) {
        remove = false
        draft = draft.picture(null)
        discardPhoto()
    }
}
