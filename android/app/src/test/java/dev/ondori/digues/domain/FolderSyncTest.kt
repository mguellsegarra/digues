package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.ChatListItem

internal class FolderSyncTest {
    // Produced by JSONEncoder from the shared ChatFolderSnapshot declarations.
    private val source = """{"folders":[{"color":"purple","excludeCategories":["read"],"excludedChatIds":[11],"excludedChatKeys":["single:núria"],"id":"DFF4B316-52B0-430B-A17D-5205CDF4AFE1","includeCategories":["channels"],"includedChatIds":[10,14],"includedChatKeys":["group:girona en tren","self"],"title":"Viatges"}],"showFolderTags":true,"tabOrder":[{"folder":{"_0":"DFF4B316-52B0-430B-A17D-5205CDF4AFE1"}},{"allChats":{}}],"updatedAt":757382400.125,"version":1}"""
    private val remote = FolderSnapshot.decode(source.encodeToByteArray())
    private val account = ProfileOptions(silentChats = setOf(11), lastBackup = 300)
    private val contacts = listOf(
        ChatListItem(10, "Other", "0", "Group"),
        ChatListItem(11, "Another", "0", "Single"),
        ChatListItem(12, "Núria", "0", "Single"),
        ChatListItem(13, "Girona en tren", "0", "Group"),
        ChatListItem(15, "Missatges desats", "0", "Single", isSelfTalk = true)
    )

    @Test fun swiftDocumentIgnoresForeignIdsPreservingAccountSettingsAndDate() {
        val profile = remote.applyTo(account, contacts)
        val trip = profile.folders.single()
        assertEquals("Viatges", trip.title)
        assertEquals(setOf(13L, 15L), trip.included)
        assertEquals(setOf(12L), trip.excluded)
        assertEquals(FolderTint.Purple.day.toInt(), trip.color)
        assertTrue(profile.showTags)
        assertEquals(1, profile.allChatsPosition)
        assertEquals(757382400.125, profile.folderRevision)
        assertEquals(account.silentChats, profile.silentChats)
        assertEquals(account.lastBackup, profile.lastBackup)
        assertFalse(trip.matches(contacts[0]))
        assertTrue(trip.matches(contacts[3]))
        assertEquals(listOf(trip, null), profile.folderOrder)
    }

    @Test fun roundTripUsesOnlyStableKeysAndPreservesSwiftCases() {
        val loaded = remote.applyTo(account, contacts)
        val bytes = FolderSnapshot.from(loaded, contacts, 0).bytes()
        val json = bytes.decodeToString()
        assertTrue(json.contains(""""includedChatIds":[]"""))
        assertTrue(json.contains(""""excludedChatIds":[]"""))
        assertTrue(json.contains("""{"allChats":{}}"""))
        assertTrue(json.contains(""""folder":{"_0":"DFF4B316-52B0-430B-A17D-5205CDF4AFE1"}"""))
        assertEquals(loaded, FolderSnapshot.decode(bytes).applyTo(account, contacts))
    }

    @Test fun unresolvedNamesSurviveAndDuplicatesNeverChooseAnArbitraryPeer() {
        val duplicate = contacts + contacts[3].copy(id = 43, name = "  GIRONA EN TREN ")
        val unresolved = remote.applyTo(account, duplicate.dropLast(2) + duplicate.last())
        val pending = unresolved.folders.single()
        assertEquals(setOf("self", "group:girona en tren"), pending.pendingIncluded)
        assertFalse(pending.matches(contacts[3]))
        assertTrue(pending.valid)
        val roundtrip = FolderSnapshot.from(unresolved, duplicate, 0).bytes()
        val resolved = FolderSnapshot.decode(roundtrip).applyTo(account, contacts)
        assertEquals(resolved, unresolved.resolveFolders(contacts))
        assertEquals(setOf(13L, 15L), resolved.folders.single().included)
        assertThrows(IllegalArgumentException::class.java) { FolderSnapshot.from(resolved, duplicate, 0) }
    }

    @Test fun aLinkIsNamedForTheNormalizedAddressWithoutRevealingIt() {
        val digest = folderFileName("  ADA@example.org\n")
        assertEquals("profile-cfe00dde46ef942601ffafb9e2825e80.json", digest)
        assertEquals(digest, folderFileName("ada@EXAMPLE.ORG"))
        assertNotEquals(digest, folderFileName("other@example.org"))
        assertThrows(IllegalArgumentException::class.java) { folderFileName("   ") }
        assertEquals("device", contacts.first().copy(isDeviceTalk = true).folderSyncKey)
    }

    @Test fun badRemoteSnapshotsCannotSilentlyReplaceLocalChoices() {
        for (invalid in listOf(
            "", "{", source.dropLast(1), source.replace("\"version\":1", "\"version\":2"),
            source.replace("purple", "unknown"), source.replace("channels", "unknown"),
            source.replace("DFF4B316", "0"), source.replace("\"group:girona en tren\",\"self\"", ""),
            source.replace("single:núria", "self"), source.replace("\"Viatges\"", "\" \"")
        )) {
            assertThrows(IllegalArgumentException::class.java) { FolderSnapshot.decode(invalid.encodeToByteArray()) }
        }
        assertThrows(IllegalArgumentException::class.java) { FolderSnapshot.decode(ByteArray(folderFileLimit + 1)) }
    }

    @Test fun aLaterDeletionIsNotRepopulatedByTheLastSyncedFile() {
        val synced = remote.applyTo(account, contacts).copy(folderSync = FolderLink("here", "file", remote.updatedAt))
        assertEquals(FolderMerge.Pull, remote.merge(account))
        assertEquals(FolderMerge.Keep, remote.merge(synced))
        val after = synced.recordFolderEdit(synced.copy(folders = emptyList()), 1735689600125)
        assertEquals(FolderMerge.Push, remote.merge(after))
        assertEquals(FolderMerge.Pull, remote.merge(after.copy(folderSync = null)))
        assertEquals(FolderMerge.Pull, remote.merge(synced.copy(folderRevision = 0.0)))
    }

    @Test fun onlyFolderChangesAdvanceTheRevisionIncludingSameMillisecond() {
        val edited = account.recordFolderEdit(account.copy(showTags = true), 1735689600125)
        assertEquals(757382400.125, edited.folderRevision)
        val next = edited.recordFolderEdit(edited.copy(showTags = false), 1735689600125)
        assertTrue(checkNotNull(next.folderRevision) > checkNotNull(edited.folderRevision))
        val unrelated = next.recordFolderEdit(next.copy(lastBackup = 0), 1735689600555)
        assertEquals(next.folderRevision, unrelated.folderRevision)
        assertEquals(FolderMerge.Pull, remote.merge(account))
    }

    @Test fun missingRepeatedAndUnknownTabsNormalizeToExactlyOnePerFolderAndAll() {
        val tab = """{"folder":{"_0":"DFF4B316-52B0-430B-A17D-5205CDF4AFE1"}}"""
        val altered = source.replace("""$tab,{"allChats":{}}""", "$tab,$tab," + tab.replace("DFF4", "0000"))
        val local = FolderSnapshot.decode(altered.encodeToByteArray()).applyTo(account, contacts)
        assertEquals(listOf(null, "Viatges"), local.folderOrder.map { it?.title })
    }

    @Test fun removingTheLastExplicitMemberDoesNotCreateAnUnwantedException() {
        val row = contacts[3]
        val manual = Folder("Trips", included = setOf(row.id))
        val cleared = manual.setMembership(row, false)
        assertTrue(cleared.included.isEmpty() && cleared.excluded.isEmpty())
        val automatic = manual.copy(include = setOf("groups")).setMembership(row, false)
        assertEquals(setOf(row.id), automatic.excluded)
        val local = account.copy(folders = listOf(cleared), folderRevision = 1.0)
        val document = FolderSnapshot.from(local, contacts, 0)
        assertEquals(local, FolderSnapshot.decode(document.bytes()).applyTo(account, contacts))
    }

    @Test fun explicitChoiceResolvesAnUnmatchedPeerOnEitherSide() {
        val row = contacts[3]
        val old = Folder("Trips", pendingExcluded = setOf(row.folderSyncKey), pendingIncluded = setOf("device"))
        val chosen = old.setMembership(row, true)
        assertEquals(setOf(row.id), chosen.included)
        assertTrue(chosen.pendingExcluded.isEmpty())
        assertEquals(setOf("device"), chosen.pendingIncluded)
        assertTrue(chosen.forgetPending("device").pendingIncluded.isEmpty())
    }
}
