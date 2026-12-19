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
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.OutputTransformation
import androidx.compose.foundation.text.contextmenu.builder.item
import androidx.compose.foundation.text.contextmenu.modifier.appendTextContextMenuComponents
import androidx.compose.ui.input.key.*
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.input.*
import androidx.compose.ui.text.style.TextDecoration

private val formattingTools = listOf(
    Triple(FormatAction.Quote, R.string.d_quote, Icons.Outlined.FormatQuote),
    Triple(FormatAction.Spoiler, R.string.d_spoiler, Icons.Outlined.VisibilityOff),
    Triple(FormatAction.Bold, R.string.d_bold, Icons.Outlined.FormatBold),
    Triple(FormatAction.Italic, R.string.d_italic, Icons.Outlined.FormatItalic),
    Triple(FormatAction.Monospace, R.string.d_monospace, Icons.Outlined.Terminal),
    Triple(FormatAction.Link, R.string.d_link, Icons.Outlined.Link),
    Triple(FormatAction.Strike, R.string.d_strikethrough, Icons.Outlined.StrikethroughS),
    Triple(FormatAction.Code, R.string.d_code, Icons.Outlined.Code)
)

@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun Modifier.composerFormat(c: ChatController): Modifier {
    var selection by remember(c) { mutableStateOf<TextFieldValue?>(null) }
    var link by remember(c) { mutableStateOf(false) }
    val title = s(R.string.d_format)

    fun ready(value: TextFieldValue) = !value.selection.collapsed && value.composition == null && !c.sending
    fun finish() { selection = null; link = false }
    fun apply(value: TextFieldValue, action: FormatAction) {
        if (value.text != c.input.text || c.sending) {
            finish()
            return
        }
        if (action == FormatAction.Link) {
            selection = value
            link = true
        } else {
            ComposerMarkup.apply(value, action)?.let(c::format)
            finish()
        }
    }

    selection?.let { selected ->
        if (link) {
            var url by remember { mutableStateOf("") }
            val proposed = remember(selected, url, c.store.options.linkCleaner, c.store.filters) {
                val target = if (c.store.options.linkCleaner) PastedLinkCleaner.clean(url, c.store.filters) else url
                ComposerMarkup.apply(selected, FormatAction.Link, target)
            }
            AlertDialog(onDismissRequest = ::finish, title = { Text(s(R.string.d_add_link)) }, text = {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(selected.getSelectedText().text, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    OutlinedTextField(url, { url = it }, Modifier.fillMaxWidth(), singleLine = true,
                        label = { Text(s(R.string.d_link)) },
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false))
                }
            }, dismissButton = { TextButton(onClick = ::finish) { Text(s(R.string.d_cancel)) } },
                confirmButton = {
                    TextButton(onClick = {
                        if (selected.text == c.input.text) proposed?.let(c::format)
                        finish()
                    }, enabled = proposed != null) { Text(s(R.string.d_add)) }
                })
        } else Sheet(::finish) {
            Column(Modifier.fillMaxWidth().heightIn(max = viewportSize().height * .72f).verticalScroll(rememberScrollState())) {
                SectionTitle(title)
                for ((action, label, icon) in formattingTools) {
                    val enabled = remember(selected, action) {
                        if (action == FormatAction.Link) ComposerMarkup.canLink(selected)
                        else ComposerMarkup.apply(selected, action) != null
                    }
                    ActionRow(s(label), icon, onClick = if (enabled) ({ apply(selected, action) }) else null)
                }
            }
        }
    }

    return appendTextContextMenuComponents {
        if (ready(c.input)) {
            separator()
            item(FormatAction::class, title) {
                val target = c.input
                close()
                if (ready(target)) selection = target
            }
        }
    }.onPreviewKeyEvent { event ->
        if (event.type != KeyEventType.KeyDown || !event.isCtrlPressed || !ready(c.input)) return@onPreviewKeyEvent false
        val action = when (event.key) {
            Key.B -> FormatAction.Bold
            Key.I -> FormatAction.Italic
            Key.K -> FormatAction.Link
            Key.E -> FormatAction.Monospace
            Key.X -> if (event.isShiftPressed) FormatAction.Strike else null
            else -> null
        } ?: return@onPreviewKeyEvent false
        apply(c.input, action)
        true
    }.semantics {
        if (ready(c.input)) customActions = listOf(CustomAccessibilityAction(title) {
            if (!ready(c.input)) false else { selection = c.input; true }
        })
    }
}

@Composable
internal fun composerStyles(c: ChatController): OutputTransformation? {
    val tint = accent
    val textColor = ink
    val roster = c.roster
    if (c.editor.composition != null) return null
    return remember(tint, textColor, roster) {
        OutputTransformation {
            if (length !in 1..16_000) return@OutputTransformation
            val text = asCharSequence().toString()
            for ((start, end, mark) in MessageMarkup.sourceStyles(text)) {
                if (end <= start) continue
                val style = when (mark) {
                    Mark.H1, Mark.H2, Mark.H3, Mark.Bold -> SpanStyle(fontWeight = FontWeight.Bold)
                    Mark.Italic -> SpanStyle(fontStyle = FontStyle.Italic)
                    Mark.Code -> SpanStyle(fontFamily = FontFamily.Monospace)
                    Mark.Strike -> SpanStyle(textDecoration = TextDecoration.LineThrough)
                    Mark.Spoiler -> SpanStyle(background = textColor.copy(.15f))
                    null -> SpanStyle(color = textColor.copy(.4f))
                }
                addStyle(style, start, end)
            }
            val accentText = SpanStyle(color = tint)
            InlineQuery.parse(text)?.let { addStyle(accentText, 0, it.kind.length + 1) }
            for (mention in roster.spans(text)) addStyle(accentText, mention.start, mention.end)
        }
    }
}
