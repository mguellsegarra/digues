// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.ViewCompat
import dev.ondori.digues.Profile
import dev.ondori.digues.ProfileDraft
import dev.ondori.digues.R
import dev.ondori.digues.domain.ProfileCollapse
import kotlin.math.abs
import kotlin.math.ceil

@Composable
private fun rememberCollapse(): ProfileCollapse {
    val view = LocalView.current
    val density = LocalDensity.current
    val status = WindowInsets.statusBars.getTop(density)
    return remember(view, density, status, LocalConfiguration.current) {
        fun dp(n: Float) = ceil(density.density * n)
        val hole = ViewCompat.getRootWindowInsets(view)?.displayCutout?.boundingRects?.firstOrNull {
            view.width < view.height && it.top <= status && abs(it.exactCenterX() - view.width / 2f) <= dp(2f) &&
                (it.width() <= dp(32f) || it.width() <= it.height())
        }
        ProfileCollapse(
            status + dp(12f) + dp(11f) + dp(120f) / 2, hole?.exactCenterY() ?: -dp(16f),
            dp(90f), hole?.let { ceil(it.width() / 2f) } ?: dp(24f)
        )
    }
}

@Composable
internal fun SettingsFrame(
    scroll: ScrollState, back: (() -> Unit)?, editing: Boolean, qr: () -> Unit,
    edit: () -> Unit, canSave: Boolean, save: () -> Unit,
    profile: @Composable (ProfileCollapse) -> Unit, content: @Composable ColumnScope.() -> Unit
) {
    val motion = !LocalStore.current.power.reduceMotion
    val collapse = rememberCollapse()
    val density = LocalDensity.current
    val barHeight = settingDp(56)
    val margin = settingDp(12)
    var headHeight by remember(density) { mutableIntStateOf(with(density) { 188.dp.roundToPx() }) }
    val topLimit = with(density) { (barHeight - margin).roundToPx() }
    val showTitle by remember(scroll, topLimit, density) { derivedStateOf { scroll.value > headHeight - topLimit } }
    val titleAlpha by animateFloatAsState(if (showTitle) 1f else 0f,
        if (motion) tween(420, easing = EaseOut) else snap(), label = "settings title")
    val base = colors.background
    val fade = remember(base) { Brush.verticalGradient(0f to base, .72f to base, .82f to base.copy(.86f), 1f to Color.Transparent) }

    LaunchedEffect(scroll, editing) { if (editing) scroll.scrollTo(0) }
    // Snapping after focus scrolling can repeatedly push the requested row out of view.
    val snapAvatar = remember(scroll, collapse, motion, editing) {
        object : NestedScrollConnection {
            override suspend fun onPostFling(consumed: Velocity, available: Velocity): Velocity {
                if (motion && !editing) {
                    collapse.settle(scroll.value)?.takeIf { it <= scroll.maxValue }?.let { end ->
                        scroll.animateScrollTo(end, tween(250, easing = EaseOut))
                    }
                }
                return Velocity.Zero
            }
        }
    }

    GlassSource { capture ->
        Box(Modifier.fillMaxSize().background(base).navigationBarsPadding().imePadding()) {
            Column(Modifier.fillMaxSize().then(capture).nestedScroll(snapAvatar)
                .verticalScroll(scroll).statusBarsPadding().padding(top = margin)) {
                Box(Modifier.fillMaxWidth().onSizeChanged { headHeight = it.height }) { profile(collapse) }
                Column(verticalArrangement = Arrangement.spacedBy(margin), content = content)
            }
            Spacer(Modifier.fillMaxWidth().graphicsLayer { alpha = titleAlpha }.background(fade)
                .statusBarsPadding().height(barHeight + 10.dp))
            Box(Modifier.fillMaxWidth().statusBarsPadding().height(barHeight), contentAlignment = Alignment.Center) {
                val diameter = settingDp(46)
                val qrAtStart = back == null
                val side = if (editing || qrAtStart) settingDp(64) else settingDp(110)
                if (titleAlpha > 0) Text(s(R.string.d_settings),
                    Modifier.padding(horizontal = side).graphicsLayer { alpha = titleAlpha }.semantics { heading() },
                    style = settingText, fontSize = 18.sp, fontWeight = FontWeight.Medium, color = ink,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
                GlassPanel(Modifier.align(Alignment.CenterStart).padding(start = settingDp(6)).size(diameter)) {
                    if (back != null) PanelButton(Icons.AutoMirrored.Outlined.ArrowBack, R.string.d_back,
                        Modifier.fillMaxSize(), onClick = back)
                    else PanelButton(Icons.Outlined.QrCode2, R.string.d_qr_code, Modifier.fillMaxSize(), onClick = qr)
                }
                GlassPanel(Modifier.align(Alignment.CenterEnd).padding(end = settingDp(10))) {
                    Row {
                        if (editing) PanelButton(Icons.Outlined.Check, R.string.d_done,
                            Modifier.size(diameter), tint = accent, enabled = canSave, onClick = save)
                        else {
                            if (!qrAtStart) PanelButton(Icons.Outlined.QrCode2, R.string.d_qr_code, Modifier.size(diameter), onClick = qr)
                            PanelButton(Icons.Outlined.Edit, R.string.d_edit, Modifier.size(diameter), onClick = edit)
                        }
                    }
                }
            }
        }
    }
}

@Composable
internal fun ProfileHeading(
    profile: Profile, editor: ProfileDraft?, scroll: ScrollState, collapse: ProfileCollapse,
    enabled: Boolean, showProfiles: () -> Unit, changePhoto: () -> Unit, copyAddress: () -> Unit,
    fields: @Composable ColumnScope.() -> Unit
) {
    val size = settingDp(90)
    val profileLabel = s(if (editor == null) R.string.d_profiles else R.string.d_change_photo)
    val avatarClick = if (editor == null) showProfiles else changePhoto
    Column(Modifier.fillMaxWidth().heightIn(min = settingDp(188)).padding(horizontal = 16.dp).padding(bottom = 10.dp),
        horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.fillMaxWidth().height(settingDp(126.333f))) {
            Box(Modifier.align(Alignment.TopCenter).padding(top = settingDp(26)).size(size).graphicsLayer {
                val shown = collapse.visible(scroll.value)
                alpha = if (shown <= 0f) 0f else 1f
                scaleX = collapse.scale(shown)
                scaleY = scaleX
            }) {
                Avatar(editor?.name ?: profile.name, profile.color, if (editor != null) editor.photo else profile.photo, size,
                    modifier = Modifier.clip(CircleShape).semantics { contentDescription = profileLabel }
                        .clickable(enabled, role = Role.Button, onClick = avatarClick))
                val visible by remember(scroll, collapse) { derivedStateOf { collapse.visible(scroll.value) > .75f } }
                if (visible && editor == null) {
                    Box(Modifier.offset(settingDp(60), settingDp(60)).size(settingDp(34))
                        .graphicsLayer { alpha = collapse.cameraAlpha(collapse.visible(scroll.value)) }
                        .clip(CircleShape).background(colors.background).clickable(enabled, role = Role.Button, onClick = changePhoto)
                        .padding(settingDp(2)).background(accent, CircleShape), contentAlignment = Alignment.Center) {
                        Icon(artworkPainter(R.drawable.profile_camera, Icons.Outlined.PhotoCamera), s(R.string.d_change_photo), Modifier.size(settingDp(22)),
                            tint = colors.onPrimary)
                    }
                }
            }
        }
        if (editor == null) {
            Text(profile.name, Modifier.heightIn(min = settingDp(29.667f)).semantics { heading() },
                style = settingText, fontSize = 22.sp, fontWeight = FontWeight.Medium, color = ink,
                textAlign = TextAlign.Center, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (profile.address.isNotBlank()) Text(profile.address, Modifier.clickable(onClick = copyAddress),
                style = settingText, fontSize = 13.sp, color = secondary, textAlign = TextAlign.Center)
            profile.bio?.takeIf { it.isNotBlank() }?.let {
                Text(it, Modifier.padding(top = 5.dp), color = ink, fontSize = 15.sp,
                    lineHeight = 19.sp, textAlign = TextAlign.Center)
            }
        } else fields()
    }
}
