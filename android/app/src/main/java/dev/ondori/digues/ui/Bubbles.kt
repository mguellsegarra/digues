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
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.*
import androidx.compose.ui.platform.*
import androidx.compose.ui.unit.*
import dev.ondori.digues.media.*
import kotlin.math.*

@Composable
internal fun bubbleColor(outgoing: Boolean, style: Appearance) = style.bubbleColor(dark, outgoing)

internal fun Appearance.bubbleColor(night: Boolean, mine: Boolean): Color {
    val custom = if (mine) outgoing else incoming
    return when {
        custom != null -> Color(custom)
        night && mine -> Color(0xFF7A396F)
        night -> Color(0xFF2C1E2B)
        mine -> Color(0xFFE1FFC7)
        else -> Color.White
    }
}

internal data class MessageStamp(val label: Color, val check: Color = label)

internal fun Appearance.stamp(mine: Boolean, fill: Color, text: Color): MessageStamp = when {
    mine && fill == Color(0xFFE1FFC7) -> MessageStamp(Color(0xCC008C09), Color(0xFF19C700))
    mine && fill == Color(0xFF7A396F) -> MessageStamp(Color(0xFFE2B8DC), Color(0xFFDF96D3))
    mine && text == Color.White -> MessageStamp(text.copy(if (fill == Color(0xFF8F45D0)) .50f else .65f), text)
    mine && !customMessageColors && accent != null -> MessageStamp(Color(blend(accent, 0, .15f)).copy(.8f), Color(accent))
    !mine && fill == Color(0xFF2C1E2B) -> MessageStamp(Color(0xFF9C8499))
    !mine && fill == Color.White -> MessageStamp(Color(0xFF77828C))
    !mine && fill == Color(0xFFF1F1F4) -> MessageStamp(Color(0x99525252))
    else -> MessageStamp(text.copy(.62f))
}

internal fun Appearance.messageBrush(outgoing: Boolean) =
    if (outgoing && messageColors.size > 1) Brush.linearGradient(messageColors.map(::Color)) else null

internal fun Appearance.contentColor(outgoing: Boolean, tint: Color): Color {
    val lightness = if (outgoing && messageColors.size > 1) {
        messageColors.map { Color(it).luminance() }.average().toFloat()
    } else tint.luminance()
    return if (lightness < .2f) Color.White else Color(0xFF151A1D)
}

internal fun Appearance.messageAction(outgoing: Boolean, background: Color, text: Color, author: Color? = null): Color {
    val lightText = text == Color.White
    val preferred = when {
        !outgoing && author != null -> author
        outgoing && background == Color(0xFFE1FFC7) -> Color(0xFF00A700)
        outgoing && background == Color(0xFF7A396F) -> Color(0xFFDF96D3)
        lightText && outgoing -> Color.White
        else -> Color(accent ?: diguesAccent(lightText))
    }
    val luminance = if (outgoing && messageColors.size > 1) {
        if (lightText) messageColors.maxOf { Color(it).luminance() } else messageColors.minOf { Color(it).luminance() }
    } else background.luminance()
    fun readable(candidate: Color): Boolean {
        val tone = candidate.luminance()
        return if (lightText) tone + .05f >= 4.5f * (luminance + .05f)
        else luminance + .05f >= 4.5f * (tone + .05f)
    }
    if (readable(preferred)) return preferred
    for (step in 1..7) {
        val adjusted = lerp(preferred, text, step / 8f)
        if (readable(adjusted)) return adjusted
    }
    return text
}

private val LocalMessageAction = compositionLocalOf { Color.Unspecified }
internal val messageAction: Color @Composable get() = LocalMessageAction.current.takeOrElse { accent }

@Composable
internal fun ChatMessage.preview(body: TextBody? = null): String {
    val known = body?.takeIf { it.raw == text }?.preview
    if (known != null && known.isNotBlank()) return known
    if (text.isNotBlank() && known == null) {
        val label = remember(text) {
            if (text.length <= 512) MessageMarkup.preview(text)
            else if (text.none { it in "*_`|[~" }) text.take(512) else null
        }
        if (label != null) return label
        val delayed by key(id, text) {
            produceState<String?>(null) { value = withContext(Dispatchers.Default) { MessageMarkup.preview(text) } }
        }
        delayed?.let { return it }
    }
    if (contactCard) return s(R.string.d_contact)
    return fileName?.takeIf { it.isNotBlank() } ?: s(when (viewType) {
        "Audio" -> R.string.d_audio
        "Voice" -> R.string.d_voice_message
        "Video" -> R.string.d_video
        "Image" -> R.string.d_photo
        "File" -> R.string.d_file
        "Sticker" -> R.string.d_sticker
        "Webxdc" -> R.string.d_app
        "Vcard" -> R.string.d_contact
        "Call" -> R.string.d_call
        "Gif" -> R.string.d_gif
        else -> if (hasLocation) R.string.d_location else R.string.d_message
    })
}

@Composable
internal fun SummaryStrip(
    title: String?, subtitle: String, modifier: Modifier = Modifier, tint: Color = accent,
    contentColor: Color = LocalContentColor.current, artwork: @Composable () -> Unit
) {
    Row(modifier.drawWithCache {
        val bar = 3.dp.toPx()
        onDrawBehind { drawRoundRect(tint, size = Size(bar, size.height), cornerRadius = CornerRadius(bar)) }
    }.padding(start = 9.dp, end = 5.dp, top = 1.dp, bottom = 1.dp), verticalAlignment = Alignment.CenterVertically) {
        artwork()
        Column {
            if (!title.isNullOrBlank()) Text(title, fontSize = 14.sp, lineHeight = 18.sp, color = tint,
                maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.SemiBold)
            Text(subtitle, fontSize = 14.sp, lineHeight = 18.sp, maxLines = 1, color = contentColor, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
internal fun ReplyPhoto(c: ChatController, message: ChatMessage) {
    if (message.visual && !message.needsDownload) {
        ReplyPhoto(c, message.id, message.file, message.viewType, accent)
    }
}

@Composable
private fun ReplyPhoto(c: ChatController, id: Long?, path: String?, type: String?, tint: Color) {
    if (path.isNullOrBlank() || id == null) return
    val known = c.media[id]?.takeIf { it.account == c.account && it.path == path }
    val file = known ?: key(c.account, id, path, type) {
        // A private reply, a pin or a restored draft can reference a photo outside the loaded window.
        produceState<MediaFile?>(null) {
            val result = optional { MediaCache.describe(c.account, path, type ?: "Image") }
            ensureActive()
            if (c.store.accountId == c.account) value = result
        }.value
    }
    Box(Modifier.size(32.dp).clip(RoundedCornerShape(4.dp)).background(tint.copy(.12f))) {
        if (file != null) MediaImage(file, Modifier.matchParentSize(), max = 120, crop = file.type != "Sticker",
            animate = false, label = s(if (file.video) R.string.d_video else if (file.type == "Sticker") R.string.d_sticker else R.string.d_photo))
    }
    Spacer(Modifier.width(6.dp))
}

@Composable
internal fun MessageRow(c: ChatController, group: MessageGroup, style: Appearance,
    entering: Insertion? = null, selection: State<Float>? = null) {
    val m = group.last
    val mine = m.isOutgoing
    val incomingGroup = !mine && (c.summary?.isGroup == true || c.info?.chatType == "Group")
    val width = viewportSize().width.coerceAtLeast(160.dp)
    val viewport = if (c.preview) minOf(400.dp, width - 24.dp) else width
    val maxWidth = minOf(560.dp, viewport - if (incomingGroup) 104.dp else 52.dp)
    val selectable = c.selected.isNotEmpty()
    val reactions = reactionChips(c, m)
    val animatedPack = c.store.options.profile(c.account).animatedEmoji
    val large = if (c.store.options.largeEmoji && m.viewType == "Text" && m.quote == null &&
        !m.isForwarded && m.file == null && reactions.isEmpty()) remember(m.text) { EmojiText.parse(m.text) } else null
    val emoji = if (large != null && animatedPack != null)
        c.store.stickers.index(c.account)?.animated(large.text, animatedPack) else null
    val visual = m.visual || large != null
    val sticker = large != null || m.viewType == "Sticker" && !m.needsDownload
    val mediaOnly = visual && (m.text.isBlank() || large != null) && reactions.isEmpty()
    val nav = LocalNav.current
    val sender = if (incomingGroup && m.fromId > 9 && !selectable && !c.preview)
        Modifier.clickable { nav.openSender(c, m, reply = false) } else Modifier
    val tint = bubbleColor(mine, style)
    val fill = remember(mine, style.messageColors) { style.messageBrush(mine) }
    val inkColor = remember(mine, style, tint) { style.contentColor(mine, tint) }
    val actionColor = remember(mine, style, tint) { style.messageAction(mine, tint, inkColor) }
    val shape = remember(mine, group.above, group.below, style.radius, mediaOnly) {
        BubbleShape(mine, group.above, group.below, style.radius, mediaOnly)
    }
    val edgePadding = with(LocalDensity.current) { ceil(5.dp.toPx()).toDp() }
    Box(Modifier.fillMaxWidth().padding(top = if (group.above) 1.dp else 4.dp, bottom = 1.dp)
        .swipeReply(!selectable && c.canCompose, mine, c.store.power.reduceMotion) {
            c.quote(group.messages.lastOrNull { it.text.isNotBlank() } ?: m)
        }.padding(horizontal = edgePadding)) {
        Row(Modifier.align(if (mine) Alignment.CenterEnd else Alignment.CenterStart)
            .selectionShift(selection, mine), verticalAlignment = Alignment.Bottom) {
            if (incomingGroup) {
                if (!group.below) Avatar(m.senderName, m.sender.color, m.sender.profileImage, 36.dp, modifier = sender)
                else Spacer(Modifier.width(36.dp))
                Spacer(Modifier.width(3.dp))
            }
            val frame = when {
                sticker && mediaOnly -> Modifier
                entering?.source != null -> Modifier.enterText(entering.source, entering, shape, tint, fill)
                else -> Modifier.drawWithCache {
                    val outline = shape.createOutline(size, layoutDirection, this)
                    val drop = .8.dp.toPx()
                    onDrawBehind {
                        withTransform({ translate(0f, drop) }) { drawOutline(outline, Color.Black.copy(.12f)) }
                        if (fill != null) drawOutline(outline, fill) else drawOutline(outline, tint)
                    }
                }.clip(shape)
            }
            val hPad = if (visual) 2.dp else 11.dp
            val vPad = if (visual) 2.dp else if (m.viewType == "Text") 8.dp else 6.dp
            val tiles = if (m.visual) mediaLayout(c, group, (maxWidth - hPad * 2 - 6.dp).value) else emptyList()
            val bubbleWidth = tiles.maxOfOrNull { it.right }?.let { it.dp + hPad * 2 + 6.dp } ?: maxWidth
            val stamp = remember(mine, style, tint) { style.stamp(mine, tint, inkColor) }
            val focus = c.focused?.takeIf { target -> group.messages.any { it.id == target.id } }
            BubbleContent(Modifier.widthIn(max = bubbleWidth).liftMessage(focus?.let { c.message(it.id) }).then(frame)
                .combinedClickable(interactionSource = null, indication = null,
                    onClick = { if (selectable) c.toggle(m.id) else if (m.viewType == "Call") c.store.calls.place(c.key, c.info, c.calls[m.id]?.hasVideo == true)
                    else c.focused = m },
                    onLongClick = { if (selectable) c.toggle(m.id) else c.focused = m },
                    onDoubleClick = { if (!selectable && c.canReact) c.react(m, "❤️") })
                .padding(start = hPad + (if (!mine) 6.dp else 0.dp), end = hPad + (if (mine) 6.dp else 0.dp),
                    top = vPad, bottom = when {
                        mediaOnly -> 2.dp
                        m.viewType == "Text" -> 5.667.dp
                        m.viewType == "Voice" -> 3.dp
                        else -> 5.dp
                    }),
                c, m, inkColor, stamp, actionColor, visual, reactions) {
                if (incomingGroup && !group.above) Text(m.senderName, modifier = sender, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                    color = senderColor(m.sender.color), maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (m.isForwarded) Text(s(R.string.d_forwarded_message), fontSize = 14.sp, color = actionColor)
                group.first.quote?.let { quote ->
                    val quoteColor = if (!mine && quote.authorDisplayColor != null) {
                        val sender = senderColor(quote.authorDisplayColor)
                        remember(style, tint, sender) { style.messageAction(false, tint, inkColor, sender) }
                    } else actionColor
                    SummaryStrip(if (quote.kind == "JustText") null else quote.overrideSenderName ?: quote.authorDisplayName,
                        c.bodies[group.first.id]?.quotePreview.orEmpty(),
                        Modifier.clip(RoundedCornerShape(5.dp)).background(quoteColor.copy(.08f))
                            .clickable(enabled = quote.messageId != null && !selectable && !c.preview) {
                                quote.messageId?.let { nav.followQuote(c, it, quote.chatId) }
                            }.padding(4.dp), tint = quoteColor, contentColor = inkColor) {
                        ReplyPhoto(c, quote.messageId, quote.image, quote.viewType, quoteColor)
                    }
                }
                val file = c.media[m.id]
                val app = c.apps[m.id]
                val inlineStamp = (m.text.isEmpty() || m.liveStart) && (!m.needsDownload || m.transferable) && reactions.isEmpty() &&
                    (app?.poll != null || m.place || (m.viewType == "File" && m.id !in c.cards) || file != null && (m.viewType == "Voice" || m.viewType == "Audio"))
                when {
                    m.viewType == "Call" -> CallBubble(c, m, inkColor)
                    m.place && !m.needsDownload -> LocationBubble(c, m, inlineStamp, inkColor)
                    app?.poll != null -> PollBubble(c, app, inkColor, m, inlineStamp)
                    m.id in c.store.options.profile(c.account).pendingPolls -> TextButton(
                        onClick = { c.poll(m.id, "create") }, enabled = m.id !in c.voting) {
                        Text(s(R.string.d_try_again))
                    }
                    emoji != null -> Box(Modifier.size(152.dp)) {
                        MediaImage(emoji, Modifier.fillMaxSize(), crop = false, label = m.text)
                        if (mediaOnly) MessageTime(m, Modifier.align(Alignment.BottomEnd)
                            .background(Color.Black.copy(.46f), CircleShape).padding(horizontal = 7.dp, vertical = 2.dp), true)
                    }
                    large != null -> {
                        Text(large.text, fontSize = large.size.sp, maxLines = 1)
                        MessageTime(m, Modifier.align(Alignment.End).background(Color.Black.copy(.38f), CircleShape)
                            .padding(horizontal = 7.dp, vertical = 2.dp), true)
                    }
                    visual -> MediaTiles(c, group, tiles, mediaOnly)
                    m.transferable -> FileBubble(c, m, null, inlineStamp, stamp, maxWidth, style)
                    m.viewType == "Webxdc" && (StickerFiles.pack(m.fileName) || StickerFiles.catalog(m.fileName)) ->
                        StickerArchiveBubble(c, m, inkColor)
                    app != null -> WebxdcBubble(c, m, app, inkColor)
                    m.id in c.cards -> ContactBubble(c, m, c.cards.getValue(m.id), style.radius)
                    (m.viewType == "Voice" || m.viewType == "Audio") && file != null -> AudioBubble(c, m, file, inlineStamp, group.above, style, stamp)
                    m.file != null && !m.needsDownload -> FileBubble(c, m, file, inlineStamp, stamp, maxWidth, style)
                    m.viewType != "Text" || m.hasLocation -> Text(m.preview(c.bodies[m.id]), fontSize = 16.sp, color = actionColor)
                }
                if (m.viewType != "Call" && m.text.isNotBlank() && !m.liveStart && large == null) {
                    if (visual) Box(Modifier.padding(horizontal = 8.dp, vertical = 2.dp)) {
                        RichMessage(c, m, inkColor, reactions.isEmpty(), stretch = true)
                    } else {
                        val preview = receivedPreview(c, m)
                        RichMessage(c, m, inkColor, reactions.isEmpty() && preview == null)
                        if (preview != null) {
                            ReceivedLink(preview, inkColor)
                            if (reactions.isEmpty()) MessageTime(m, Modifier.align(Alignment.End))
                        }
                    }
                }
                else if (m.viewType != "Call" && reactions.isEmpty() && !mediaOnly && !inlineStamp) MessageTime(m, Modifier.align(Alignment.End))
            }
        }
        if (selection != null) MessageSelection(c, group, selection)
    }
}

@Composable
private fun senderColor(hex: String): Color {
    val color = hex.removePrefix("#").toLongOrNull(16)?.let { Color((it or 0xff000000).toInt()) } ?: accent
    return when {
        dark && color.luminance() < .35f -> lerp(color, Color.White, .42f)
        !dark && color.luminance() > .35f -> lerp(color, Color.Black, .36f)
        else -> color
    }
}

internal val messageTimeSize: TextUnit @Composable get() = with(LocalDensity.current) { ceil(12.sp.toPx()).toSp() }

@Composable
internal fun MessageTime(m: ChatMessage, modifier: Modifier = Modifier, overMedia: Boolean = false) {
    val stamp = LocalStamp.current
    val tint = if (overMedia) Color.White else stamp?.label ?: secondary
    val locale = appLocale()
    val time = remember(locale, m.timestamp) { DisplayTime.time(m.timestamp, locale) }
    val transition = LocalArrival.current?.current
    val timeModifier = if (transition?.source?.key?.messageId == m.id)
        modifier.graphicsLayer { alpha = transition.frame.alpha } else modifier
    val failure = if (m.state == 24) LocalFailedMessage.current else null
    val action = if (failure != null) Modifier.clickable(onClickLabel = s(R.string.d_message_info)) {
        failure.details = Inspection(m)
    } else Modifier
    Row(timeModifier.then(action), verticalAlignment = Alignment.CenterVertically) {
        if (m.isPinned) Icon(Icons.Outlined.PushPin, null, Modifier.padding(end = 3.dp).size(12.dp), tint)
        if (m.isEdited) Text(s(R.string.d_edited), Modifier.padding(end = 3.dp), color = tint, fontSize = messageTimeSize,
            letterSpacing = 0.sp, lineHeight = 14.sp)
        TimeAndDelivery(time, tint, if (overMedia) tint else stamp?.check ?: tint, m.state.takeIf { m.isOutgoing }, overMedia)
    }
}

@Composable
internal fun TimeAndDelivery(time: String, tint: Color, check: Color, state: Int?, media: Boolean = false) {
    Text(time, color = tint, fontSize = messageTimeSize, letterSpacing = 0.sp, lineHeight = 14.sp)
    if (state != null) Delivery(state, check, inBubble = true, media = media)
}

private val LocalFailedMessage = staticCompositionLocalOf<ChatController?> { null }
private val LocalStamp = compositionLocalOf<MessageStamp?> { null }

@Composable
private fun BubbleContent(modifier: Modifier, c: ChatController, message: ChatMessage, text: Color, stamp: MessageStamp,
                          action: Color, visual: Boolean, reactions: ReactionChips, content: @Composable ColumnScope.() -> Unit) {
    val spacing = Arrangement.spacedBy(3.dp)
    CompositionLocalProvider(LocalStamp provides stamp, LocalMessageAction provides action, LocalContentColor provides text,
        LocalFailedMessage provides c.takeIf { message.state == 24 && !c.preview && c.selected.isEmpty() }) {
        if (reactions.isEmpty()) Column(modifier, verticalArrangement = spacing, content = content)
        else Layout(modifier = modifier, content = {
            Column(verticalArrangement = spacing, content = content)
            Row(if (visual) Modifier.padding(horizontal = 8.dp) else Modifier, verticalAlignment = Alignment.Bottom,
                horizontalArrangement = Arrangement.SpaceBetween) {
                ReactionBar(c, message, reactions, Modifier.weight(1f, fill = false).padding(end = 7.dp))
                MessageTime(message)
            }
        }) { children, constraints ->
            val body = children[0].measure(constraints)
            val foot = children[1].measure(constraints.copy(minWidth = body.width))
            val y = body.height + 3.dp.roundToPx()
            layout(foot.width, y + foot.height) {
                body.placeRelative(0, 0)
                foot.placeRelative(0, y)
            }
        }
    }
}
