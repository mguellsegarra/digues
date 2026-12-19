package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
class MessageKeyComparisonTest {
    private val a = "1234 5678 90ab cdef 1234\n5678 90ab cdef 1234 5678"
    private val b = "fedc 9876 5432 10fe dcba\n9876 5432 10fe dcba 9876"
    private fun info(vararg keys: String) = keys.mapIndexed { i, key -> "$i:\n$key" }.joinToString("\n\n")

    @Test fun comparisonMatchesOtherPlatformsInBothOrders() {
        val expected = "🌻 ⌛ 💡 🎈 🥕\n🥁 🐢 🐸 🍒 🎾"
        val result = requireNotNull(MessageKeyComparison.read(info(a, b)))
        assertEquals(listOf(a.uppercase(), b.uppercase()), result.fingerprints)
        assertEquals(expected, result.emojiCode)
        assertEquals(expected, MessageKeyComparison.read(info(b, a))?.emojiCode)
    }

    @Test fun acceptsLongFingerprintsAndRejectsAmbiguousInput() {
        val long = a + "\n" + b.substringBefore("\n") + "\nCC00"
        assertNotNull(MessageKeyComparison.read(info(a, long)))
        assertNull(MessageKeyComparison.read(info(a, b, long)))
        assertNull(MessageKeyComparison.read(info(a, a.uppercase())))
        assertNull(MessageKeyComparison.read(info(a)))
        assertNull(MessageKeyComparison.read("🍎".repeat(16500) + info(a, b)))
        assertNull(MessageKeyComparison.read(info(a, b + " 0123")))
    }
}
