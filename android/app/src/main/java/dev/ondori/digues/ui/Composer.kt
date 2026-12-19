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
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.content.*
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.automirrored.outlined.*
import androidx.compose.ui.focus.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.TextFieldValue
import kotlinx.coroutines.flow.first

@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun Composer(c: ChatController) {
    val panel = rememberKeyboardPanel(c)
    val emoji = panel.open
    var page by rememberSaveable(c.key.accountId, c.key.chatId) {
        mutableIntStateOf(c.store.options.profile(c.account).composerPage.coerceIn(0, 2))
    }
    val focus = remember { FocusRequester() }
    val focusManager = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    var editorFocused by remember(c) { mutableStateOf(false) }
    LaunchedEffect(panel, emoji) {
        if (emoji) {
            // Dropping the connection while Gboard is visible makes it switch layouts mid-animation.
            snapshotFlow { panel.inset() }.first { it == 0 }
            if (editorFocused && panel.open) {
                val before = c.input
                focusManager.clearFocus()
                // Losing field focus collapses the replacement range even though editing continues here.
                if (!before.selection.collapsed && before.text == c.input.text) {
                    c.editor.edit { selection = before.selection }
                }
            }
        }
    }
    val recording = rememberRecording(c)
    val arrivals = LocalArrival.current
    LaunchedEffect(recording.active) { if (recording.active) panel.hide() }
    val edit = c.editing
    val reference = edit ?: c.reply
    val hasContent = c.input.text.isNotBlank() || c.attachments.isNotEmpty()
    val receiving = remember(c) {
        ReceiveContentListener { content ->
            val received = mutableListOf<Uri>()
            val other = content.consume { item ->
                val uri = item.uri
                if (uri != null && uri.scheme == "content" && c.editing == null && !c.sending && c.attaching == null) {
                    received.add(uri)
                    true
                } else false
            }
            if (received.isNotEmpty()) c.showAttachments(received)
            c.receivePaste(other?.clipEntry?.clipData)
            other
        }
    }
    BackHandler(emoji) { panel.hide() }
    Column(Modifier.fillMaxWidth().navigationBarsPadding()) {
        GlassPanel(Modifier.fillMaxWidth().padding(horizontal = 7.dp).padding(top = 5.dp, bottom = 9.dp),
            radius = 22.dp, clip = false) {
        Column(Modifier.fillMaxWidth()) {
        if (!recording.active) {
            Suggestions(c)
            if (!emoji) StickerSuggestions(c)
        }
        ComposerLink(c)
        ReplyPanel(c, reference, edit != null) {
            panel.hide(toKeyboard = true)
            focus.requestFocus()
            keyboard?.show()
        }
        if (c.attachments.isNotEmpty()) Row(Modifier.horizontalScroll(rememberScrollState()).padding(start = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            c.attachments.forEachIndexed { index, attachment ->
                InputChip(selected = true, enabled = !c.sending, onClick = {
                    c.removeAttachment(index)
                }, label = { Text(attachment.filename.orEmpty(), Modifier.widthIn(max = 160.dp), maxLines = 1, overflow = TextOverflow.Ellipsis) },
                    trailingIcon = { Icon(Icons.Outlined.Close, s(R.string.d_delete), Modifier.size(18.dp)) })
            }
        }
        Row(Modifier.fillMaxWidth().heightIn(min = 44.dp),
            verticalAlignment = Alignment.Bottom) {
            if (recording.active) RecordingPanel(recording, Modifier.weight(1f)) else {
            val keyPage = if (edit != null || hasContent) 0 else page
            EmojiKey(emoji, keyPage) {
                if (!emoji) {
                    page = keyPage
                    panel.show()
                    keyboard?.hide()
                } else {
                    panel.hide(toKeyboard = true)
                    focus.requestFocus()
                    keyboard?.show()
                }
            }
            BasicTextField(state = c.editor, inputTransformation = c.userEdits,
                outputTransformation = composerStyles(c),
                modifier = Modifier.weight(1f).composerFormat(c).contentReceiver(receiving).padding(start = 1.dp, top = 10.5.dp, bottom = 10.5.dp).focusRequester(focus)
                    .onFocusChanged {
                        editorFocused = it.isFocused
                        if (editorFocused) panel.hide(toKeyboard = true)
                    }
                    .onGloballyPositioned { arrivals?.field(it) },
                onTextLayout = { layout -> layout()?.let { arrivals?.layout = it } },
                textStyle = TextStyle(fontSize = 18.sp, lineHeight = 23.sp, letterSpacing = 0.sp, color = ink),
                cursorBrush = SolidColor(accent), keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                lineLimits = TextFieldLineLimits.MultiLine(maxHeightInLines = 6), decorator = { input ->
                    Box(contentAlignment = Alignment.CenterStart) {
                        if (c.input.text.isEmpty()) Text(s(R.string.d_message), color = secondary, fontSize = 18.sp, lineHeight = 23.sp, letterSpacing = 0.sp)
                        input()
                    }
                })
            if (edit == null) PaperclipKey(!c.sending) {
                panel.hide()
                keyboard?.hide()
                focusManager.clearFocus()
                c.showAttachments()
            }
            }
            if (edit == null && c.attachments.isEmpty() && InlineQuery.parse(c.input.text) != null) {
                Tool(Icons.Outlined.Cancel, R.string.d_clear, tint = secondary, enabled = !c.sending) { c.setText("") }
            } else RecordControl(c, recording, hasContent)
        }
        }
        }
        KeyboardPanelHost(panel) {
            StickerPanel(c, panel, page, { next ->
                page = next
                if (panel.open && c.store.options.profile(c.account).composerPage != next)
                    c.store.updateProfile(c.account) { it.copy(composerPage = next) }
            }) { text ->
                val field = c.input
                val range = field.selection
                val changed = field.text.replaceRange(range.min, range.max, text)
                c.change(TextFieldValue(changed, TextRange(range.min + text.length)))
                c.store.updateProfile(c.account) {
                    it.noteEmoji(text)
                }
            }
        }
    }
}
