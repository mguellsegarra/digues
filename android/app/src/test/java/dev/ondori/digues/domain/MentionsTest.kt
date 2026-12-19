package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*

class MentionsTest {
    private val group = MentionRoster(listOf(ContactInfo(1, "Marc", "me@example.org", ""),
        ContactInfo(10, "Ann", "ann@example.org", ""), ContactInfo(11, "Ann Marie", "am@example.org", ""),
        ContactInfo(12, "", "bob@example.org", "")))

    private fun message(from: Long, text: String) = ChatMessage(42, 18, from, text, if (from == 1L) 26 else 10,
        123, 123, 123, ContactInfo(from, "M", "m@example.org", ""), "Text")

    @Test fun queriesRespectUtf16CaretsAndAddressSeparators() {
        assertEquals(MentionQuery(3, 6, "an"), MentionRoster.query("hi @an", 6))
        assertEquals(MentionQuery(3, 7, "Ann"), MentionRoster.query("👋 @Ann!", 7))
        assertEquals("ann@exa", MentionRoster.query("@ann@exa", 8)?.text)
        assertNull(MentionRoster.query("email@an", 8))
        assertNull(MentionRoster.query("@ann hi", 7))
        assertNull(MentionRoster.query("@ann", 5))
    }

    @Test fun matchesTheLongestNameAndAddressesWithoutMistakingWordJoiners() {
        assertEquals(listOf(10L, 11L, 12L), group.suggestions("").map { it.id })
        assertEquals(11L, group.suggestions("mar").single().id)
        assertEquals(12L, group.suggestions("bob@").single().id)
        assertEquals(listOf(11L, 10L), group.spans("@Ann Marie hi @ANN.").map { it.contact.id })
        assertEquals(listOf(12L, 1L), group.spans("cc @bob@example.org, @Marc").map { it.contact.id })
        assertTrue(group.spans("@ann-other x@Ann @Ann++ @Ann.foo @ann_e").isEmpty())
    }

    @Test fun usageIsPerProfileAndUsesOutgoingHistoryAsBaseline() {
        val history = MentionUsage.history(listOf(message(10, "@Ann @Ann @Ann"), message(1, "@Ann Marie"),
            message(1, "@Ann Marie hi @Marc"), message(1, "@Ann")), group)
        val items = listOf("search-gif", "search-pic", "member-10", "member-11")
        assertEquals("member-11", MentionUsage().rank(items, history) { it }.first())
        val saved = MentionUsage().sent("@Ann hi", group, history).used("search-pic")
        assertEquals(listOf("member-10", "member-11", "search-pic", "search-gif"), saved.rank(items, history) { it })
        val options = UserOptions(profiles = mapOf(1L to ProfileOptions(mentions = saved)))
        assertTrue(options.profile(2).mentions.counts.isEmpty())
        assertFalse("member-1" in history.counts)
    }

    @Test fun parsesCommandsFromBotStatusAndConversationsAndSuppressesDuplicates() {
        val bot = ContactInfo(5, "Robot", "r@example.org", "", status = "Digues\n/start - Comença\n/pack: Tria un paquet\n/help\nnot /here")
        val commands = BotCommands.commands(listOf(bot), listOf(message(1, "/pack cats /ignored"),
            message(5, "Try /Start /share or /help. See https://x.org/path and a/b"),
            message(7, "/notabot"), message(1, "hello /nope")))
        assertEquals(listOf("start", "pack", "help", "share"), commands.map { it.name })
        assertEquals("Tria un paquet", commands[1].description)
        assertEquals("Comença", BotCommands.suggestions("/STA", commands).single().description)
        assertTrue(BotCommands.suggestions("/start now", commands).isEmpty())
        val text = "Tap /stickers or /help."
        assertEquals(listOf("/stickers", "/help"), BotCommands.spans(text).map { text.substring(it.first) })
    }

    @Test fun inlineSearchOnlyAcceptsDedicatedPrefixesAndPublicMedia() {
        assertEquals(listOf("gif", "pic"), InlineQuery.suggestions("@"))
        assertEquals(InlineQuery("gif", "one two"), InlineQuery.parse("@GIF one two"))
        assertNull(InlineQuery.parse("a @pic photo"))
        assertNull(InlineQuery.parse("@gif"))
        val page = InlineSearch.parse(SearchProvider.Openverse,
            """{"results":[{"id":"a","thumbnail":"https://api.openverse.org/a","width":120,"height":120},{"id":"b","thumbnail":"https://evil.org/b"}],"page_count":2}""", 1)
        assertEquals("https://api.openverse.org/a?full_size=true", page.items.single().original)
        assertEquals(2, page.next)
        val gif = InlineSearch.parse(SearchProvider.Giphy,
            """{"data":[{"id":1,"images":{"fixed_height":{"url":"https://127.0.0.1/x"}}}]}""", 0)
        assertTrue(gif.items.isEmpty())
    }
}
