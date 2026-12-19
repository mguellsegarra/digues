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
import android.provider.Settings
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import dev.ondori.digues.location.*
import dev.ondori.digues.media.AttachmentDraft
import kotlin.math.roundToInt

@Composable
internal fun LocationPicker(draft: AttachmentDraft) {
    val context = LocalContext.current
    val activity = LocalActivity.current
    val c = draft.c
    val model = c.locations
    val camera = remember { MapCamera(MapPosition(Geo(20.0, 0.0), 1.0)) }
    var fix by remember { mutableStateOf<LocationFix?>(null) }
    var allowed by remember { mutableStateOf(context.hasLocations()) }
    var durations by remember { mutableStateOf(false) }
    var denied by remember { mutableStateOf(false) }
    var attempt by remember { mutableIntStateOf(0) }
    var active by remember { mutableStateOf(true) }
    var unavailable by remember { mutableStateOf(false) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        allowed = context.hasLocations()
        denied = !allowed
    }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) {
        allowed = context.hasLocations()
        if (allowed) denied = false
        active = true
    }
    LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) { active = false }
    LaunchedEffect(Unit) { if (!allowed) permission.launch(locationPermissions) }
    LaunchedEffect(allowed, active, attempt) {
        if (!allowed || !active) return@LaunchedEffect
        unavailable = false
        try {
            context.locationUpdates().collect { position ->
                if (position.time >= (fix?.time ?: 0L)) {
                    fix = position
                    if (!camera.dragged) camera.focus(position.point)
                }
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) { unavailable = true }
    }
    val current = fix
    val selected = camera.dragged && (current == null || current.point.distance(camera.position.center) > 30)
    val locale = appLocale()
    val until = model.until
    fun locate() {
        if (!allowed) {
            permission.launch(locationPermissions)
        } else {
            camera.dragged = false
            if (current != null) camera.focus(current.point) else attempt++
        }
    }
    Column(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxWidth().weight(1f)) {
            MapCanvas(c.account, camera, Modifier.fillMaxSize(), interactive = true, choosing = true)
            Surface(Modifier.align(Alignment.BottomStart).padding(10.dp), shape = CircleShape, shadowElevation = 3.dp) {
                Tool(Icons.Outlined.MyLocation, R.string.d_show_my_location, tint = if (selected) secondary else accent) { locate() }
            }
        }
        val destination = if (selected) camera.position.center else current?.point
        val detail = when {
            selected -> camera.position.center.label(locale)
            denied -> s(R.string.d_location_access_is_off)
            unavailable -> s(R.string.d_location_unavailable)
            current != null -> s(R.string.d_accurate_to_arg, android.icu.text.MeasureFormat.getInstance(locale,
                android.icu.text.MeasureFormat.FormatWidth.SHORT).format(
                android.icu.util.Measure(current.accuracy.roundToInt(), android.icu.util.MeasureUnit.METER)))
            else -> s(R.string.d_locating)
        }
        Column(Modifier.heightIn(max = viewportSize().height * .32f)
            .verticalScroll(rememberScrollState())) {
            LocationAction(if (selected) s(R.string.d_send_selected_location) else s(R.string.d_send_my_current_location),
                detail, accent, Icons.Outlined.LocationOn) {
                if (destination != null) draft.sendPlace(destination) else locate()
            }
            if (until != null) LocationAction(s(R.string.d_stop_sharing_live_location), s(R.string.d_until_arg, DisplayTime.time(until, locale)),
                colors.error, Icons.Outlined.StopCircle) { model.stop() }
            else LocationAction(s(R.string.d_share_my_live_location), s(R.string.d_updated_in_real_time_as_you_move),
                Color(0xFF31B66A), Icons.Outlined.ShareLocation) {
                if (allowed && !unavailable) durations = true else locate()
            }
            if (denied || unavailable) {
                TextButton({
                    val intent = if (denied) Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.fromParts("package", context.packageName, null)) else Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS)
                    c.store.action { activity?.startActivity(intent) }
                }, modifier = Modifier.padding(horizontal = 10.dp)) { Text(s(R.string.d_allow_location_access_in_settings)) }
                Hint(s(R.string.d_digues_can_still_send_a_place_you_pick_on_the_map))
            }
        }
    }
    if (durations) AlertDialog(onDismissRequest = { durations = false }, title = {
        Text(s(R.string.d_share_your_live_location_for), fontSize = 20.sp)
    }, text = {
        Column {
            for ((seconds, label) in listOf(900 to R.string.d_15_minutes, 3600 to R.string.d_1_hour, 28800 to R.string.d_8_hours))
                ActionRow(s(label)) {
                    durations = false
                    draft.startLive(seconds)
                }
        }
    }, confirmButton = { TextButton({ durations = false }) { Text(s(R.string.d_cancel)) } })
}

@Composable
private fun LocationAction(title: String, detail: String, tint: Color, icon: androidx.compose.ui.graphics.vector.ImageVector,
                           action: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = action).heightIn(min = 66.dp).padding(horizontal = 15.dp, vertical = 7.dp),
        horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(42.dp).background(tint, CircleShape), contentAlignment = Alignment.Center) {
            Icon(icon, null, tint = Color.White)
        }
        Column {
            Text(title, fontSize = 16.sp, color = if (tint == colors.error) tint else accent, fontWeight = FontWeight.Medium)
            Text(detail, fontSize = 14.sp, color = secondary)
        }
    }
}
