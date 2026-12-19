package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue

class OutgoingTextTest {
    @Test fun onlyRemoveTheExactSubmissionAndKeepTheNewSelectionAndComposition() {
        val submitted = "Cafè ☕️ "
        val field = TextFieldValue(submitted + "On?", TextRange(submitted.length + 2, submitted.length),
            TextRange(submitted.length, submitted.length + 3))
        val next = field.afterSending(submitted)
        assertEquals("On?", next.text)
        assertEquals(TextRange(2, 0), next.selection)
        assertEquals(TextRange(0, 3), next.composition)
    }

    @Test fun unrelatedEditsAreNotErasedAndUnchangedContentClears() {
        val field = TextFieldValue("Ara", TextRange(1))
        assertSame(field, field.afterSending("ArLa"))
        assertSame(field, field.afterSending(""))
        assertEquals(TextFieldValue(), field.afterSending("Ara"))
    }
}
