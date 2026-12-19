package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.domain.MessageBlock.*

class MessageMarkupTest {
    @Test fun nestedInlineAndEscapes() {
        val formatted = MessageMarkup.inline("**bold _both_** __b__ *i* ~~s~~ `**raw**` ||sp|| \\*abc\\*")
        assertEquals("bold both b i s **raw** sp *abc*", formatted.text)
        assertEquals(setOf(Mark.Bold, Mark.Italic), formatted.runs.first { it.text == "both" }.styles)
        assertEquals(setOf(Mark.Code), formatted.runs.first { it.text == "**raw**" }.styles)
        assertEquals("hi ⠿⠿⠿⠿⠿⠿", MessageMarkup.preview("**hi** ||secret||"))
        assertEquals("hi secret", MessageMarkup.format("**hi** ||secret||").plain())
    }

    @Test fun unmatchedMarkersRemainReadable() {
        for (text in listOf("2 * 3 * 4", "snake_case_name", "a ** b", "price: 5*", "un*closed", "x__y__z")) {
            assertEquals(text, MessageMarkup.inline(text).text)
        }
    }

    @Test fun linksAreVisibleAndSafe() {
        val line = "see [the docs](https://example.org/docs) or https://example.net"
        val inline = MessageMarkup.inline(line)
        assertEquals("see the docs or https://example.net", inline.text)
        assertEquals(listOf(true, false), inline.runs.filter { it.link != null }.map { it.hidesUrl })
        assertTrue(MessageMarkup.format("`https://example.com`").links.isEmpty())
        assertNull(MessageMarkup.format("```\nhttps://example.org\n```").firstWebUrl)
        assertTrue(MessageMarkup.format("[x](javascript:alert(1))").links.isEmpty())
        assertTrue(MessageMarkup.format("[abc](file:///a)").links.isEmpty())
        assertNull(MessageMarkup.format("||https://example.org||").firstWebUrl)
        assertEquals("https://mulassa.cat", MessageMarkup.format("Mira mulassa.cat.").firstWebUrl)
        assertNull(MessageMarkup.format("app.kt launch.sh main.js file.txt").firstWebUrl)
    }

    @Test fun diffAndCodeTokens() {
        val diff = "--- a/x.c\n+++ b/x.c\n@@ -1 +1 @@\n-old\n+new\n same"
        assertEquals(listOf("Comment", "Comment", "Function", "Delete", "Insert"),
            CodeHighlighter.tokens(diff, "diff").map { it.kind.name })
        val code = "let x = 42 // answer\nprint(\"hi\")"
        assertEquals(listOf("let", "42", "// answer", "print", "\"hi\""),
            CodeHighlighter.tokens(code, null).map { code.substring(it.start, it.end) })
    }

    @Test fun headingsActionsAndFences() {
        assertEquals(setOf(Mark.H1), MessageMarkup.inline("# Title").runs.single().styles)
        assertEquals("waves", MessageMarkup.action("/me waves"))
        assertNull(MessageMarkup.action("/meow"))
        val text = "intro\n```swift\nlet a = 1\n```\n> quoted **line**\n> second\nafter"
        val blocks = MessageMarkup.format(text).blocks
        assertEquals(4, blocks.size)
        assertEquals(Code("swift", "let a = 1"), blocks[1])
        assertEquals("quoted line\nsecond", (blocks[2] as Quote).content.text)
        assertEquals(Code(null, "print(1)"), MessageMarkup.format("```print(1)```").blocks.single())
        assertEquals(Code("diff", "+a\n-b [...]"), MessageMarkup.format("commit\n```diff\n+a\n-b [...]").blocks.last())
        assertEquals("type ``` to start", MessageMarkup.preview("type ``` to start"))
    }

    @Test fun raggedTablesKeepAlignmentAndProtectedPipes() {
        val table = MessageMarkup.format("| left | middle | right |\n|:-|:-:|-:|\n1 |\n a\\|b | `a|b` | ||sp|| | extra").blocks.single() as Table
        assertEquals(listOf(Table.Align.Left, Table.Align.Center, Table.Align.Right), table.alignment)
        assertEquals(listOf("1", "", ""), table.rows[1].map { it.text })
        assertEquals(listOf("a|b", "a|b", "sp"), table.rows[2].map { it.text })
        assertEquals("a | ⠿⠿⠿⠿⠿⠿\nc | d", MessageMarkup.preview("| a | ||secret|| |\n|-|-|\n| c | d |"))
        assertEquals("a\tsecret\nc\td", MessageMarkup.format("| a | ||secret|| |\n|-|-|\n| c | d |").plain())
        assertTrue(MessageMarkup.format("| a |\n|--|").blocks.single() is Table)
        assertTrue(MessageMarkup.format("a\n---").blocks.last() is Divider)
    }

    @Test fun oversizedTablesUseMonospaceAndLinesStayBounded() {
        val header = (1..17).joinToString(" | ") { "c$it" }
        val separator = (1..17).joinToString(" | ") { "-" }
        val large = MessageMarkup.format("$header\n$separator").blocks.single() as Code
        assertFalse(large.highlight)
        assertTrue(large.text.startsWith("c1 "))
        assertTrue(MessageMarkup.format("| x | y |\n|-|-|\n" + "| a | b |\n".repeat(250)).blocks.first() is Code)
        val plain = "[**a ".repeat(5000)
        assertEquals(plain, MessageMarkup.format(plain).plain())
        assertTrue(MessageMarkup.format(("word ".repeat(400) + "\n").repeat(10) + "**end**").plain().endsWith("\nend"))
    }

    @Test fun preserveListSpacingWhenSharingTheLastLineWithTheTime() {
        val tight = MessageMarkup.format("Plans\n1. Visit\n2. Lunch\nDone").blocks.filterIsInstance<ListBlock>().single()
        assertFalse(tight.spaceBefore)
        assertFalse(tight.spaceAfter)
        val spaced = MessageMarkup.format("Plans\n\n1. Visit\n2. Lunch\n\nDone").blocks.filterIsInstance<ListBlock>().single()
        assertTrue(spaced.spaceBefore)
        assertTrue(spaced.spaceAfter)
    }

    @Test fun listDepthTasksAndDividers() {
        for (rule in listOf("---", "***", "___", "- - -", " * * * ", "_____")) {
            assertEquals(Divider, MessageMarkup.format(rule).blocks.single())
        }
        val blocks = MessageMarkup.format("1. One\n  - Two\n    and more\n2) Three\n- [x] Done\n- [ ] Todo").blocks
        val list = (blocks[0] as ListBlock).items
        assertEquals(listOf(0, 1, 0), list.map { it.level })
        assertEquals("Two\nand more", list[1].content.text)
        assertEquals(listOf("✅", "⬜"), (blocks[1] as ListBlock).items.map { it.marker })
        assertEquals("Intro\n2026. A year", MessageMarkup.preview("Intro\n2026. A year"))
    }

    @Test fun flattenedChatSummaries() {
        assertEquals("from launch.sh: You are reviewing", MessageMarkup.summary("from launch.sh: --- You are reviewing"))
        assertEquals("Status: | PR | Title | #1 | Fix | #2 | Add | Done",
            MessageMarkup.summary("Status: | PR | **Title** | |---|:---:| | #1 | Fix | | #2 | Add | Done"))
        assertEquals("a b c", MessageMarkup.summary("a > b > c"))
        assertEquals("pipes a|b stay", MessageMarkup.summary("pipes a|b stay"))
    }
}
