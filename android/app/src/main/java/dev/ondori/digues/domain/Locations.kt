package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import java.util.Locale
import kotlin.math.*

internal data class Geo(val latitude: Double, val longitude: Double) {
    val valid get() = latitude in -90.0..90.0 && longitude in -180.0..180.0
    fun label(locale: Locale = Locale.getDefault()) = String.format(locale, "%.5f, %.5f", latitude, longitude)
    fun distance(to: Geo): Double {
        val lat1 = Math.toRadians(latitude)
        val lat2 = Math.toRadians(to.latitude)
        val dy = sin((lat2 - lat1) / 2)
        val dx = sin(Math.toRadians(to.longitude - longitude) / 2)
        val a = dy * dy + cos(lat1) * cos(lat2) * dx * dx
        return 12_742_000 * asin(sqrt(a.coerceIn(0.0, 1.0)))
    }
    fun data(): MessageData {
        require(valid)
        return MessageData(text = "", location = listOf(latitude, longitude))
    }
}

internal data class LocationFix(val point: Geo, val time: Long, val accuracy: Double) {
    fun useful(previous: LocationFix?): Boolean = point.valid && accuracy >= 0 && accuracy < 500 &&
        (previous == null || time >= previous.time && (time - previous.time >= 30 || previous.point.distance(point) >= 10))
}

internal val ChatMessage.liveStart get() = systemMessageType == "LocationStreamingEnabled"
internal val ChatMessage.place get() = liveStart || (viewType == "Text" && hasLocation)
internal val LocationPoint.geo get() = Geo(latitude, longitude)

internal data class LocationHistory(
    val chat: ChatKey, val recent: List<LocationPoint> = emptyList(), val places: Map<Long, LocationPoint> = emptyMap()
) {
    fun merge(points: List<LocationPoint>, now: Long): LocationHistory {
        val valid = points.filter { it.chatId == chat.chatId && it.geo.valid }
        return copy(
            recent = valid.filter { !it.isIndependent && it.timestamp >= now - DAY }.sortedByDescending { it.timestamp },
            places = places + valid.filter { it.isIndependent && it.msgId > 0 }.associateBy { it.msgId }
        )
    }

    fun live(sharing: Boolean, now: Long) = recent.filter {
        (sharing || it.contactId != 1L) && now - it.timestamp < STALE
    }.distinctBy { it.contactId }

    fun latest(contactId: Long, since: Long) = recent.firstOrNull { it.contactId == contactId && it.timestamp >= since }
    fun track(contactId: Long, since: Long) = recent.filter { it.contactId == contactId && it.timestamp >= since }.asReversed()
    fun point(message: ChatMessage) = if (message.liveStart) latest(message.fromId, message.timestamp - 60) else places[message.id]

    fun people(focused: ChatMessage?, sharing: Boolean, now: Long): List<LocationPoint> {
        val shown = live(sharing, now)
        if (focused?.liveStart != true || shown.any { it.contactId == focused.fromId }) return shown
        return shown + listOfNotNull(point(focused))
    }

    companion object {
        const val STALE = 900L
        const val DAY = 86400L
        fun since(contact: Long, focused: ChatMessage?, rows: List<MessageGroup>): Long {
            val first = focused?.takeIf { it.fromId == contact && it.liveStart }
                ?: rows.asSequence().flatMap { it.messages.asSequence() }.firstOrNull { it.liveStart && it.fromId == contact }
            return first?.let { it.timestamp - 60 } ?: 0L
        }
    }
}

internal data class MapTile(val level: Int, val column: Int, val row: Int)
internal data class TileRect(val tile: MapTile, val x: Int, val y: Int, val width: Int, val height: Int)

/** Web Mercator with wrapping at the date line. Coordinates within the world use the range 0..1. */
internal data class MapPosition(val center: Geo, val zoom: Double) {
    val level get() = floor(zoom).toInt().coerceIn(1, 19)
    val x get() = (center.longitude + 180.0) / 360.0
    val y get() = (1 - asinh(tan(Math.toRadians(center.latitude.coerceIn(-MAX_LAT, MAX_LAT)))) / PI) / 2
    private fun world(tilePixels: Double) = tilePixels * 2.0.pow(zoom)

    fun move(dx: Double, dy: Double, scale: Double, pivotX: Double, pivotY: Double, tilePixels: Double): MapPosition {
        val z = (zoom + log2(scale.coerceIn(.1, 10.0))).coerceIn(1.0, 19.0)
        val old = world(tilePixels)
        val next = tilePixels * 2.0.pow(z)
        val nx = x + (pivotX - dx) / old - pivotX / next
        val ny = (y + (pivotY - dy) / old - pivotY / next).coerceIn(0.0, 1.0)
        return MapPosition(Geo(Math.toDegrees(atan(sinh(PI * (1 - 2 * ny)))), (nx - floor(nx)) * 360 - 180), z)
    }

    fun offset(at: Geo, tilePixels: Double): Pair<Float, Float> {
        val point = MapPosition(at, zoom)
        val dx = point.x - x
        val factor = world(tilePixels)
        return ((dx - round(dx)) * factor).toFloat() to ((point.y - y) * factor).toFloat()
    }

    fun visible(width: Int, height: Int, tilePixels: Double): List<TileRect> {
        if (width <= 0 || height <= 0 || tilePixels < 1) return emptyList()
        val n = 1 shl level
        val pixels = world(tilePixels) / n
        val left = x * n - width * .5 / pixels
        val top = y * n - height * .5 / pixels
        return buildList {
            for (row in floor(top).toInt().coerceAtLeast(0) until ceil(top + height / pixels).toInt().coerceAtMost(n)) {
                val y1 = ((row - top) * pixels).roundToInt()
                val y2 = ((row + 1 - top) * pixels).roundToInt()
                for (column in floor(left).toInt() until ceil(left + width / pixels).toInt()) {
                    val x1 = ((column - left) * pixels).roundToInt()
                    val x2 = ((column + 1 - left) * pixels).roundToInt()
                    add(TileRect(MapTile(level, Math.floorMod(column, n), row), x1, y1, x2 - x1, y2 - y1))
                }
            }
        }
    }

    companion object { const val MAX_LAT = 85.05112878 }
}
