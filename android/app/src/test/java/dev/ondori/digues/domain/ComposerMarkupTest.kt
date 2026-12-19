package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import dev.ondori.digues.core.ChatMessage
import dev.ondori.digues.core.ContactInfo
import dev.ondori.digues.core.MessageQuote

class ComposerMarkupTest {
    private fun field(text: String, start: Int = 0, end: Int = text.length) = TextFieldValue(text, TextRange(start, end))

    @Test fun inlineTogglesTrimOnlyMarginsAndKeepUtf16Selection() {
        val value = field("🚲  Núria 🎉 \t", 13, 2)
        for (action in FormatAction.entries.filter { it.marker != null }) {
            val marked = checkNotNull(ComposerMarkup.apply(value, action))
            val marker = checkNotNull(action.marker)
            assertEquals("🚲  ${marker}Núria 🎉$marker \t", marked.text)
            assertEquals("Núria 🎉", marked.text.substring(marked.selection.min, marked.selection.max))
            assertEquals(value.text, ComposerMarkup.apply(marked, action)?.text)
            assertEquals("text", ComposerMarkup.apply(field("${marker}text$marker"), action)?.text)
        }
    }

    @Test fun emptyOrSplitGraphemesAndActiveInputMethodsAreLeftAlone() {
        assertNull(ComposerMarkup.apply(field(" \t \n"), FormatAction.Italic))
        assertNull(ComposerMarkup.apply(field("Hola", 1, 1), FormatAction.Bold))
        assertNull(ComposerMarkup.apply(field("a🎉b", 1, 2), FormatAction.Bold))
        assertNull(ComposerMarkup.apply(field("o\u0301", 0, 1), FormatAction.Strike))
        assertNull(ComposerMarkup.apply(field("文字").copy(composition = TextRange(0, 2)), FormatAction.Code))
    }

    @Test fun fencedBlocksUseSeparateLinesAndRetainIntentionalIndentation() {
        val value = field("a  codi  b", 1, 9)
        val block = checkNotNull(ComposerMarkup.apply(value, FormatAction.Code))
        assertEquals("a\n```\n  codi  \n```\nb", block.text)
        assertEquals("  codi  ", block.text.substring(block.selection.start, block.selection.end))
        assertEquals("a\n  codi  \nb", ComposerMarkup.apply(block, FormatAction.Code)?.text)
        assertEquals("x", ComposerMarkup.apply(field("```\nx\n```"), FormatAction.Code)?.text)
    }

    @Test fun quoteTogglesWholeLinesAndSkipsTheLineAfterTheSelection() {
        val value = field("Abans\nUn\nDos\nTres", 7, 13)
        val changed = checkNotNull(ComposerMarkup.apply(value, FormatAction.Quote))
        assertEquals("Abans\n> Un\n> Dos\nTres", changed.text)
        assertEquals(value.text, ComposerMarkup.apply(changed, FormatAction.Quote)?.text)
        assertEquals("Un\nDos", ComposerMarkup.apply(field(">Un\n> Dos"), FormatAction.Quote)?.text)
        assertEquals("> Un\n> \n> Dos", ComposerMarkup.apply(field("Un\n\nDos"), FormatAction.Quote)?.text)
    }

    @Test fun linksAreRestrictedAndLeaveTheCaretAfterTheClosingParenthesis() {
        val value = field(" La Devesa ")
        val link = checkNotNull(ComposerMarkup.apply(value, FormatAction.Link, "girona.cat/parc(a)"))
        assertEquals(" [La Devesa](https://girona.cat/parc%28a%29) ", link.text)
        assertEquals(TextRange(link.text.length - 1), link.selection)
        assertEquals(value.text, MessageMarkup.inline(link.text).text)
        assertNull(ComposerMarkup.apply(value, FormatAction.Link, "javascript:alert()"))
        assertNull(ComposerMarkup.apply(value, FormatAction.Link, "https://a@b.cat/x"))
        assertFalse(ComposerMarkup.canLink(field("bad]")))
        assertFalse(ComposerMarkup.canLink(field("one\ntwo")))
    }

    @Test fun sourceStylingUsesTheMessageParserAndNeverChangesCodeUnits() {
        val text = "🎉 **fort _suau_** ~~vell~~\n# Títol\n`**code**` [enllaç](https://girona.cat) ||avís||"
        val spans = MessageMarkup.sourceStyles(text)
        fun values(mark: Mark?) = spans.filter { it.mark == mark }.map { text.substring(it.start, it.end) }
        assertEquals(listOf("fort _suau_"), values(Mark.Bold))
        assertEquals(listOf("suau"), values(Mark.Italic))
        assertEquals(listOf("vell"), values(Mark.Strike))
        assertEquals(listOf("avís"), values(Mark.Spoiler))
        assertEquals(listOf("**code**"), values(Mark.Code))
        assertEquals(listOf("Títol"), values(Mark.H1))
        assertTrue("](https://girona.cat)" in values(null))
        assertTrue(MessageMarkup.sourceStyles("\\*sense\\*").none { it.mark != null })
        assertTrue(MessageMarkup.sourceStyles("**bold**" + "a".repeat(16_000)).isEmpty())
    }

    @Test fun summariesHideSecretsAndQuotesRespectReceivedLinkCleaning() {
        val who = ContactInfo(1, "Jo", "", "#ffffff")
        val m = ChatMessage(17, 42, 1, "Passeig per la **Devesa**\n||secret||", 26, 5, 5, 5, who, "Text",
            quote = MessageQuote("JustText", "_Girona_\nhttps://girona.cat/?utm_source=test ||secret||"))
        val body = TextBody.create(m, true, emptyList(), 0)
        assertTrue(body.preview.startsWith("Passeig per la Devesa "))
        assertFalse("secret" in body.preview)
        val quote = requireNotNull(body.quotePreview)
        assertTrue(quote.startsWith("Girona https://girona.cat/"))
        assertFalse("secret" in quote || "utm_source" in quote || '\n' in quote)
    }
}
