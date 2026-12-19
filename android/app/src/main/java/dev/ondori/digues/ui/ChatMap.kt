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
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import dev.ondori.digues.location.*
import java.util.Locale

@Composable
internal fun LocationBar(c: ChatController) {
    val model = c.locations
    val until = model.until
    val others = model.others
    if (until == null && others.isEmpty()) return
    val summary = when {
        until != null -> s(R.string.d_you_are_sharing_arg, DisplayTime.time(until, appLocale()))
        others.size == 1 -> s(R.string.d_1_person_sharing)
        else -> s(R.string.d_count_people_sharing, others.size)
    }
    Row(Modifier.fillMaxWidth().background(colors.surface).clickable { model.focus = MapFocus(null) }
        .heightIn(min = 45.dp).padding(start = 16.dp, end = 5.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(Icons.Outlined.ShareLocation, null, tint = accent)
        Column(Modifier.weight(1f).padding(vertical = 3.dp)) {
            Text(s(R.string.d_live_location), color = accent, fontSize = 14.sp, lineHeight = 18.sp, fontWeight = FontWeight.Medium)
            Text(summary, fontSize = 13.sp, lineHeight = 17.sp, color = secondary)
        }
        if (until != null) Tool(Icons.Outlined.Close, R.string.d_stop_sharing_location, onClick = model::stop)
    }
}

@Composable
internal fun LocationBubble(c: ChatController, m: ChatMessage, stamp: Boolean, textColor: Color) {
    val model = c.locations
    var read by remember(c.account, m.id) { mutableStateOf(false) }
    LaunchedEffect(m.id) { model.load(m); read = true }
    val point = model.history.point(m)
    val live = m.liveStart
    val until = if (m.isOutgoing && live) model.until else null
    val ended = live && if (m.isOutgoing) until == null else model.time - (point?.timestamp ?: m.timestamp) >= LocationHistory.STALE
    val title = if (live) R.string.d_live_location else R.string.d_location
    val locale = appLocale()
    Column(Modifier.width(278.dp).clip(RoundedCornerShape(10.dp)).combinedClickable(
        onClick = { model.focus = MapFocus(m) }, onLongClick = { c.focused = m })) {
        Box(Modifier.fillMaxWidth().height(154.dp).clip(RoundedCornerShape(10.dp)).background(accent.copy(.1f)),
            contentAlignment = Alignment.Center) {
            if (point != null && !m.needsDownload) {
                val camera = remember(point.geo) { MapCamera(MapPosition(point.geo, 15.0)) }
                MapCanvas(c.account, camera, Modifier.fillMaxSize(), pin = if (live) null else point.geo,
                    people = if (live) listOf(point) else emptyList(), contacts = mapOf(m.fromId to model.sender(m.sender)), cachedOnly = c.preview)
            } else if (read) Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Icon(Icons.Outlined.LocationOn, s(title), Modifier.size(42.dp), tint = accent)
                Text(s(if (live && !ended) R.string.d_waiting_for_location else R.string.d_location_unavailable), color = textColor)
            }
        }
        Row(Modifier.fillMaxWidth().padding(top = 5.dp, bottom = 2.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(s(title), fontWeight = FontWeight.SemiBold, color = messageAction, fontSize = 15.sp)
                val label = when {
                    !live -> point?.geo?.label(locale)
                    ended -> s(R.string.d_ended)
                    until != null -> s(R.string.d_until_arg, DisplayTime.time(until, locale))
                    point == null -> s(R.string.d_waiting_for_location)
                    else -> updated(point, model.time)
                }
                if (label != null) Text(label, fontSize = 13.sp, lineHeight = 17.sp, color = textColor.copy(.75f))
            }
            if (stamp) MessageTime(m)
        }
    }
}

@Composable
private fun updated(point: LocationPoint, now: Long) = if (now - point.timestamp < 60) s(R.string.d_updated_just_now)
    else s(R.string.d_updated_arg, DisplayTime.time(point.timestamp, appLocale()))

@Composable
internal fun ChatMap(c: ChatController, focus: MapFocus) {
    val model = c.locations
    val m = focus.message
    val activity = LocalActivity.current
    val locale = appLocale()
    val until = model.until
    val people = model.history.people(m, until != null, model.time)
    val contacts = remember(c.members, c.rows) { model.contacts }
    val place = m?.takeUnless { it.liveStart }?.let(model.history::point)
    val initial = place?.geo ?: m?.let(model.history::point)?.geo ?: people.firstOrNull()?.geo
    val camera = remember(focus) { MapCamera(MapPosition(initial ?: Geo(20.0, 0.0), if (initial == null) 1.0 else 15.0)) }
    val tracks = remember(model.history, m, c.rows, people) {
        people.associate { it.contactId to model.history.track(it.contactId, LocationHistory.since(it.contactId, m, c.rows)) }
    }
    LaunchedEffect(m) { if (m != null) model.load(m) }
    LaunchedEffect(initial) { if (initial != null && !camera.dragged) camera.focus(initial) }
    fun close() { model.focus = null }
    BackHandler(onBack = ::close)
    Surface(Modifier.fillMaxSize(), color = colors.surface) {
        Column(Modifier.fillMaxSize().navigationBarsPadding()) {
            Header(s(if (m != null && !m.liveStart) R.string.d_location else R.string.d_live_location), ::close)
            MapCanvas(c.account, camera, Modifier.fillMaxWidth().weight(1f), interactive = true,
                pin = place?.geo, people = people, contacts = contacts, tracks = tracks)
            Column(Modifier.fillMaxWidth().heightIn(max = viewportSize().height * .42f)
                .verticalScroll(rememberScrollState())) {
                if (place != null) {
                    ActionRow(s(R.string.d_location), Icons.Outlined.Place, place.geo.label(locale)) { camera.focus(place.geo) }
                    ActionRow(s(R.string.d_open_in_maps), Icons.Outlined.Directions) {
                        val point = place.geo.label(Locale.ROOT).replace(" ", "")
                        val intent = Intent(Intent.ACTION_VIEW, Uri.parse("geo:$point?q=$point"))
                        try { requireNotNull(activity).startActivity(intent) }
                        catch (_: android.content.ActivityNotFoundException) {
                            openExternal(c.store, activity, "https://www.openstreetmap.org/?mlat=${place.latitude}&mlon=${place.longitude}")
                        }
                    }
                } else if (m != null && !m.liveStart) Hint(s(R.string.d_location_unavailable))
                else if (people.isEmpty()) Hint(s(if (until == null) R.string.d_nobody_is_sharing_a_live_location_right_now
                    else R.string.d_waiting_for_location))
                for (person in people) {
                    val contact = contacts[person.contactId]
                    val name = contact?.displayName ?: person.geo.label(locale)
                    Row(Modifier.fillMaxWidth().clickable { camera.focus(person.geo); camera.dragged = true }
                        .heightIn(min = 65.dp).padding(horizontal = 16.dp, vertical = 7.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Avatar(name, contact?.color, contact?.profileImage, 42.dp)
                        Column(Modifier.weight(1f)) {
                            Text(name, fontSize = 16.sp, color = ink, fontWeight = FontWeight.Medium)
                            Text(updated(person, model.time), fontSize = 14.sp, color = secondary)
                        }
                        if (person.contactId == 1L && until != null)
                            Text(s(R.string.d_until_arg, DisplayTime.time(until, locale)), color = accent, fontSize = 13.sp)
                    }
                }
                if (until != null) ActionRow(s(R.string.d_stop_sharing_location), Icons.Outlined.StopCircle, danger = true) {
                    model.stop()
                }
            }
        }
    }
}
