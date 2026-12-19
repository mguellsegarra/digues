package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import java.time.*
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

internal sealed interface Seen {
    data object Unknown : Seen
    data object JustNow : Seen
    data class Minutes(val value: Int) : Seen
    data class Today(val time: String) : Seen
    data class Yesterday(val time: String) : Seen
    data class Date(val day: String) : Seen
}

internal fun lastSeen(timestamp: Long, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault(),
                      locale: Locale = Locale.getDefault()): Seen {
    if (timestamp <= 0) return Seen.Unknown
    val seconds = now.epochSecond - timestamp
    if (seconds < 60) return Seen.JustNow
    if (seconds < 3600) return Seen.Minutes((seconds / 60).toInt())
    val then = Instant.ofEpochSecond(timestamp).atZone(zone)
    val today = now.atZone(zone).toLocalDate()
    val clock = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale).format(then)
    return when (then.toLocalDate()) {
        today -> Seen.Today(clock)
        today.minusDays(1) -> Seen.Yesterday(clock)
        else -> Seen.Date(DateTimeFormatter.ofLocalizedDate(FormatStyle.SHORT).withLocale(locale).format(then))
    }
}

internal fun relayAddresses(primary: String, encryption: String?): List<String> {
    val block = encryption.orEmpty().replace("\r\n", "\n").substringAfterLast("\n\nRelays:\n", "")
    val relays = block.lineSequence().map { it.trim() }.takeWhile { it.isNotBlank() }
        .filter { '@' in it && it.none(Char::isWhitespace) }
    return (sequenceOf(primary.trim()) + relays).filter(String::isNotBlank).distinctBy { it.lowercase() }.toList()
}

internal enum class PeerPane(vararg val types: String) {
    Members, Media("Image", "Gif", "Video"), Files("File"), Music("Audio"), Voice("Voice"),
    Links("Text"), Apps("Webxdc"), Groups
}

internal data class SharedLink(val message: Long, val offset: Int, val url: String)

internal fun List<ChatMessage>.sharedLinks(clean: Boolean, filters: List<TrackingFilter>): List<SharedLink> = flatMap { message ->
    val value = if (clean && !message.isOutgoing && !message.isInfo) PastedLinkCleaner.clean(message.text, filters) else message.text
    MessageMarkup.webLinks(value).mapIndexed { index, url -> SharedLink(message.id, index, url) }
}

internal val ChatInfo.group get() = chatType == "Group"
internal val ChatInfo.channel get() = chatType == "OutBroadcast"
internal val ChatInfo.canRename get() = !isContactRequest && canSend != false && (channel || group && selfInGroup == true)
internal val ChatInfo.editGroup get() = canRename && (channel || isEncrypted)
internal val ChatInfo.canInvite get() = editGroup && !isDeviceChat && !isSelfTalk

internal val disappearingDurations = listOf(0L, 300L, 3600L, 86400L, 604800L, 3024000L, 31536000L)

internal fun durationParts(seconds: Long): List<Pair<Long, Long>> {
    var left = seconds
    return buildList {
        for (factor in listOf(31536000L, 604800L, 86400L, 3600L, 60L, 1L)) {
            if (left >= factor) {
                add(factor to left / factor)
                left %= factor
                if (size == 2) break
            }
        }
    }
}

internal suspend fun CoreClient.resolveMembers(account: Long, ids: List<Long>): List<ContactInfo> {
    val people = ids.distinct().chunked(80).flatMap { batch ->
        val contacts = rpc<Map<Long, ContactInfo>>("get_contacts_by_ids", account, batch)
        batch.map { id -> requireNotNull(contacts[id]) }
    }
    return people.sortedWith(compareBy<ContactInfo> { it.id != 1L }.thenBy { it.displayName.lowercase() })
}

internal suspend fun CoreClient.sharedGroups(account: Long, contact: Long): List<ChatListItem> {
    val ids = getChatlistEntries(account, contactId = contact)
    return ids.chunked(80).flatMap { batch ->
        val items = getChatlistItemsByEntries(account, batch)
        batch.mapNotNull { (items[it] as? ChatListEntry.Chat)?.item?.takeIf { it.chatType == "Group" } }
    }
}

internal suspend fun CoreClient.mute(key: ChatKey, seconds: Long?) {
    val option = when (seconds) {
        null -> mapOf("kind" to "Forever")
        0L -> mapOf("kind" to "NotMuted")
        else -> mapOf("kind" to "Until", "duration" to seconds)
    }
    command("set_chat_mute_duration", key.accountId, key.chatId, option)
}
