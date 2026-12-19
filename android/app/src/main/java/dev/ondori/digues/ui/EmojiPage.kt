// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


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
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import dev.ondori.digues.R
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextAlign

private data class EmojiTab(val title: Int, val icon: ImageVector)

private val EmojiCategory.tab get() = when (this) {
    EmojiCategory.SMILEYS -> EmojiTab(R.string.d_smileys_people, Icons.Outlined.SentimentSatisfiedAlt)
    EmojiCategory.ANIMALS -> EmojiTab(R.string.d_animals_nature, Icons.Outlined.Pets)
    EmojiCategory.FOOD -> EmojiTab(R.string.d_food_drink, Icons.Outlined.Restaurant)
    EmojiCategory.ACTIVITIES -> EmojiTab(R.string.d_activity, Icons.Outlined.SportsSoccer)
    EmojiCategory.TRAVEL -> EmojiTab(R.string.d_travel_places, Icons.Outlined.DirectionsCar)
    EmojiCategory.OBJECTS -> EmojiTab(R.string.d_objects, Icons.Outlined.Lightbulb)
    EmojiCategory.SYMBOLS -> EmojiTab(R.string.d_symbols, Icons.Outlined.Tag)
    EmojiCategory.FLAGS -> EmojiTab(R.string.d_flags, Icons.Outlined.Flag)
}

private val EmojiMood.tab get() = when (this) {
    EmojiMood.LOVE -> EmojiTab(R.string.d_love, Icons.Outlined.FavoriteBorder)
    EmojiMood.APPROVE -> EmojiTab(R.string.d_approval, Icons.Outlined.ThumbUp)
    EmojiMood.DISAPPROVE -> EmojiTab(R.string.d_disapproval, Icons.Outlined.ThumbDown)
    EmojiMood.PARTY -> EmojiTab(R.string.d_celebration, Icons.Outlined.Celebration)
    EmojiMood.HELLO -> EmojiTab(R.string.d_greeting, Icons.Outlined.WavingHand)
    EmojiMood.HAPPY -> EmojiTab(R.string.d_happy, Icons.Outlined.SentimentVerySatisfied)
    EmojiMood.SAD -> EmojiTab(R.string.d_sad, Icons.Outlined.SentimentDissatisfied)
    EmojiMood.ANGRY -> EmojiTab(R.string.d_angry, Icons.Outlined.LocalFireDepartment)
}

@Composable
internal fun MoodStrip(selected: EmojiMood?, set: (EmojiMood?) -> Unit) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 3.dp).height(38.dp)
        .background(secondary.copy(alpha = .09f), CircleShape).selectableGroup(),
        verticalAlignment = Alignment.CenterVertically) {
        for (mood in EmojiMood.entries) {
            val item = mood.tab
            val chosen = mood == selected
            val label = s(item.title)
            Box(Modifier.weight(1f).fillMaxHeight().clip(CircleShape)
                .selectable(chosen, role = Role.Button) { set(if (chosen) null else mood) },
                contentAlignment = Alignment.Center) {
                Box(Modifier.size(32.dp).background(if (chosen) accent.copy(.15f) else Color.Transparent, CircleShape),
                    contentAlignment = Alignment.Center) {
                    Icon(item.icon, label, Modifier.size(21.dp), tint = if (chosen) accent else secondary)
                }
            }
        }
    }
}

@Composable
internal fun EmojiGrid(modifier: Modifier, pick: (String) -> Unit) {
    EmojiPage(modifier, "", null, null, pick)
}

private data class EmojiSection(val tab: EmojiTab, val values: List<String>, val offset: Int, val recent: Boolean)

private fun sections(recents: List<String>, moods: Boolean): List<EmojiSection> = buildList {
    var position = if (moods) 1 else 0
    if (recents.isNotEmpty()) {
        add(EmojiSection(EmojiTab(R.string.d_recently_used, Icons.Outlined.Schedule), recents, position, true))
        position += 1 + recents.size
    }
    for (group in EmojiCategory.entries) {
        add(EmojiSection(group.tab, group.emoji, position, false))
        position += 1 + group.emoji.size
    }
}

@Composable
internal fun EmojiPage(
    modifier: Modifier, query: String, mood: EmojiMood?, setMood: ((EmojiMood?) -> Unit)?, pick: (String) -> Unit,
    insideMenu: Boolean = false
) {
    val store = LocalStore.current
    val account = LocalNav.current.accountId
    // Freeze recents while this picker is open so an insertion doesn't move the next target.
    var recents by remember(account) { mutableStateOf(store.options.profile(account).recentEmoji.take(recentEmojiLimit)) }
    val searching = query.isNotBlank() || mood != null
    if (searching) {
        val labels = EmojiMood.entries.associateWith { stringResource(it.tab.title) }
        val filtered by key(query, mood, labels) {
            produceState<List<String>?>(null) {
                value = withContext(Dispatchers.Default) {
                    if (mood != null) EmojiCatalog.forMood(mood)
                    else EmojiCatalog.search(query, labels)
                }
            }
        }
        Column(modifier) {
            if (mood != null && setMood != null) MoodStrip(mood, setMood)
            val hits = filtered
            when {
                hits == null -> Busy()
                hits.isEmpty() -> EmptyLabel(s(R.string.d_no_results))
                else -> key(query, mood) {
                    LazyVerticalGrid(GridCells.Adaptive(45.dp), contentPadding = PaddingValues(bottom = 10.dp)) {
                        items(hits, key = { it }) { EmojiCell(it, pick) }
                    }
                }
            }
        }
        return
    }

    val groups = remember(recents, setMood != null) { sections(recents, setMood != null) }
    val state = rememberLazyGridState()
    val scope = rememberCoroutineScope()
    val selected by remember(groups, state) {
        derivedStateOf { groups.indexOfLast { it.offset <= state.firstVisibleItemIndex }.coerceAtLeast(0) }
    }
    val motion = !store.power.reduceMotion
    // Reserve whole icon rows in the reaction popup. The recent section has its own heading and clear button.
    val frame = if (!insideMenu) modifier else modifier.heightIn(max = if (recents.isEmpty()) 40.dp + 32.dp + 45.dp * 5
        else 40.dp + 34.dp + 32.dp + 45.dp * 4)
    Column(frame) {
        Row(Modifier.fillMaxWidth().height(40.dp).padding(horizontal = 5.dp).selectableGroup(),
            verticalAlignment = Alignment.CenterVertically) {
            groups.forEachIndexed { index, group ->
                val active = index == selected
                Box(Modifier.weight(1f).fillMaxHeight().clip(CircleShape)
                    .selectable(active, role = Role.Tab) {
                        scope.launch {
                            val target = if (index == 0) 0 else group.offset
                            if (!motion || kotlin.math.abs(state.firstVisibleItemIndex - target) > 160)
                                state.scrollToItem(target)
                            else state.animateScrollToItem(target)
                        }
                    }, contentAlignment = Alignment.Center) {
                    Box(Modifier.size(30.dp).background(if (active) accent.copy(.13f) else Color.Transparent, CircleShape),
                        contentAlignment = Alignment.Center) {
                        Icon(group.tab.icon, s(group.tab.title), Modifier.size(22.dp), tint = if (active) accent else secondary)
                    }
                }
            }
        }
        val tablet = viewportSize().width >= 600.dp
        LazyVerticalGrid(GridCells.Adaptive(if (tablet) 60.dp else 45.dp), state = state,
            contentPadding = PaddingValues(bottom = 8.dp)) {
            if (setMood != null) item(key = "moods", span = { GridItemSpan(maxLineSpan) }) {
                MoodStrip(null, setMood)
            }
            groups.forEach { group ->
                val id = group.tab.title
                item(key = id, span = { GridItemSpan(maxLineSpan) }, contentType = "heading") {
                    Row(Modifier.fillMaxWidth().heightIn(min = 32.dp).padding(horizontal = 12.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Text(s(id), Modifier.weight(1f).semantics { heading() }, color = secondary,
                            fontSize = 14.sp, lineHeight = 18.sp, fontWeight = FontWeight.Medium, letterSpacing = 0.sp)
                        if (group.recent) {
                            Tool(Icons.Outlined.Clear, R.string.d_clear_recently_used, Modifier.size(34.dp), secondary) {
                                recents = emptyList()
                                store.updateProfile(account) { it.copy(recentEmoji = emptyList()) }
                            }
                        }
                    }
                }
                items(group.values, key = { "$id-$it" }, contentType = { "emoji" }) { EmojiCell(it, pick) }
            }
        }
    }
}

@Composable
private fun EmojiCell(emoji: String, insert: (String) -> Unit) {
    val size = with(LocalDensity.current) { 28.dp.toSp() }
    Box(Modifier.height(45.dp).clip(CircleShape).clickable(role = Role.Button) { insert(emoji) },
        contentAlignment = Alignment.Center) {
        Text(emoji, fontSize = size, lineHeight = size * 1.18f, maxLines = 1, textAlign = TextAlign.Center,
            letterSpacing = 0.sp)
    }
}
