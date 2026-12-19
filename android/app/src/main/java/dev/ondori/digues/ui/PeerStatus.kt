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
import android.icu.text.MeasureFormat
import android.icu.util.Measure
import android.icu.util.MeasureUnit
import androidx.compose.ui.res.pluralStringResource
import java.time.Instant
import java.util.Locale

@Composable
internal fun peerSubtitle(info: ChatInfo, contact: ContactInfo?): String? {
    if (info.isDeviceChat) return s(R.string.d_local_system_notices)
    if (info.isSelfTalk) return null
    if (info.isContactRequest) return s(R.string.d_contact_request)
    if (info.group || info.channel || info.chatType == "Mailinglist") {
        val n = info.contactIds?.size ?: return null
        return pluralStringResource(R.plurals.d_count_members, n, n)
    }
    return contact?.let { contactSubtitle(it) }
}

@Composable
internal fun contactSubtitle(contact: ContactInfo, list: Boolean = false): String {
    if (contact.isBot) return s(R.string.d_bot)
    if (contact.lastSeen <= 0) return if (list) contact.address else s(R.string.d_last_seen_a_long_time_ago)
    val time by produceState(Instant.now(), contact.lastSeen) {
        while (isActive) {
            value = Instant.now()
            delay((60 - Math.floorMod(value.epochSecond - contact.lastSeen, 60L)) * 1000)
        }
    }
    return when (val seen = lastSeen(contact.lastSeen, time, locale = appLocale())) {
        Seen.Unknown -> s(R.string.d_last_seen_a_long_time_ago)
        Seen.JustNow -> s(R.string.d_last_seen_just_now)
        is Seen.Minutes -> pluralStringResource(R.plurals.d_last_seen_count_minutes_ago, seen.value, seen.value)
        is Seen.Today -> s(if (list) R.string.d_last_seen_at_arg else R.string.d_last_seen_today_at_arg, seen.time)
        is Seen.Yesterday -> s(R.string.d_last_seen_yesterday_at_arg, seen.time)
        is Seen.Date -> s(R.string.d_last_seen_arg, seen.day)
    }
}

@Composable
internal fun durationLabel(seconds: Long): String {
    if (seconds <= 0) return s(R.string.d_off)
    val locale = appLocale()
    return remember(seconds, locale) { formatPeriod(locale, seconds) }
}

internal fun formatPeriod(locale: Locale, seconds: Long): String {
    val amounts = durationParts(seconds).map { (factor, value) ->
        Measure(value, when (factor) {
            31536000L -> MeasureUnit.YEAR
            604800L -> MeasureUnit.WEEK
            86400L -> MeasureUnit.DAY
            3600L -> MeasureUnit.HOUR
            60L -> MeasureUnit.MINUTE
            else -> MeasureUnit.SECOND
        })
    }
    return MeasureFormat.getInstance(locale, MeasureFormat.FormatWidth.WIDE).formatMeasures(*amounts.toTypedArray())
}
