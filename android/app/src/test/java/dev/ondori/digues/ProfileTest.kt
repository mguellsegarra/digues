package dev.ondori.digues

import org.junit.Test
import org.junit.Assert.*
class ProfileTest {
    private val initial = Profile(2, "Ada", "", null, "core/photo", 4, "Travelling")

    @Test fun failedBioReadNeverClearsARemoteValue() {
        val draft = ProfileDraft(initial.copy(bio = null))
        assertTrue(draft.changes().isEmpty())
        assertEquals(mapOf("displayname" to "Marc"), draft.copy(name = " Marc ", bio = "  \n").changes())
        assertEquals(mapOf("selfstatus" to "Bon dia"), draft.copy(bio = " Bon dia \n").changes())
    }

    @Test fun editsUseTheSnapshotShownAtEntryAndKeepExplicitRemovals() {
        val draft = ProfileDraft(initial)
        assertTrue(draft.changes().isEmpty())
        assertNull(draft.pickedPhoto)
        assertEquals(mapOf("selfstatus" to "", "selfavatar" to null), draft.copy(photo = null, bio = "").changes())
        assertEquals("new", draft.copy(photo = "new").pickedPhoto)
        assertEquals(mapOf("selfavatar" to "new"), draft.copy(photo = "new").changes())
    }
}
