// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.ui

import androidx.annotation.StringRes
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.QrCodeScanner
import androidx.compose.runtime.getValue
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.layoutId
import androidx.compose.ui.unit.LayoutDirection
import dev.ondori.digues.R
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.ceil

// Match the integer gravity offsets of native rows for odd pixel differences.
private val verticalCenter = Alignment.Vertical { child, space -> (space - child) / 2 }

@Composable
private fun textCellIconAlignment(): Alignment.Vertical {
    val inset = with(LocalDensity.current) { ceil(7.dp.toPx()).toInt() }
    val top = with(LocalDensity.current) { ceil(2.dp.toPx()).toInt() + ceil(1.dp.toPx()).toInt() }
    return Alignment.Vertical { child, space -> (space - child - inset) / 2 + top }
}
internal val settingCenter = Alignment { child, space, _ ->
    IntOffset((space.width - child.width) / 2, (space.height - child.height) / 2)
}

internal enum class SettingColor(val top: Color, val bottom: Color) {
    Blue(Color(0xFF1CA5ED), Color(0xFF1488E1)),
    Sky(Color(0xFF1CA5ED), Color(0xFF1387E1)),
    Cobalt(Color(0xFF4F85F6), Color(0xFF3568E8)),
    Orange(Color(0xFFF09F1B), Color(0xFFE18A11)),
    Tangerine(Color(0xFFF28B31), Color(0xFFE26314)),
    Green(Color(0xFF55CA47), Color(0xFF27B434)),
    Red(Color(0xFFF45255), Color(0xFFDF3955)),
    Cyan(Color(0xFF32C0CE), Color(0xFF1D9CC6)),
    Purple(Color(0xFFC46EF4), Color(0xFF9F55DF)),
    Gray(Color(0xFF8699AA), Color(0xFF6E8397))
}

@Composable
internal fun settingDp(value: Number): Dp = with(LocalDensity.current) { ceil(value.toFloat() * density).toDp() }

internal val compactSettingText = TextStyle(letterSpacing = 0.sp, platformStyle = PlatformTextStyle(includeFontPadding = false))
internal val settingText = TextStyle(letterSpacing = 0.sp, platformStyle = PlatformTextStyle(includeFontPadding = true))

@Composable
internal fun ProfileSection(@StringRes title: Int, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().padding(horizontal = settingDp(12))
        .clip(RoundedCornerShape(settingDp(16))).background(colors.surface)) {
        SettingHeading(s(title))
        content()
    }
}

@Composable
internal fun SettingCell(
    @StringRes title: Int,
    palette: SettingColor,
    icon: Painter,
    detail: String? = null,
    checked: Boolean? = null,
    trailing: (@Composable () -> Unit)? = null,
    onClick: () -> Unit
) {
    val tap = if (checked == null) Modifier.clickable(role = Role.Button, onClick = onClick)
        else Modifier.toggleable(checked, role = Role.Switch) { onClick() }
    val space = settingDp(18)
    val night = dark
    Row(Modifier.fillMaxWidth().then(tap).heightIn(min = settingDp(if (detail.isNullOrEmpty()) 50 else 60))
        .padding(start = space, end = settingDp(20)), verticalAlignment = verticalCenter) {
        Box(Modifier.size(settingDp(28)).drawWithCache {
            val r = CornerRadius(ceil(10.dp.toPx()))
            val gradient = Brush.verticalGradient(listOf(palette.top, palette.bottom))
            val border = if (night) Brush.verticalGradient(listOf(Color(0x4DFFFFFF), Color.Transparent, Color(0x1AFFFFFF))) else null
            val stroke = Stroke(ceil(1.dp.toPx()))
            val inset = Offset(stroke.width / 2, stroke.width / 2)
            val bounds = Size(size.width - stroke.width, size.height - stroke.width)
            onDrawBehind {
                drawRoundRect(gradient, cornerRadius = r)
                if (border != null) drawRoundRect(border, inset, bounds, r, style = stroke)
            }
        }, contentAlignment = settingCenter) {
            Icon(icon, null, Modifier.size(settingDp(24)), tint = Color.White)
        }
        Column(Modifier.weight(1f).padding(start = space, end = if (checked != null || trailing != null) space else 0.dp)
            .padding(vertical = 5.dp)) {
            Text(s(title), style = settingText, fontSize = 16.sp, color = ink)
            if (!detail.isNullOrEmpty()) Text(detail, Modifier.padding(top = settingDp(4)),
                style = settingText, fontSize = 13.sp, color = secondary)
        }
        if (checked != null) SettingSwitch(checked)
        trailing?.invoke()
    }
}

@Composable
internal fun SettingHeading(title: String) {
    Box(Modifier.padding(horizontal = settingDp(20)).padding(top = settingDp(7))
        .heightIn(min = settingDp(33)), contentAlignment = Alignment.CenterStart) {
        Text(title, Modifier.semantics { heading() }, style = settingText, fontSize = 14.sp,
            fontWeight = FontWeight.Medium, color = accent)
    }
}

@Composable
internal fun SettingsAction(
    title: String, icon: ImageVector?, detail: String?, danger: Boolean,
    trailing: (@Composable () -> Unit)?, modifier: Modifier, onClick: (() -> Unit)?
) {
    val inset = if (icon != null) 71 else 21
    val space = settingDp(21)
    val color = if (danger) colors.error else ink
    val tap = if (onClick == null) Modifier else Modifier.clickable(role = Role.Button, onClick = onClick)
    Row(modifier.layoutId(CellInset(inset, if (detail == null) 50 else 64)).fillMaxWidth().then(tap)
        .heightIn(min = settingDp(if (detail == null) 50 else 64))
        .padding(start = space, end = settingDp(22), top = settingDp(5), bottom = settingDp(5)),
        verticalAlignment = verticalCenter) {
        if (icon != null) {
            val tint = if (danger) color else if (dark) secondary else ink
            val resource = when (icon) {
                Icons.Outlined.Add -> R.drawable.msg_add
                Icons.Outlined.QrCodeScanner -> R.drawable.msg_qr_scan
                else -> null
            }
            Box(Modifier.width(settingDp(inset) - space).align(textCellIconAlignment()), contentAlignment = Alignment.CenterStart) {
                if (resource != null) Icon(artworkPainter(resource, icon), null, Modifier.size(settingDp(24)), tint = tint)
                else Icon(icon, null, Modifier.size(settingDp(24)), tint = tint)
            }
        }
        Column(Modifier.weight(1f).padding(end = if (trailing != null) settingDp(10) else 0.dp)) {
            Text(title, style = if (icon != null && detail == null) compactSettingText else settingText,
                fontSize = 16.sp, color = color)
            if (detail != null) Text(detail, Modifier.padding(top = settingDp(2)), style = settingText, fontSize = 13.sp,
                color = secondary)
        }
        trailing?.invoke()
    }
}

@Composable
internal fun SettingSwitch(value: Boolean) {
    val progress by animateFloatAsState(if (value) 1f else 0f, tween(200, easing = EaseBoth), label = "switch")
    val off = if (dark) Color(0xFF715B6C) else Color(0xFFA6ADB3)
    val on = accent
    val thumb = colors.surface
    Canvas(Modifier.size(settingDp(37), settingDp(20))) {
        val tint = lerp(off, on, progress)
        val p = if (layoutDirection == LayoutDirection.Ltr) progress else 1f - progress
        val width = ceil(31.dp.toPx())
        val left = ((size.width - width) / 2f).toInt().toFloat()
        val point = Offset(left + ceil(7.dp.toPx()) + (ceil(17.dp.toPx()) * p).toInt(), center.y.toInt().toFloat())
        val radius = 7.dp.toPx()
        drawRoundRect(tint, Offset(left, center.y - radius), Size(width, 2 * radius), CornerRadius(radius))
        drawCircle(tint, 10.dp.toPx(), point)
        drawCircle(thumb, ceil(8.dp.toPx()), point)
    }
}
