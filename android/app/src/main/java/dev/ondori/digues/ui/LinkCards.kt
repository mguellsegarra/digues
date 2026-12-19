package dev.ondori.digues.ui

import androidx.compose.animation.*
import androidx.compose.animation.core.tween
import androidx.compose.foundation.*
import kotlinx.coroutines.flow.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import dev.ondori.digues.R
import androidx.activity.compose.LocalActivity

@Composable
internal fun ComposerLink(c: ChatController) {
    val store = c.store
    val enabled = store.options.sendPreviews && !store.options.offline && c.editing == null && c.attachments.isEmpty()
    val active = enabled && store.foreground && store.accountId == c.account
    LaunchedEffect(c, enabled, active) {
        if (!enabled) c.composerPreview = null
        if (!active) return@LaunchedEffect
        snapshotFlow { c.input.text }.map { text ->
            withContext(Dispatchers.Default) { text.composerLink() }
        }.distinctUntilChanged().collectLatest { link ->
            if (link != c.omittedLink) c.omittedLink = null
            if (link == null || link == c.omittedLink) {
                c.composerPreview = null
                return@collectLatest
            }
            val hit = optional { store.previews.fetch(c.account, link, cachedOnly = true) }
            val loaded = hit ?: run {
                delay(600)
                if (link == c.omittedLink) return@collectLatest
                c.composerPreview = ComposerPreview(link)
                optional { store.previews.fetch(c.account, link) }
            }
            ensureActive()
            if (link == c.omittedLink || store.accountId != c.account) return@collectLatest
            c.composerPreview = if (loaded?.imagePath == null) null else ComposerPreview(link, loaded)
        }
    }

    val preview = c.composerPreview.takeIf { enabled && c.reply == null }
    var previous by remember(c) { mutableStateOf(preview) }
    if (preview != null) SideEffect { previous = preview }
    val motion = !store.power.reduceMotion
    AnimatedVisibility(preview != null,
        enter = if (motion) expandVertically(tween(250, easing = MessageEase), Alignment.Top) else EnterTransition.None,
        exit = if (motion) shrinkVertically(tween(250, easing = MessageEase), Alignment.Top) else ExitTransition.None) {
        val shown = preview ?: previous ?: return@AnimatedVisibility
        val card = shown.card
        val site = card?.site ?: uriHost(shown.url)
        val label = card?.title?.takeUnless { it == site } ?: card?.description ?: card?.title ?: shown.url
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(52.dp, 46.dp), contentAlignment = Alignment.Center) {
                if (card?.image != null) {
                    MediaImage(card.image, Modifier.size(36.dp).clip(RoundedCornerShape(6.dp)), max = 160, animate = false)
                } else CircularProgressIndicator(Modifier.size(21.dp), strokeWidth = 2.dp)
            }
            Column(Modifier.weight(1f).padding(vertical = 6.dp)) {
                Text(site, fontSize = 14.sp, lineHeight = 18.sp, letterSpacing = 0.sp, fontWeight = FontWeight.Bold,
                    color = accent, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(label, fontSize = 14.sp, lineHeight = 18.sp, letterSpacing = 0.sp, color = ink,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            PanelButton(Icons.Outlined.Close, R.string.d_remove_link_preview, Modifier.size(52.dp, 46.dp), secondary,
                enabled = preview != null) {
                c.omittedLink = shown.url
                c.composerPreview = null
            }
        }
    }
}

@Composable
internal fun PreloadLinks(c: ChatController) {
    val store = c.store
    val options = store.options
    if (c.info?.isContactRequest != false || !store.power.preload || !options.loadPreviews || options.offline || !store.foreground) return
    LaunchedEffect(c, c.rows, c.bodies, options.profile(c.account).hiddenPreviews) {
        val recent = c.rows.take(40).flatMap { it.messages }.mapNotNull { c.previewUrl(it, options) }.distinct()
        for (url in recent.take(8)) {
            ensureActive()
            if (c.info?.isContactRequest != false || !store.power.preload || store.accountId != c.account || !store.options.loadPreviews || store.options.offline) break
            if (store.previews.warm(c.account, url) == null) optional { store.previews.fetch(c.account, url) }
        }
    }
}

@Composable
internal fun receivedPreview(c: ChatController, m: ChatMessage): LinkCard? {
    if (c.preview) return null
    val store = c.store
    val url = c.previewUrl(m, store.options) ?: return null
    return key(c.key, m.id, url) {
        var card by remember { mutableStateOf(store.previews.warm(c.account, url)) }
        val active = store.foreground && store.accountId == c.account
        LaunchedEffect(active) {
            if (active && card == null) {
                val result = optional { store.previews.fetch(c.account, url) }
                ensureActive()
                if (store.accountId == c.account && url == c.previewUrl(m, store.options)) card = result
            }
        }
        card
    }
}

@Composable
internal fun ReceivedLink(value: LinkCard, color: Color) {
    val store = LocalStore.current
    val activity = LocalActivity.current
    val tint = messageAction
    val image = value.image
    Column(Modifier.fillMaxWidth().padding(vertical = 3.dp).clip(RoundedCornerShape(6.dp))
        .background(tint.copy(.10f)).drawBehind { drawRect(tint, size = Size(3.dp.toPx(), size.height)) }
        .clickable { openExternal(store, activity, value.url) }.padding(start = 9.dp, end = 6.dp)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Column(Modifier.weight(1f).padding(vertical = 3.dp)) {
                Text(value.site, fontSize = 14.sp, lineHeight = 18.sp, color = tint,
                    maxLines = 2, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.SemiBold)
                value.title?.let { Text(it, fontSize = 15.sp, lineHeight = 19.sp, color = color, maxLines = 5,
                    overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.SemiBold) }
                value.description?.let { Text(it, fontSize = 14.sp, lineHeight = 18.sp, color = color,
                    maxLines = 12, overflow = TextOverflow.Ellipsis) }
            }
            if (image != null && !value.wide) MediaImage(image, Modifier.padding(vertical = 6.dp)
                .size(54.dp).clip(RoundedCornerShape(4.dp)), max = 240, animate = false)
        }
        if (image != null && value.wide) MediaImage(image, Modifier.padding(top = 3.dp, bottom = 6.dp)
            .fillMaxWidth().aspectRatio(maxOf(1f, value.width / maxOf(1, value.height).toFloat()))
            .clip(RoundedCornerShape(4.dp)), animate = false)
    }
}

private fun uriHost(url: String) = android.net.Uri.parse(url).host.orEmpty()
