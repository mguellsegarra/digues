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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import dev.ondori.digues.media.ContactCard
import dev.ondori.digues.media.ownMailbox
import dev.ondori.digues.media.MediaCache

@Composable
internal fun CardContacts(c: ChatController, card: ContactCard, close: () -> Unit) = key(card.message, card.file) {
    val scope = rememberCoroutineScope()
    val nav = LocalNav.current
    var importing by remember { mutableStateOf(false) }
    var imported by remember { mutableStateOf<List<CardIdentity?>?>(null) }
    var problem by remember { mutableIntStateOf(0) }
    val complete = imported?.all { it != null } == true
    Sheet(close) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Tool(Icons.Outlined.Close, R.string.d_close, onClick = close)
            Text(s(R.string.d_contacts), Modifier.weight(1f).padding(start = 4.dp), color = ink, fontSize = 19.sp,
                fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            when {
                importing -> CircularProgressIndicator(Modifier.padding(12.dp).size(24.dp), strokeWidth = 2.dp)
                complete -> Tool(Icons.Outlined.Done, R.string.d_done, tint = accent, onClick = close)
                else -> TextButton(onClick = {
                    if (importing) return@TextButton
                    importing = true
                    problem = 0
                    scope.launch {
                        try {
                            val result = card.importAll(c)
                            ensureActive()
                            if (c.store.accountId != c.account) return@launch
                            imported = result
                            problem = when {
                                result.none { it != null } -> R.string.d_no_valid_contacts_found_in_this_card
                                result.any { it == null } -> R.string.d_some_contacts_couldn_t_be_imported
                                else -> 0
                            }
                        } catch (e: CancellationException) {
                            throw e
                        } catch (e: Exception) {
                            problem = e.userMessage(R.string.d_couldn_t_import_contacts)
                        } finally { importing = false }
                    }
                }) { Text(s(R.string.d_add_all), fontWeight = FontWeight.Medium) }
            }
        }
        if (problem != 0) Text(s(problem), Modifier.padding(horizontal = 18.dp, vertical = 7.dp), color = colors.error)
        LazyColumn(Modifier.fillMaxWidth().weight(1f, fill = false), contentPadding = PaddingValues(bottom = 16.dp)) {
            itemsIndexed(card.entries) { index, person ->
                val fromImport = imported?.getOrNull(index)
                val status by produceState<CardIdentity?>(fromImport, fromImport, card.revision) {
                    value = when (fromImport) {
                        is CardIdentity.Known -> optional {
                            val match = c.client.getContact(c.account, fromImport.id)
                            check(match.id == fromImport.id && match.address.equals(person.addr, true))
                            if (match.isBlocked) CardIdentity.Blocked else fromImport
                        }
                        else -> optional { c.client.identifyCard(c.account, c.ownMailbox(), person) }
                    }
                }
                val image by produceState(MediaCache.cardImage(card.file, card.message.messageId, index)) {
                    value = MediaCache.cardImage(card.file, card.message.messageId, index, person.profileImage)
                }
                val known = (status as? CardIdentity.Known)?.id?.takeUnless { importing }
                fun open(profile: Boolean) {
                    if (known == null) return
                    close()
                    nav.openCard(c, card, profile, index, known)
                }
                Row(Modifier.fillMaxWidth().heightIn(min = 64.dp).padding(horizontal = 14.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Row(Modifier.weight(1f).then(if (known == null) Modifier else Modifier.clickable { open(true) })
                        .padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                        ContactImage(person, image)
                        Column(Modifier.weight(1f).padding(start = 12.dp)) {
                            Text(person.name, color = ink, fontWeight = FontWeight.Medium, fontSize = 16.sp,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                            val sub = if (status == CardIdentity.Blocked) s(R.string.d_blocked_contact) else person.subtitle
                            if (sub != null) Text(sub, color = secondary, fontSize = 14.sp, maxLines = 1,
                                overflow = TextOverflow.MiddleEllipsis)
                        }
                    }
                    if (known != null) TextButton(onClick = { open(false) }) { Text(s(R.string.d_message)) }
                }
            }
        }
    }
}
