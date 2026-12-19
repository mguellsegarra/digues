package dev.ondori.digues.domain

import kotlinx.serialization.Serializable

@Serializable
internal data class AppPin(
    val token: String,
    val appId: String,
    val name: String,
    val filename: String = "",
    val summary: String? = null,
    val icon: String = ""
) {
    val isPoll get() = appId == POLL_ID
    val tab get() = if (isPoll) "poll" else "app-$token"
    val valid get() = isPoll || token.matches(Regex("[a-f0-9-]{36}")) &&
        AppArchive.validPath(filename) && '/' !in filename && filename.endsWith(".xdc", true)

    companion object {
        const val POLL_ID = "digues-poll"
        val poll = AppPin("poll", POLL_ID, "")
        const val LIMIT = 3

        fun place(pins: List<AppPin>, addition: AppPin, replacing: String?): List<AppPin>? {
            if (!addition.valid || pins.any { it.appId == addition.appId && it.token != replacing }) return null
            if (replacing == null) return (pins + addition).takeIf { it.size <= LIMIT }
            if (pins.none { it.token == replacing }) return null
            return pins.map { if (it.token == replacing) addition else it }
        }
    }
}
