package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
internal class EmojiCatalogTest {
    @Test fun allSharedUnicodeGroupsKeepTheirOrderAndSequences() {
        assertEquals(listOf(555, 159, 131, 85, 218, 264, 224, 270), EmojiCategory.entries.map { it.emoji.size })
        assertEquals(1906, EmojiCatalog.symbols.toSet().size)
        assertEquals("😀", EmojiCatalog.symbols.first())
        assertTrue("🇯🇵" in EmojiCategory.FLAGS.emoji)
        assertTrue("🏳️‍🌈" in EmojiCategory.FLAGS.emoji)
        assertTrue("❤️‍🔥" in EmojiCategory.SMILEYS.emoji)
    }

    @Test fun unicodeWordsMatchByPrefixInAnyOrderAndEmojiCanBePasted() {
        val words = EmojiCatalog.search("  up   thum ", emptyMap())
        assertTrue("👍" in words)
        assertFalse("👎" in words)
        assertTrue("🚂" in EmojiCatalog.search("locom", emptyMap()))
        assertEquals(listOf("👨‍👨‍👦"), EmojiCatalog.search("👨‍👨‍👦", emptyMap()))
        assertTrue(EmojiCatalog.search("  ", emptyMap()).isEmpty())
    }

    @Test fun localizedMoodNamesAndGifKeywordsFollowTheSharedCatalog() {
        assertEquals(8, EmojiMood.entries.size)
        val result = EmojiCatalog.search("celebra", mapOf(EmojiMood.PARTY to "Celebració"))
        val mood = EmojiCatalog.forMood(EmojiMood.PARTY)
        assertTrue("🎉" in mood && "🎊" in mood && result.containsAll(mood))
        assertTrue(EmojiCatalog.matches("🥳", EmojiMood.PARTY))
        assertFalse(EmojiCatalog.matches("🍎", EmojiMood.PARTY))
        assertEquals("thumbs up", EmojiMood.APPROVE.gifQuery)
        assertTrue("❤️" in EmojiCatalog.search("Am", mapOf(EmojiMood.LOVE to "Amor")))
        assertTrue("👋" in EmojiCatalog.search("hello", emptyMap()))
    }

    @Test fun insertAndReactShareRecentsWithoutClearingReactionRanking() {
        val empty = ProfileOptions()
        val history = EmojiCatalog.symbols.take(40).fold(empty) { profile, emoji -> profile.noteEmoji(emoji) }
        val update = Reactions.note(history, history.recentEmoji[5])
        assertEquals(32, update.recentEmoji.distinct().size)
        assertEquals(history.recentEmoji[5], update.recentEmoji.first())
        assertTrue(empty.recentEmoji.isEmpty())
        val cleared = update.copy(recentEmoji = emptyList())
        assertEquals(update.recentEmoji.first(), Reactions.ranked(cleared).first())
    }
}
