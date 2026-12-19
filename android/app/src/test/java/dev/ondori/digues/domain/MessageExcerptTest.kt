package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*

internal class MessageExcerptTest {
    private val sender = ContactInfo(20, "Ada", "", "#ff0000")
    private fun message(text: String) = ChatMessage(42, 17, 20, text, 10, 5, 5, 5, sender, "Text")

    @Test fun collapseInsideNestedFormatKeepsTheOriginalSpoiler() {
        val long = "Notes\n||a secret **" + "answer ".repeat(440) + "here**||\nLast line"
        val body = TextBody.create(message(long), true, emptyList(), 0)
        val compact = requireNotNull(body.compact)
        assertFalse("secret" in compact.plain(true))
        assertFalse("answer" in compact.spoken())
        assertFalse("Last line" in compact.plain())
        assertTrue("answer" in compact.plain())
        assertTrue("Last line" in body.formatted.plain())
        assertEquals(body.formatted.plain().take(2999) + "…", compact.plain())
    }

    @Test fun tablePipesDoNotEraseTheSpoilerDelimitersInAChatSummary() {
        val summary = MessageMarkup.summary("Status | PR | Comment | |---|---| | 3 | ||secret|| | Done")
        assertFalse("secret" in summary)
        assertTrue("Comment" in summary && "Done" in summary)
    }

    @Test fun truncatedCoreTextNeverExposesAnUnclosedSpoiler() {
        val cut = "Here ||private text [...]"
        assertFalse("private" in MessageMarkup.preview(cut))
        assertFalse("private" in MessageMarkup.summary(cut))
        assertFalse("private" in message(cut).searchSnippet("private", false, emptyList()))
        assertEquals("Here ||literal", MessageMarkup.preview("Here ||literal"))
        assertTrue("public" in MessageMarkup.summary("||private|| public [...]"))
    }

    @Test fun longUnformattedLineStillConcealsItsSpoilers() {
        val long = "visible ||private" + "x".repeat(12_000) + "|| end"
        assertFalse("private" in MessageMarkup.preview(long))
        assertTrue(MessageMarkup.preview(long).endsWith(" end"))
        assertTrue("private" in MessageMarkup.format(long).plain())
    }

    @Test fun notificationsCollapseAfterParsingEvenWhenTheClosingDelimiterIsFarOutsideThePreview() {
        val text = "One ||secret " + "x".repeat(2400) + "|| two"
        assertFalse("secret" in notificationExcerpt(text))
        assertTrue(notificationExcerpt(text).endsWith("two"))
        assertEquals(511, notificationExcerpt("x".repeat(511) + "🥳").length)
    }

    @Test fun sharedLinksAndGlobalSnippetsNeverRevealAHiddenAddress() {
        val hidden = message("Details ||see https://example.net/private here|| then https://girona.cat")
        val links = listOf(hidden).sharedLinks(false, emptyList())
        assertEquals(listOf("https://girona.cat"), links.map { it.url })
        val snippet = hidden.searchSnippet("", false, emptyList(), true)
        assertTrue(snippet.startsWith("https://girona.cat"))
        assertFalse("private" in snippet)
    }
}
