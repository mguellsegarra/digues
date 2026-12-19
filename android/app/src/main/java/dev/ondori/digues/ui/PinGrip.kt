// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 1.3.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.ui

import androidx.compose.animation.core.*
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Icon
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import dev.ondori.digues.R

@Composable
internal fun PinGrip(visible: Boolean, badge: @Composable () -> Unit) {
    val progress by animateFloatAsState(if (visible) 1f else 0f,
        if (LocalStore.current.power.reduceMotion) snap() else tween(170, easing = LinearEasing), label = "grip")
    Box(Modifier.sizeIn(minWidth = 23.dp, minHeight = 23.dp), contentAlignment = Alignment.CenterEnd) {
        Box(Modifier.graphicsLayer { alpha = 1f - progress }) { badge() }
        if (progress > 0f) {
            Icon(painterResource(R.drawable.list_reorder), s(R.string.d_reorder),
                Modifier.size(23.dp).graphicsLayer { alpha = progress }, tint = secondary)
        }
    }
}
