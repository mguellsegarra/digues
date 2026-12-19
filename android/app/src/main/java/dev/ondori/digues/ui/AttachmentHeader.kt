package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.R
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.KeyboardCapitalization
import dev.ondori.digues.media.AttachmentDraft

@Composable
internal fun AttachmentHeader(
    draft: AttachmentDraft,
    page: String,
    title: String,
    gallery: GalleryBrowser,
    dismiss: () -> Unit,
    choosePhoto: () -> Unit,
    chooseFile: () -> Unit,
) {
    var anchor by remember { mutableStateOf(IntSize.Zero) }
    val albums = gallery.albums.orEmpty()
    val selector = page == "photo" && (albums.size > 1 || gallery.albums == null && !gallery.page?.items.isNullOrEmpty())
    val count = draft.selected.size
    val current = if (count > 0) pluralStringResource(R.plurals.d_count_selected, count, count) else title
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 6.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        GlassPanel {
            PanelButton(Icons.Outlined.Close, R.string.d_cancel, Modifier.size(46.dp), onClick = dismiss)
        }
        Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
            if (count > 0 && page == "photo") {
                Row(Modifier.onSizeChanged { anchor = it }.clip(CircleShape).background(secondary.copy(.11f)).selectableGroup()
                    .padding(3.dp), verticalAlignment = Alignment.CenterVertically) {
                    for (only in listOf(false, true)) {
                        val selected = only == draft.onlySelected
                        val label = if (only) current else s(R.string.d_all)
                        Box(Modifier.then(if (only) Modifier.weight(1f, fill = false) else Modifier)
                            .clip(CircleShape).background(if (selected) colors.surface else Color.Transparent)
                            .selectable(selected, role = Role.Tab) {
                                if (!only && !draft.onlySelected && selector) gallery.showingAlbums = true else draft.onlySelected = only
                            }
                            .heightIn(min = 37.dp).padding(horizontal = 12.dp), contentAlignment = Alignment.Center) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(label, fontWeight = FontWeight.Medium, fontSize = 14.sp,
                                    color = if (selected) accent else ink, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                if (!only && selector) Icon(Icons.Outlined.KeyboardArrowDown, null, Modifier.size(16.dp),
                                    tint = if (selected) accent else secondary)
                            }
                        }
                    }
                }
            } else if (selector) {
                Row(Modifier.onSizeChanged { anchor = it }.clip(CircleShape).clickable(role = Role.Button) { gallery.showingAlbums = true }
                    .heightIn(min = 46.dp).padding(horizontal = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(gallery.album?.title ?: s(R.string.d_recents), Modifier.weight(1f, fill = false),
                        fontSize = 17.sp, color = ink, fontWeight = FontWeight.Bold,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Icon(Icons.Outlined.KeyboardArrowDown, null, Modifier.size(24.dp), tint = secondary)
                }
            } else Text(current, fontSize = 17.sp, color = ink, fontWeight = FontWeight.Bold,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (selector && gallery.showingAlbums && albums.isNotEmpty() && anchor != IntSize.Zero) {
                AlbumMenu(draft.c.account, anchor, albums, gallery.album?.id, { gallery.showingAlbums = false }) { album ->
                    gallery.choose(album)
                    draft.onlySelected = false
                }
            }
        }
        when {
            page == "poll" -> Button(onClick = draft::sendPoll,
                enabled = draft.poll.canSend && !draft.busy && !draft.c.sending) {
                Text(s(R.string.d_create), fontWeight = FontWeight.SemiBold)
            }
            count > 0 -> {
                var menu by remember { mutableStateOf(false) }
                Box {
                    GlassPanel {
                        PanelButton(Icons.Outlined.MoreHoriz, R.string.d_more, Modifier.size(46.dp),
                            enabled = !draft.busy) { menu = true }
                    }
                    DropdownMenu(menu, { menu = false }) {
                        val mayConvert = draft.selected.all { it.type == "Image" || it.video || it.type == "Gif" }
                        if (!draft.asFiles || mayConvert) {
                            val label = if (draft.asFiles) R.string.d_send_as_photo_or_video
                                else if (count == 1) R.string.d_send_as_file else R.string.d_send_as_files
                            DropdownMenuItem(text = { Text(s(label)) }, leadingIcon = {
                                Icon(if (draft.asFiles) Icons.Outlined.PhotoLibrary else Icons.Outlined.Description, null)
                            }, onClick = {
                                menu = false
                                draft.asFiles = !draft.asFiles
                                draft.send()
                            })
                        }
                        DropdownMenuItem(text = { Text(s(if (page == "file") R.string.d_choose_file else R.string.d_choose_from_gallery)) },
                            leadingIcon = { Icon(Icons.Outlined.Add, null) }, onClick = {
                                menu = false
                                if (page == "file") chooseFile() else choosePhoto()
                            })
                    }
                }
            }
            page == "photo" -> GlassPanel {
                PanelButton(Icons.Outlined.PhotoLibrary, R.string.d_choose_from_gallery, Modifier.size(46.dp), onClick = choosePhoto)
            }
            else -> Spacer(Modifier.size(46.dp))
        }
    }
}

@Composable
internal fun CaptionRow(draft: AttachmentDraft) {
    val label = s(R.string.d_caption)
    val color = ink
    val allowed = !draft.busy && !draft.c.sending && (draft.selected.isNotEmpty() || draft.preview != null)
    CompositionLocalProvider(LocalBackdrop provides null) {
        GlassPanel(Modifier.fillMaxWidth().padding(7.dp), radius = 28.dp) {
            Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(start = 18.dp, end = 4.dp),
                verticalAlignment = Alignment.CenterVertically) {
                BasicTextField(draft.caption, { draft.caption = it }, Modifier.weight(1f).padding(end = 8.dp),
                    textStyle = TextStyle(color = color, fontSize = 17.sp, lineHeight = 22.sp),
                    cursorBrush = SolidColor(accent), keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                    enabled = !draft.busy, maxLines = 6, decorationBox = { field ->
                        Box(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(vertical = 9.dp), contentAlignment = Alignment.CenterStart) {
                            if (draft.caption.isEmpty()) Text(label, fontSize = 17.sp, lineHeight = 22.sp,
                                color = secondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            field()
                        }
                    })
                Box(Modifier.size(48.dp).clip(CircleShape).background(accent)
                    .clickable(enabled = allowed, role = Role.Button) {
                        if (draft.selected.isEmpty()) draft.preview?.let(draft::pick)
                        draft.send()
                    }, contentAlignment = Alignment.Center) {
                    if (draft.busy) CircularProgressIndicator(Modifier.size(21.dp), color = colors.onPrimary, strokeWidth = 2.dp)
                    else SendGlyph(Icons.AutoMirrored.Outlined.Send, R.string.d_send, fromInput = false)
                }
            }
        }
    }
}
