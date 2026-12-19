// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import dev.ondori.digues.R
import dev.ondori.digues.domain.*

@Composable
internal fun FolderEditor(original: Folder, close: () -> Unit, save: (Folder) -> Unit) {
    val store = LocalStore.current
    val account = LocalNav.current.accountId
    var draft by remember(account, original.id) { mutableStateOf(original) }
    var mode by remember(account, original.id) { mutableStateOf<Boolean?>(null) }
    val chats = store.dialogs?.takeIf { it.accountId == account }?.all
    val scroll = rememberScrollState()
    mode?.let { positive ->
        FolderChoices(draft, positive, chats, { mode = null }) { draft = it; mode = null }
        return
    }
    BackHandler(onBack = close)
    Column(Modifier.fillMaxSize().background(colors.background).navigationBarsPadding().imePadding()) {
        Header(s(if (original.title.isEmpty()) R.string.d_new_folder else R.string.d_edit_folder), close) {
            Tool(Icons.Outlined.Check, R.string.d_save, tint = accent, enabled = draft.valid) {
                if (store.accountId == account) save(draft.copy(title = draft.title.trim()))
            }
        }
        Column(Modifier.verticalScroll(scroll).padding(bottom = 16.dp)) {
            val label = s(R.string.d_folder_name)
            Section(label) {
                BasicTextField(draft.title, { draft = draft.copy(title = it) },
                    Modifier.fillMaxWidth().semantics { contentDescription = label }
                        .padding(horizontal = 18.dp).heightIn(min = 52.dp).padding(vertical = 12.dp),
                    singleLine = true, textStyle = TextStyle(fontSize = 17.sp, lineHeight = 24.sp, color = ink),
                    cursorBrush = SolidColor(accent)
                ) { field ->
                    Box(contentAlignment = Alignment.CenterStart) {
                        if (draft.title.isEmpty()) Text(label, fontSize = 17.sp, color = secondary)
                        field()
                    }
                }
            }
            for (positive in listOf(true, false)) key(positive) {
                val rows = remember(draft, chats) { folderChoices(draft, positive, chats.orEmpty()) }
                var expanded by rememberSaveable { mutableStateOf(false) }
                Section(s(if (positive) R.string.d_included_chats else R.string.d_excluded_chats)) {
                    FolderAddButton(if (positive) R.string.d_add_chats else R.string.d_add_chats_to_exclude,
                        Icons.Outlined.Add) { mode = positive }
                    for (entry in if (expanded) rows else rows.take(5)) key(entry.id) {
                        FolderEntryLine(entry) { draft = entry.toggle(draft, positive) }
                    }
                    if (!expanded && rows.size > 5) {
                        Row(Modifier.fillMaxWidth().clickable { expanded = true }.heightIn(min = 50.dp)
                            .padding(horizontal = 19.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(21.dp)) {
                            Icon(Icons.Outlined.KeyboardArrowDown, null, tint = accent)
                            Text(s(R.string.d_show_count_more_chats, rows.size - 5), fontSize = 16.sp, color = accent)
                        }
                    }
                }
                Hint(s(if (positive) R.string.d_choose_chats_or_types_of_chats_that_will_appear_in_this_folder
                    else R.string.d_choose_chats_or_types_of_chats_that_will_not_appear_in_this_folder))
            }
            FolderColors(draft) { draft = draft.copy(color = it) }
        }
    }
}

@Composable
private fun FolderColors(draft: Folder, choose: (Int?) -> Unit) {
    Section {
        Row(Modifier.fillMaxWidth().padding(start = 18.dp, end = 18.dp, top = 14.dp, bottom = 5.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Text(s(R.string.d_folder_color), Modifier.weight(1f), fontSize = 15.sp, color = accent,
                fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold)
            if (draft.color == null) Text(s(R.string.d_no_tag), color = secondary, fontSize = 14.sp)
            else Box(Modifier.widthIn(max = 144.dp)) {
                FolderTags(listOf(draft.copy(title = draft.title.ifBlank { s(R.string.d_tag) })), appLocale(), alignEnd = true)
            }
        }
        BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 6.dp)) {
            val columns = if (maxWidth >= 384.dp) 8 else 4
            Column {
                for (line in (FolderTint.entries + null).chunked(columns)) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
                        for (tint in line) key(tint) {
                            val selected = draft.color == tint?.day?.toInt()
                            val color = tint?.color(dark) ?: secondary
                            val label = s(tint?.title ?: R.string.d_no_tag)
                            Box(Modifier.size(48.dp).clip(CircleShape).semantics { contentDescription = label }
                                .selectable(selected, role = Role.RadioButton) { choose(tint?.day?.toInt()) },
                                contentAlignment = Alignment.Center) {
                                if (selected) Spacer(Modifier.size(34.dp).border(2.dp, color, CircleShape))
                                val disc = Modifier.size(if (selected) 26.dp else 30.dp)
                                if (tint == null) Icon(Icons.Outlined.Block, null, disc, tint = color)
                                else Spacer(disc.background(color, CircleShape))
                            }
                        }
                    }
                }
            }
        }
    }
    Hint(s(R.string.d_this_color_will_be_used_for_the_folder_s_tag_in_the_chat_list))
}

@Composable
private fun FolderEntryLine(entry: FolderChoice, remove: () -> Unit) {
    HorizontalDivider(Modifier.padding(start = 64.dp), thickness = Dp.Hairline, color = colors.outlineVariant)
    Row(Modifier.fillMaxWidth().padding(start = 15.dp, end = 4.dp).heightIn(min = 52.dp),
        verticalAlignment = Alignment.CenterVertically) {
        ChoiceAvatar(entry, 34.dp)
        Text(entry.title(), Modifier.weight(1f).padding(start = 15.dp, top = 8.dp, bottom = 8.dp),
            color = ink, fontSize = 16.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
        Tool(Icons.Outlined.Close, R.string.d_remove, tint = secondary, onClick = remove)
    }
}
