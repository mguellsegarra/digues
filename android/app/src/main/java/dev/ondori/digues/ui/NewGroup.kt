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
import androidx.activity.compose.BackHandler
import androidx.compose.animation.*
import androidx.compose.animation.core.tween
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.res.pluralStringResource
import java.io.File

@Composable
internal fun NewGroup(broadcast: Boolean, copyFrom: Long? = null) {
    val nav = LocalNav.current
    val store = LocalStore.current
    val account = nav.accountId
    val photo = rememberAvatarDraft(account)
    val creation = remember(account, broadcast, copyFrom) { GroupCreation(account, broadcast) }
    var name by remember { mutableStateOf("") }
    var members by remember { mutableStateOf(emptyList<ContactInfo>()) }
    var naming by remember { mutableStateOf(broadcast || copyFrom != null) }
    var saving by remember { mutableStateOf(false) }
    var preparing by remember { mutableStateOf(copyFrom != null) }
    LaunchedEffect(copyFrom) {
        if (copyFrom == null) return@LaunchedEffect
        val source = optional {
            val chat = store.client.getFullChatById(ChatKey(account, copyFrom))
            require(chat.chatType == "Group" && chat.contactIds != null)
            chat to store.client.resolveMembers(account, chat.contactIds.filter { it > 9 })
        }
        ensureActive()
        if (store.accountId != account) return@LaunchedEffect
        if (source == null) {
            store.error = R.string.d_couldn_t_load_items
            nav.back()
        } else {
            name = source.first.name
            photo.replace(source.first.profileImage?.let(::File))
            members = source.second
            preparing = false
        }
    }
    if (preparing) { Busy(); return }

    val locked = saving || creation.chat != null
    val canChoose = !broadcast && copyFrom == null && !locked
    val users = if (!canChoose) null else contacts(account)
    val title = s(if (broadcast) R.string.d_new_channel else R.string.d_new_group)
    val count = if (broadcast || members.isEmpty()) null else
        pluralStringResource(R.plurals.d_count_members, members.size, members.size)
    val back = {
        if (!saving) {
            if (naming && canChoose) naming = false else nav.back()
        }
    }
    BackHandler(onBack = back)
    val motion = !store.power.reduceMotion
    fun create() {
        if (!naming || saving || name.isBlank() || photo.loading || store.accountId != account) return
        val source = nav.current
        val selected = members.mapTo(linkedSetOf()) { it.id }
        saving = true
        store.action {
            try {
                val key = photo.usePhoto { creation.submit(store.client, name, it?.path, selected) }
                store.refresh()
                if (store.accountId == key.accountId && nav.current == source) {
                    nav.home()
                    nav.chat(key.chatId)
                }
            } finally { saving = false }
        }
    }
    Column(Modifier.fillMaxSize().navigationBarsPadding().imePadding()) {
        Header(title, back, count)
        AnimatedContent(naming, transitionSpec = {
            val direction = if (targetState) 1 else -1
            if (motion) (slideInHorizontally(tween(190, easing = EaseOut)) { direction * it / 6 } + fadeIn(tween(150))) togetherWith
                (slideOutHorizontally(tween(150, easing = EaseBoth)) { -direction * it / 6 } + fadeOut(tween(120)))
            else EnterTransition.None togetherWith ExitTransition.None
        }, label = "group details") { details ->
            Box(Modifier.fillMaxSize()) {
                if (!details) {
                    MemberPicker(users, members, { members = it }, Modifier.fillMaxSize(), enabled = !naming)
                    FloatingAction(members.isNotEmpty(), Modifier.align(Alignment.BottomEnd).padding(end = 20.dp, bottom = 14.dp),
                        { if (members.isNotEmpty()) naming = true }) {
                        Icon(Icons.AutoMirrored.Outlined.ArrowForward, s(R.string.d_next))
                    }
                } else {
                    val focus = remember { FocusRequester() }
                    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 78.dp)) {
                        item {
                            LaunchedEffect(Unit) { if (!locked && name.isBlank()) focus.requestFocus() }
                            Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                                PhotoChooser(photo, name, 64.dp, !saving, accentHex)
                                TextField(name, { name = it }, Modifier.weight(1f).focusRequester(focus), enabled = !locked,
                                    label = { Text(s(if (broadcast) R.string.d_channel_name else R.string.d_group_name)) },
                                    singleLine = true, colors = TextFieldDefaults.colors(focusedContainerColor = Color.Transparent,
                                        unfocusedContainerColor = Color.Transparent, disabledContainerColor = Color.Transparent))
                            }
                            if (broadcast) Hint(s(R.string.d_people_join_your_channel_with_its_invite_link_only_you_can_post))
                        }
                        items(members, key = { it.id }) { person -> ContactRow(person) }
                    }
                    FloatingAction(name.isNotBlank() && !photo.loading, Modifier.align(Alignment.BottomEnd).padding(end = 20.dp, bottom = 14.dp),
                        ::create) {
                        if (saving) CircularProgressIndicator(Modifier.size(18.dp), color = colors.onPrimary, strokeWidth = 2.dp)
                        else Icon(Icons.Outlined.Check, s(if (creation.chat == null) R.string.d_create else R.string.d_retry))
                    }
                }
            }
        }
    }
}
