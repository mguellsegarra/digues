package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.wire
import kotlinx.serialization.json.*

class PollTest {
    private val draft = PollDraft(" Where? ", listOf(" ", "Anglès", " Girona ", "Vic"), anonymous = false, multiple = true)
    private fun create(input: PollDraft = draft) = requireNotNull(PollState.create(input.creation("sender")))

    @Test fun validatesAndReordersKeepingCorrectOption() {
        assertFalse(PollDraft().canSend)
        assertFalse(draft.copy(quiz = true, correct = 0).canSend)
        val quiz = draft.copy(quiz = true, correct = 2, explanation = " capital ").moved(2, 0).removed(1)
        val state = create(quiz)
        assertEquals("o1", state.correct)
        assertEquals("Girona", state.options.first().text)
        assertEquals("capital", state.explanation)
        assertFalse(state.multiple)
        assertEquals("0 answers", state.summary)
        assertEquals(10, draft.copy(options = List(25) { it.toString() }).valid.size)
    }

    @Test fun votesAreUniquePublicReversibleAndClosedOnlyByCreator() {
        val base = create()
        val a = base.apply(base.vote("s1", "s1", "Laia", listOf("o1", "o1", "o4", "o2")))
        val b = a.apply(a.vote("s2", "s2", "Ada", listOf("o2")))
        assertEquals(2, b.total)
        assertEquals(50, b.percentage("o1"))
        assertEquals(100, b.percentage("o2"))
        assertEquals(listOf("Ada", "Laia"), b.voters("o2").map { it.second })
        val c = b.apply(PollUpdate(1, "retract", voter = "s2"))
        assertEquals(1, c.total)
        assertEquals("1 vote", c.summary)
        assertEquals(c, c.apply(PollUpdate(1, "close", by = "other")))
        val closed = c.apply(PollUpdate(1, "close", by = "sender"))
        assertTrue(closed.closed)
        assertEquals("Final results · 1 vote", closed.summary)
        assertEquals(closed, closed.apply(PollUpdate(1, "retract", voter = "s1")))
    }

    @Test fun anonymousQuizNeverSendsRealNameAndForbidsSecondAnswers() {
        val base = create(draft.copy(anonymous = true, quiz = true, correct = 1))
        val vote = base.vote("a:uuid", "test-id", "Ada", listOf("o2", "o1"))
        assertNull(vote.name)
        val next = base.apply(vote)
        assertFalse(vote.envelope(next).contains("test-id"))
        assertEquals(listOf("o2"), next.votes["a:uuid"])
        assertEquals(next, next.apply(vote.copy(ids = listOf("o1"))))
        assertEquals(next, next.apply(PollUpdate(1, "retract", voter = "a:uuid")))
        assertTrue(next.voters().isEmpty())
    }

    @Test fun wireMatchesMiniAppAndMalformedUpdatesAreIsolated() {
        val initial = create()
        val update = draft.creation("sender")
        val created = wire.parseToJsonElement(update.envelope(initial)).jsonObject
        assertEquals("Where?", created.string("document"))
        assertEquals(1, created.field("payload")?.int("v"))
        val t = initial.vote("a", "a", "Ada", listOf("o2"))
        val event = wire.parseToJsonElement(t.envelope(initial.apply(t)))
        val input = buildJsonArray {
            add(event)
            add(created)
            add(wire.parseToJsonElement("""{"payload":{"v":1,"t":"vote","ids":[{}]}}"""))
            add(event)
            add(created)
            add(wire.parseToJsonElement("""{"payload":{"v":2,"t":"close","by":"sender"}}"""))
        }
        assertEquals(initial.apply(t), PollState.reduce(input))
        assertEquals(initial.apply(t), PollState.reduce(JsonArray(listOf(event)), initial))
    }
}
