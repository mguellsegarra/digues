package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import java.time.*
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.temporal.ChronoUnit
import java.util.Locale
import java.util.UUID
import kotlinx.serialization.Serializable

@Serializable
internal data class Folder(
    val title: String,
    val id: String = UUID.randomUUID().toString(),
    val include: Set<String> = emptySet(),
    val exclude: Set<String> = emptySet(),
    val included: Set<Long> = emptySet(),
    val excluded: Set<Long> = emptySet(),
    val color: Int? = null,
    val preset: String? = null,
    val pendingIncluded: Set<String> = emptySet(),
    val pendingExcluded: Set<String> = emptySet()
) {
    val valid get() = title.isNotBlank() && (include.isNotEmpty() || included.isNotEmpty() || pendingIncluded.isNotEmpty())

    fun containing(id: Long, include: Boolean): Folder =
        if (include) copy(included = included + id, excluded = excluded - id)
        else copy(excluded = excluded + id, included = included - id)

    fun matches(chat: ChatListItem): Boolean {
        if (chat.id in excluded) return false
        if (chat.id in included) return true
        if (chat.isMuted && "muted" in exclude || chat.freshMessageCounter == 0 && "read" in exclude ||
            chat.isArchived && "archived" in exclude) return false
        return include.any {
            when (it) {
                "contacts" -> chat.chatType == "Single" && !chat.isSelfTalk && !chat.isDeviceTalk && !chat.isContactRequest
                "nonContacts" -> chat.isContactRequest
                "groups" -> chat.chatType == "Group"
                "channels" -> chat.chatType in setOf("InBroadcast", "OutBroadcast", "Mailinglist")
                "muted" -> chat.isMuted
                "unmuted" -> !chat.isMuted
                else -> false
            }
        }
    }
}

internal object DisplayTime {
    private val clock = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT)
    private val weekday = DateTimeFormatter.ofPattern("EEE")
    private val date = DateTimeFormatter.ofPattern("dd/MM")
    private val year = DateTimeFormatter.ofPattern("dd/MM/yy")
    private val day = DateTimeFormatter.ofPattern("d MMMM")
    private val full = DateTimeFormatter.ofPattern("d MMMM yyyy")

    fun dialog(millis: Long, now: ZonedDateTime = ZonedDateTime.now(), locale: Locale = Locale.getDefault()): String {
        val stamp = Instant.ofEpochMilli(millis).atZone(now.zone)
        val days = ChronoUnit.DAYS.between(stamp.toLocalDate(), now.toLocalDate())
        val formatter = when {
            days == 0L -> clock
            days in 1..6 -> weekday
            stamp.year == now.year -> date
            else -> year
        }
        return formatter.withLocale(locale).format(stamp)
    }

    fun time(seconds: Long, locale: Locale = Locale.getDefault()) =
        clock.withLocale(locale).format(Instant.ofEpochSecond(seconds).atZone(ZoneId.systemDefault()))

    fun day(seconds: Long, locale: Locale = Locale.getDefault()) =
        day(Instant.ofEpochSecond(seconds).atZone(ZoneId.systemDefault()).toLocalDate(), locale)

    fun day(date: LocalDate, locale: Locale, today: LocalDate = LocalDate.now()): String =
        (if (date.year == today.year) day else full).withLocale(locale).format(date)

    fun duration(seconds: Long): String {
        val s = seconds.coerceAtLeast(0)
        return (if (s >= 3600) "${s / 3600}:" + (s / 60 % 60).toString().padStart(2, '0') else (s / 60).toString()) +
            ":" + (s % 60).toString().padStart(2, '0')
    }
}

internal class VideoClock(totalSeconds: Long) {
    private val total = totalSeconds.coerceAtLeast(0)
    private val hours = if (total >= 3600) (total / 3600).toString().length.coerceAtLeast(2) else 0
    private val end = stamp(total)

    private fun stamp(seconds: Long): String {
        val prefix = if (hours > 0) (seconds / 3600).toString().padStart(hours, '0') + ":" else ""
        return prefix + DisplayTime.duration(seconds % 3600).padStart(5, '0')
    }

    fun label(seconds: Long) = stamp(seconds.coerceIn(0, total)) + " / " + end
}

internal fun unreadCount(chats: List<ChatListItem>) =
    chats.sumOf { if (it.isMuted || it.isContactRequest) 0 else it.freshMessageCounter }

internal fun badge(value: Int): String = when {
    value <= 0 -> ""
    value > 999 -> "999+"
    else -> value.toString()
}

internal data class Dialogs(
    val accountId: Long,
    val main: List<ChatListItem>,
    val archive: List<ChatListItem>,
    val archiveUnread: Int,
) {
    val all = main + archive
    val unread = unreadCount(main)
    val byId = all.associateBy { it.id }
}

internal suspend fun CoreClient.loadDialogs(accountId: Long, previous: Dialogs? = null): Dialogs {
    suspend fun entries(flags: Int?): List<ChatListEntry> {
        val ids = getChatlistEntries(accountId, flags)
        val results = ids.chunked(100).flatMap { batch ->
            val records = getChatlistItemsByEntries(accountId, batch)
            batch.mapNotNull { id ->
                val row = records[id]
                if (row is ChatListEntry.Error || row == null) {
                    previous?.takeIf { it.accountId == accountId }?.byId?.get(id)?.let(ChatListEntry::Chat)
                } else row
            }
        }
        val summaries = results.mapNotNull { (it as? ChatListEntry.Chat)?.item }.filter {
            it.lastMessageType == "Webxdc" || it.lastMessageType == "Text" && it.summaryText2.isBlank()
        }
        val details = summaries.mapNotNull { it.lastMessageId }.chunked(80).flatMap { batch ->
            try {
                getMessages(accountId, batch).values.mapNotNull { (it as? MessageResult.Message)?.message }
            } catch (e: kotlinx.coroutines.CancellationException) { throw e }
            catch (_: Exception) { emptyList() }
        }.associateBy { it.id }
        return kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) {
            results.map { entry ->
                if (entry !is ChatListEntry.Chat) entry
                else {
                    val item = entry.item
                    val value = MessageMarkup.summary(item.summaryText2)
                    val last = details[item.lastMessageId]?.takeIf { it.chatId == item.id }
                    val warm = previous?.takeIf { it.accountId == accountId }?.byId?.get(item.id)
                        ?.takeIf { it.lastMessageId == item.lastMessageId }
                    ChatListEntry.Chat(item.copy(summaryText2 = value,
                        lastPlace = last?.hasLocation ?: (warm?.lastPlace == true),
                        lastPoll = if (last == null) warm?.lastPoll == true else
                            last.viewType == "Webxdc" && last.fileName?.startsWith("digues-poll-") == true))
                }
            }
        }
    }
    val rows = entries(null)
    val link = rows.filterIsInstance<ChatListEntry.ArchiveLink>().firstOrNull()
    val archive = if (link != null) entries(1).filterIsInstance<ChatListEntry.Chat>().map { it.item } else emptyList()
    return Dialogs(accountId, rows.filterIsInstance<ChatListEntry.Chat>().map { it.item }, archive, link?.freshMessageCounter ?: 0)
}

internal val ProfileOptions.folderOrder: List<Folder?> get() = buildList {
    addAll(folders.distinctBy { it.id })
    add(allChatsPosition.coerceIn(0, size), null)
}

internal fun ProfileOptions.orderFolders(order: List<Folder?>): ProfileOptions {
    require(order.count { it == null } == 1)
    val entries = order.filterNotNull()
    require(entries.map { it.id }.toSet().size == entries.size)
    return copy(folders = entries, allChatsPosition = order.indexOf(null))
}

internal fun ProfileOptions.withoutFolder(id: String) = orderFolders(folderOrder.filterNot { it?.id == id })

internal fun ProfileOptions.toggleChatInFolder(chat: ChatListItem, id: String, remove: Boolean = false) =
    copy(folders = folders.map { folder ->
        if (folder.id == id) folder.setMembership(chat, !remove && !folder.matches(chat)) else folder
    })

internal data class FolderBadge(val count: Int, val unmuted: Boolean)

internal data class FolderPage(val folder: Folder?, val rows: List<ChatListItem>) {
    val id = folder?.id ?: "main"
    val badge = if (folder == null) FolderBadge(0, false) else {
        val unread = rows.filter { it.freshMessageCounter > 0 }
        FolderBadge(unread.size, unread.any { !it.isMuted })
    }
}

internal fun Dialogs.folderPages(tabs: List<Folder?>, pinnedOrder: List<Long> = emptyList()): List<FolderPage> {
    val sorted = all.distinctBy(ChatListItem::id).sortedWith(
        compareByDescending<ChatListItem> { it.isPinned }.thenByDescending { it.lastUpdated ?: 0L }
    ).orderedPins(pinnedOrder)
    return tabs.map { folder -> FolderPage(folder, if (folder == null) main.orderedPins(pinnedOrder) else sorted.filter(folder::matches)) }
}

