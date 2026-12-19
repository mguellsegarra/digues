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
import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.text.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.style.*
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.em
import dev.ondori.digues.domain.MessageBlock.*
import dev.ondori.digues.domain.CodeHighlighter.Kind
import kotlin.math.ceil

internal fun openExternal(store: AppStore, activity: Activity?, url: String) {
    if (!MessageLinks.isAllowedExternal(url)) {
        store.error = R.string.d_can_t_open_link
        return
    }
    val host = activity ?: store.app
    store.action(R.string.d_can_t_open_link) {
        val uri = Uri.parse(url)
        val http = MessageLinks.isWeb(url)
        if (http && activity != null) {
            activity.browser(url, store.options.inAppBrowser, store.options.appLinks)
        } else {
            val intent = Intent(if (uri.scheme == "tel") Intent.ACTION_DIAL else Intent.ACTION_VIEW, uri)
            if (activity == null) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            host.startActivity(intent)
        }
    }
}

@Composable
internal fun RichMessage(c: ChatController, m: ChatMessage, color: Color, stamp: Boolean, stretch: Boolean = false) {
    val body = c.bodies[m.id] ?: return
    MessageFont(c.store.options.messageSize) {
        MessageContent(c, m, body, color, stamp, stretch)
    }
}

@Composable
internal fun MediaCaption(message: ChatMessage, body: TextBody) {
    val store = LocalStore.current
    val dust = rememberSpoilers(store.foreground, !store.power.reduceMotion)
    CompositionLocalProvider(LocalSpoilers provides dust) {
        MessageFont(store.options.messageSize) {
            MessageContent(null, message, body, Color.White, stamp = false, stretch = false)
        }
    }
}

@Composable
private fun MessageContent(
    c: ChatController?, m: ChatMessage, body: TextBody, color: Color, stamp: Boolean, stretch: Boolean
) {
    val store = LocalStore.current
    var expanded by remember(m.id, m.text) { mutableStateOf(false) }
    var hide by remember(m.id, m.text) { mutableStateOf(true) }
    var prompt by remember(m.id) { mutableStateOf<String?>(null) }
    var invite by remember(m.id) { mutableStateOf<String?>(null) }
    val activity = LocalActivity.current
    val search = if (c != null && m.id in c.searchMatches) c.search else ""
    val isCompact = body.compact != null && !expanded && search.isEmpty()
    val content = if (isCompact) body.compact ?: body.formatted else body.formatted
    val activate: (String, Boolean) -> Unit = remember(activity, store, m.id, m.text) {
        { url, hidden ->
            val link = DeepLink.parse(url)
            when {
                hidden -> prompt = url
                link is DeepLink.Qr -> invite = link.code
                else -> openExternal(store, activity, url)
            }
        }
    }
    val night = color.luminance() > .5f
    val tint = if (c == null) Color(0xffffb7ee) else messageAction
    val bots = c?.members?.any { it.isBot } == true
    val format = remember(tint, color, search, hide, activate, c, c?.roster, bots) {
        MarkupStyle(tint, color, search, hide, { hide = false }, activate, c?.roster ?: MentionRoster(), bots,
            { c?.contact = it }, { value -> c?.bot(value, true) })
    }
    val flowing = remember(content) { content.blocks.all { it is MessageBlock.Paragraph || it is ListBlock } }
    if (flowing && !isCompact) {
        val rich = remember(content, format) {
            buildAnnotatedString {
                var separate = false
                for (block in content.blocks) {
                    if (length > 0) append(if (separate || block is ListBlock && block.spaceBefore) "\n\n" else "\n")
                    separate = block is ListBlock && block.spaceAfter
                    if (block is MessageBlock.Paragraph) append(format.annotated(block.content))
                    if (block is ListBlock) for ((index, item) in block.items.withIndex()) {
                        if (index != 0) append('\n')
                        if (item.level > 0) append("\u2003".repeat(item.level))
                        withStyle(SpanStyle(color = tint)) { append(item.marker); append(" ") }
                        append(format.annotated(item.content))
                    }
                }
            }
        }
        if (stamp) TimedParagraph(m, rich, color, stretch)
        else SpoilerText(rich, messageStyle, color)
    } else {
        Column(horizontalAlignment = Alignment.Start, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            for (block in content.blocks) when (block) {
                is MessageBlock.Paragraph -> StyledText(block.content, format)
                is Quote -> Row(Modifier.height(IntrinsicSize.Min).clip(RoundedCornerShape(6.dp)).background(tint.copy(.10f))) {
                    Spacer(Modifier.width(3.dp).fillMaxHeight().background(tint))
                    StyledText(block.content, format, Modifier.padding(horizontal = 8.dp, vertical = 5.dp))
                }
                is Code -> HighlightedCode(block, color, tint, night, search)
                Divider -> HorizontalDivider(Modifier.padding(vertical = 3.dp).width(212.dp), color = color.copy(.35f))
                is ListBlock -> Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    for (item in block.items) Row(Modifier.padding(start = (item.level * 14).dp)) {
                        Text(item.marker, Modifier.widthIn(min = 19.dp).padding(end = 4.dp),
                            color = tint, fontSize = messageStyle.fontSize, lineHeight = LocalMessageType.current.size(21))
                        StyledText(item.content, format)
                    }
                }
                is Table -> MarkdownTable(block, format, enabled = c == null || !c.preview && c.selected.isEmpty(),
                    hold = c?.let { { it.focused = m } })
            }
            if (isCompact) Text(s(R.string.d_expand), Modifier.clickable { expanded = true }.padding(4.dp), color = tint,
                fontSize = 15.sp, fontWeight = FontWeight.Medium)
            if (stamp) MessageTime(m, Modifier.align(Alignment.End))
        }
    }
    prompt?.let { url -> Confirm(s(R.string.d_open_link_e92aef10), s(R.string.d_open), { prompt = null }, url) {
        activate(url, false)
    } }
    invite?.let { value -> JoinPrompt(value) { invite = null } }
}

internal data class MarkupStyle(
    val link: Color, val text: Color, val search: String, val hide: Boolean,
    val reveal: () -> Unit, val open: (String, Boolean) -> Unit,
    val roster: MentionRoster, val bots: Boolean, val mention: (ContactInfo) -> Unit, val command: (String) -> Unit
) {
    private val navigationStyle = TextLinkStyles(style = SpanStyle(color = link, textDecoration = TextDecoration.None))
    private val revealStyle = TextLinkStyles(style = SpanStyle(color = text, textDecoration = TextDecoration.None))

    fun annotated(content: InlineText) = buildAnnotatedString {
        val skipRanges = mutableListOf<IntRange>()
        for (run in content.runs) {
            val from = length
            val marks = run.styles
            val hidden = hide && Mark.Spoiler in marks
            val code = Mark.Code in marks
            val heading = when {
                Mark.H1 in marks -> 1.33f
                Mark.H2 in marks -> 1.2f
                Mark.H3 in marks -> 1.09f
                else -> 1f
            }
            val style = SpanStyle(
                color = if (run.link != null && !hidden) link else text,
                fontWeight = if (Mark.Bold in marks || heading > 1) FontWeight.Bold else null,
                fontSize = (if (code) .92f else heading).em,
                fontFamily = if (code) FontFamily.Monospace else null,
                fontStyle = if (Mark.Italic in marks) FontStyle.Italic else null,
                textDecoration = if (Mark.Strike in marks) TextDecoration.LineThrough else null,
                background = if (code) text.copy(.10f) else Color.Unspecified
            )
            withStyle(style) {
                when {
                    hidden -> withLink(LinkAnnotation.Clickable("reveal", styles = revealStyle, linkInteractionListener = { reveal() })) {
                        append(run.text)
                    }
                    run.link != null -> withLink(LinkAnnotation.Clickable(run.link, styles = navigationStyle, linkInteractionListener = {
                        open(run.link, run.hidesUrl)
                    })) { append(run.text) }
                    else -> append(run.text)
                }
            }
            if (Mark.Spoiler in marks && from < length) {
                addStringAnnotation(spoilerTag, if (hidden) "hidden" else "shown", from, length)
            }
            if (Mark.Spoiler in marks || code || run.link != null) skipRanges += from until length
        }
        fun interactive(from: Int, end: Int) = skipRanges.none { from <= it.last && end > it.first }
        if (roster.members.isNotEmpty() || bots) {
            val value = toAnnotatedString().text
            for (hit in roster.spans(value)) {
                if (!interactive(hit.start, hit.end)) continue
                addStyle(SpanStyle(color = link, fontWeight = FontWeight.SemiBold), hit.start, hit.end)
                addLink(LinkAnnotation.Clickable("mention", styles = navigationStyle, linkInteractionListener = { mention(hit.contact) }), hit.start, hit.end)
                skipRanges += hit.start until hit.end
            }
            if (bots) for ((range, token) in BotCommands.spans(value)) {
                if (!interactive(range.first, range.last + 1)) continue
                addStyle(SpanStyle(color = link), range.first, range.last + 1)
                addLink(LinkAnnotation.Clickable("command", styles = navigationStyle, linkInteractionListener = { command(token) }), range.first, range.last + 1)
            }
        }
        highlightSearch(search)
    }
}

private fun AnnotatedString.Builder.highlightSearch(search: String) {
    if (search.isEmpty()) return
    val value = toAnnotatedString()
    val hidden = value.getStringAnnotations(spoilerTag, 0, value.length).filter { it.item == "hidden" }
    for (hit in SearchText.ranges(value.text, search)) {
        if (hidden.any { it.start <= hit.last && it.end > hit.first }) continue
        addStyle(SpanStyle(color = Color(0xff352300), background = Color(0xffffd66b)), hit.first, hit.last + 1)
    }
}

@Composable
private fun StyledText(value: InlineText, style: MarkupStyle, modifier: Modifier = Modifier) {
    val annotated = remember(value, style) { style.annotated(value) }
    SpoilerText(annotated, messageStyle, style.text, modifier)
}

private class ParagraphBounds {
    var last = 0
    var right = 0

    fun update(result: TextLayoutResult) {
        last = 0
        right = 0
        val text = result.layoutInput.text.text
        var space = 0f
        for (line in 0 until result.lineCount) {
            val end = result.getLineEnd(line)
            val boundary = if (line + 1 < result.lineCount && text.getOrNull(end - 1) == ' ')
                end - result.getLineEnd(line, visibleEnd = true) else 0
            if (boundary > 0 && space == 0f) {
                val index = text.indexOf(' ')
                space = if (index >= 0) result.getBoundingBox(index).width else 0f
            }
            // The visual line extent drops spaces at soft wraps. Bubble measurement includes them.
            last = ceil(result.getLineRight(line) + boundary * space).toInt()
            right = maxOf(right, last)
        }
    }
}

@Composable
internal fun TimedParagraph(m: ChatMessage, rich: AnnotatedString, color: Color, stretch: Boolean) {
    StampedText(rich, color, stretch) { MessageTime(m) }
}

@Composable
internal fun StampedText(rich: AnnotatedString, color: Color, stretch: Boolean = false, stamp: @Composable () -> Unit) {
    val paragraph = remember { ParagraphBounds() }
    Layout(content = {
        SpoilerText(rich, messageStyle, color, onLayout = paragraph::update)
        stamp()
    }) { parts, bounds ->
        val text = parts[0].measure(bounds.copy(minWidth = 0, minHeight = 0))
        val time = parts[1].measure(bounds.copy(minWidth = 0, minHeight = 0))
        val rendered = paragraph.right.takeIf { it > 0 }?.coerceAtMost(text.width) ?: text.width
        val needed = paragraph.last + 8.dp.roundToPx() + time.width
        val inline = needed <= bounds.maxWidth
        val width = if (stretch && bounds.hasBoundedWidth) bounds.maxWidth else maxOf(rendered, if (inline) needed else time.width)
        val height = if (inline) maxOf(text.height, time.height) else text.height + time.height
        layout(width, height) {
            text.place(0, 0)
            time.place(width - time.width, height - time.height + if (inline) 2.333.dp.roundToPx() else 0)
        }
    }
}

@Composable
private fun HighlightedCode(block: Code, color: Color, tint: Color, night: Boolean, search: String) {
    val context = LocalContext.current
    val syntax = remember(block, night, search) {
        buildAnnotatedString {
            append(block.text)
            if (block.highlight) for (token in CodeHighlighter.tokens(block.text, block.language)) {
                val shade = when (token.kind) {
                    Kind.Keyword -> if (night) 0xFFFFA3D8 else 0xFF9D2981
                    Kind.Type, Kind.Function -> if (night) 0xFF9AD1FF else 0xFF155C9C
                    Kind.Literal, Kind.Insert -> if (night) 0xFF8AEBB6 else 0xFF127343
                    Kind.Number, Kind.Constant -> if (night) 0xFFFFCE85 else 0xFF9D4F16
                    Kind.Comment -> if (night) 0xFFAFBAC5 else 0xFF687076
                    Kind.Delete -> if (night) 0xFFFF938F else 0xFFB32C31
                }
                addStyle(SpanStyle(color = Color(shade)), token.start, token.end)
            }
            highlightSearch(search)
        }
    }
    Column(Modifier.widthIn(min = 160.dp).clip(RoundedCornerShape(10.dp)).background(color.copy(.065f)).padding(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(block.language ?: s(R.string.d_source_code), Modifier.weight(1f, fill = false), color = tint,
                fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Spacer(Modifier.width(12.dp))
            Tool(Icons.Outlined.ContentCopy, R.string.d_copy_code, Modifier.size(30.dp), tint = tint) {
                context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText(null, block.text))
            }
        }
        Text(syntax, Modifier.horizontalScroll(rememberScrollState()).padding(vertical = 3.dp),
            color = color, fontSize = LocalMessageType.current.size(14), lineHeight = LocalMessageType.current.size(19),
            fontFamily = FontFamily.Monospace, softWrap = false)
    }
}

