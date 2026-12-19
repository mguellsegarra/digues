// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.ui

import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.gestures.ScrollScope
import androidx.compose.foundation.gestures.TargetedFlingBehavior
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.pager.PagerState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import dev.ondori.digues.R
import dev.ondori.digues.domain.*
import kotlin.math.*
import kotlinx.coroutines.launch

internal class FolderFling(private val pager: PagerState, private val motion: Boolean) : TargetedFlingBehavior {
    // The pager starts a new scroll mutation at release, when settledPage already points to the nearest page.
    private var start: Int? = null

    fun trackOrigin(): Modifier = Modifier.pointerInput(this) {
        awaitEachGesture {
            awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            start = pager.currentPage
        }
    }

    override suspend fun ScrollScope.performFling(initialVelocity: Float, onRemainingDistanceUpdated: (Float) -> Unit): Float {
        val width = pager.layoutInfo.pageSize
        if (width <= 0) return 0f
        val page = pager.currentPage + pager.currentPageOffsetFraction
        val target = FolderMotion.target(start ?: pager.settledPage, page, initialVelocity, pager.pageCount)
        start = null
        val delta = width * (target - page)
        val duration = FolderMotion.snapDuration(width, delta, initialVelocity)
        var used = 0f
        if (motion && abs(delta) >= 1f) animate(0f, delta, animationSpec = tween(duration, easing = Easing(FolderMotion::ease))) { value, _ ->
            used += scrollBy(value - used)
            onRemainingDistanceUpdated(delta - used)
        }
        scrollBy(delta - used)
        onRemainingDistanceUpdated(0f)
        return 0f
    }
}

@Composable
internal fun FolderTabs(pages: List<FolderPage>, pager: PagerState) {
    val nav = LocalNav.current
    val store = LocalStore.current
    val scroll = rememberScrollState()
    val scope = rememberCoroutineScope()
    val motion = !store.power.reduceMotion
    val active = accent
    val muted = secondary
    val normal = colors.surface
    val counterText = onAccentText
    val density = LocalDensity.current
    val titles = pages.map { it.folder?.title ?: s(R.string.d_all_chats) }
    val shortTitle = s(R.string.d_all)
    val all = pages.indexOfFirst { it.folder == null }.coerceAtLeast(0)
    val counts = pages.map { it.badge }
    val measurer = rememberTextMeasurer(cacheSize = 32)
    var deleting by remember { mutableStateOf<Folder?>(null) }
    BoxWithConstraints(Modifier.fillMaxWidth().background(normal)) {
        val width = constraints.maxWidth
        val geometry = remember(width, titles, shortTitle, counts, density, measurer, all) {
            val label = TextStyle(fontSize = with(density) { 14.dp.toSp() }, fontWeight = FontWeight.Bold, letterSpacing = 0.sp)
            val counter = label.copy(fontSize = with(density) { 11.dp.toSp() })
            val labels = titles.map { measurer.measure(it, label, softWrap = false, maxLines = 1) }
            val short = measurer.measure(shortTitle, label, softWrap = false)
            val badges = counts.map { if (it.count > 0) measurer.measure(badge(it.count), counter, softWrap = false) else null }
            val strip = FolderStrip.measure(width, density.density, labels.map { it.size.width },
                short.size.width, badges.map { it?.size?.width ?: 0 }, all)
            Triple(strip, if (strip.compact) labels.toMutableList().apply { set(all, short) } else labels, badges)
        }
        val (strip, labels, badges) = geometry
        LaunchedEffect(strip, pager.currentPage, width, motion) {
            val slot = strip.slots.getOrNull(pager.currentPage) ?: return@LaunchedEffect
            val margin = with(density) { 60.dp.roundToPx() }
            val next = when {
                slot.left - strip.edge < scroll.value -> slot.left - margin
                slot.right + strip.edge > scroll.value + width -> slot.right + margin - width
                else -> return@LaunchedEffect
            }.coerceAtLeast(0)
            if (motion) scroll.animateScrollTo(next, tween(320, easing = EaseOut)) else scroll.scrollTo(next)
        }
        Row(Modifier.fillMaxWidth().scrollEdges(scroll, normal, 12.dp).horizontalScroll(scroll).height(36.dp)
            .drawBehind {
                val position = (pager.currentPage + pager.currentPageOffsetFraction).coerceIn(0f, pages.lastIndex.toFloat())
                val first = position.toInt()
                val a = strip.slots[first]
                val b = strip.slots[minOf(first + 1, strip.slots.lastIndex)]
                val progress = position - first
                val offset = a.left + (b.left - a.left) * progress
                val span = a.width + (b.width - a.width) * progress
                val extra = ceil(12.5.dp.toPx()) - ceil(12.dp.toPx())
                drawRoundRect(active.copy(alpha = 31 / 255f), Offset(offset - extra, center.y - ceil(14.dp.toPx())),
                    Size(span + 2 * extra, ceil(28.dp.toPx())), CornerRadius(14.dp.toPx()))
            }.padding(horizontal = with(density) { strip.edge.toDp() })) {
            pages.forEachIndexed { index, page ->
                key(page.id) {
                    var menu by remember { mutableStateOf(false) }
                    val slot = strip.slots[index]
                    val label = labels[index]
                    val count = badges[index]
                    val number = page.badge.count
                    val text = if (index == all && strip.compact) shortTitle else titles[index]
                    val description = if (number > 0) pluralStringResource(
                        if (page.badge.unmuted) R.plurals.d_count_unread_messages else R.plurals.d_count_unread_messages_muted,
                        number, number
                    ) else null
                    val chosen = index == pager.currentPage
                    Box {
                        Canvas(Modifier.width(with(density) { slot.width.toDp() }).fillMaxHeight()
                            .semantics {
                                this.text = AnnotatedString(text)
                                selected = chosen
                                if (description != null) stateDescription = description
                            }.combinedClickable(role = Role.Tab, onLongClick = { menu = true }) {
                                scope.launch {
                                    if (motion) pager.animateScrollToPage(index, animationSpec = tween(320, easing = EaseOut))
                                    else pager.scrollToPage(index)
                                }
                            }) {
                            val closeness = (1f - abs(pager.currentPage + pager.currentPageOffsetFraction - index)).coerceIn(0f, 1f)
                            val tint = lerp(muted, active, closeness)
                            val x = slot.labelStart - slot.left
                            drawText(label, color = tint, topLeft = Offset(x, (size.height - label.size.height) * .5f))
                            if (count != null) {
                                val cx = x + slot.title + ceil(5.dp.toPx())
                                val h = ceil(17.333.dp.toPx())
                                val color = if (page.badge.unmuted) tint else muted
                                drawRoundRect(color, Offset(cx, (size.height - h) * .5f),
                                    Size(slot.counter.toFloat(), h), CornerRadius(11.5.dp.toPx()))
                                drawText(count, color = counterText, topLeft = Offset(cx + (slot.counter - count.size.width) * .5f,
                                    (size.height - count.size.height) * .5f))
                            }
                        }
                        DropdownMenu(menu, { menu = false }) {
                            if (page.folder != null) DropdownMenuItem(text = { Text(s(R.string.d_edit_folder)) },
                                leadingIcon = { Icon(Icons.Outlined.Edit, null) }, onClick = {
                                    menu = false
                                    nav.go(Screen.Folders, argument = page.id)
                                })
                            DropdownMenuItem(text = { Text(s(R.string.d_reorder_folders)) },
                                leadingIcon = { Icon(Icons.Outlined.SwapVert, null) }, onClick = {
                                    menu = false
                                    nav.go(Screen.Folders)
                                })
                            if (page.folder != null) DropdownMenuItem(text = { Text(s(R.string.d_delete_folder), color = colors.error) },
                                leadingIcon = { Icon(Icons.Outlined.DeleteOutline, null, tint = colors.error) },
                                onClick = { menu = false; deleting = page.folder })
                        }
                    }
                }
            }
        }
    }
    deleting?.let { folder ->
        Confirm(s(R.string.d_delete_folder), s(R.string.d_delete), { deleting = null }, folder.title, danger = true) {
            store.updateProfile(nav.accountId) { it.withoutFolder(folder.id) }
        }
    }
}
