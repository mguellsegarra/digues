package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import java.time.*
import java.util.Locale

class DialogsTest {
    private val direct = ChatListItem(12, "Ada", "#888888", "Single", freshMessageCounter = 4)
    private val group = direct.copy(id = 13, chatType = "Group", isGroup = true, isMuted = true)
    private val request = direct.copy(id = 14, isContactRequest = true)

    @Test fun explicitExclusionWinsAndExplicitInclusionBypassesTypeAndMuteFilters() {
        val folder = Folder("Trips", include = setOf("contacts"), exclude = setOf("muted", "read", "archived"),
            included = setOf(13L, 14L), excluded = setOf(14L))
        assertTrue(folder.valid)
        assertTrue(folder.matches(direct))
        assertFalse(folder.matches(direct.copy(isArchived = true)))
        assertFalse(folder.matches(direct.copy(freshMessageCounter = 0)))
        assertTrue(folder.matches(group))
        assertFalse(folder.matches(request))
        assertFalse(folder.matches(direct.copy(isSelfTalk = true)))
        assertFalse(folder.matches(direct.copy(isDeviceTalk = true)))
        assertFalse(Folder("Empty").valid)
    }

    @Test fun foldersUnderstandBroadcastsRequestsAndChatsAcrossArchive() {
        val list = Dialogs(3, listOf(direct), listOf(group, request), 5)
        val channels = Folder("News", include = setOf("channels"))
        assertTrue(channels.matches(group.copy(chatType = "OutBroadcast")))
        assertTrue(channels.matches(group.copy(chatType = "InBroadcast")))
        assertTrue(channels.matches(group.copy(chatType = "Mailinglist")))
        assertTrue(Folder("Other", include = setOf("nonContacts")).matches(request))
        assertEquals(group, list.byId[13])
        assertEquals(3, list.all.size)
    }

    @Test fun unreadDoesNotCountMutedChatsOrRequestsAndBadgesAreBounded() {
        assertEquals(4, unreadCount(listOf(direct, group, request)))
        assertEquals("", badge(0))
        assertEquals("", badge(-1))
        assertEquals("999", badge(999))
        assertEquals("999+", badge(1000))
        assertEquals("0:00", DisplayTime.duration(-5))
        assertEquals("1:01:05", DisplayTime.duration(3665))
    }

    @Test fun dialogDatesUseCalendarDaysAtDaylightSavingBoundary() {
        val zone = ZoneId.of("Europe/Madrid")
        val today = ZonedDateTime.of(2026, 3, 30, 0, 5, 0, 0, zone)
        fun label(whenSent: ZonedDateTime) = DisplayTime.dialog(whenSent.toInstant().toEpochMilli(), today, Locale.UK)
        assertEquals("00:05", label(today))
        assertEquals("Sun", label(today.minusMinutes(8)))
        assertEquals("Tue", label(today.minusDays(6)))
        assertEquals("23/03", label(today.minusDays(7)))
        assertEquals("30/03/25", label(today.minusYears(1)))
    }

    @Test fun peerStatusKeepsShortIntervalsRelativeAcrossMidnight() {
        val zone = ZoneId.of("Europe/Madrid")
        val now = Instant.parse("2026-03-29T22:05:00Z")
        fun status(ago: Long) = lastSeen(now.epochSecond - ago, now, zone, Locale.UK)
        assertEquals(Seen.Unknown, lastSeen(0, now, zone))
        assertEquals(Seen.JustNow, status(23))
        assertEquals(Seen.Minutes(6), status(360))
        assertEquals(Seen.Yesterday("23:05"), status(3600))
        assertTrue(status(48 * 3600) is Seen.Date)
        assertEquals(listOf(3600L to 1L, 60L to 1L), durationParts(3662))
    }

    @Test fun relayParsingAndGroupPermissionsAreBoundToTheContact() {
        val addresses = relayAddresses("a@example.org", "Verified\r\n\r\nRelays:\r\nA@EXAMPLE.ORG\r\nb@example.org\r\n\r\nOther")
        assertEquals(listOf("a@example.org", "b@example.org"), addresses)
        val info = ChatInfo(21, "Travel", "Group", "#999999", isEncrypted = true, selfInGroup = true)
        assertTrue(info.canInvite)
        assertFalse(info.copy(selfInGroup = false).canInvite)
        assertFalse(info.copy(isContactRequest = true).canInvite)
        assertFalse(info.copy(isEncrypted = false).editGroup)
        assertTrue(info.copy(chatType = "OutBroadcast").editGroup)
    }

    @Test fun reactionsRankByCountThenRecencyAndKeepMyExistingReaction() {
        val base = ProfileOptions()
        val p = Reactions.note(Reactions.note(Reactions.note(base, "❤️"), "🦄"), "🦄")
        val ranked = Reactions.ranked(p, "🐟")
        assertEquals(7, ranked.size)
        assertEquals("🦄", ranked.first())
        assertEquals("🐟", ranked.last())
        assertEquals("👍", Reactions.ranked(base).first())
        assertEquals(1, Reactions.ranked(Reactions.note(p, "❤")).count { Reactions.normalized(it) == "❤" })
    }

    @Test fun movieTimeDoesNotGrowOrShrinkWhilePlayingOrSeeking() {
        assertEquals("00:00 / 00:00", VideoClock(-1).label(-2))
        assertEquals("00:59 / 12:45", VideoClock(765).label(59))
        assertEquals("10:00 / 12:45", VideoClock(765).label(600))
        assertEquals("00:59:59 / 01:00:00", VideoClock(3600).label(3599))
        assertEquals("01:00:00 / 01:00:00", VideoClock(3600).label(3601))
        assertEquals("000:00:05 / 100:00:00", VideoClock(360000).label(5))
        val max = VideoClock(Long.MAX_VALUE)
        assertEquals(max.label(0).length, max.label(Long.MAX_VALUE).length)
    }
}
