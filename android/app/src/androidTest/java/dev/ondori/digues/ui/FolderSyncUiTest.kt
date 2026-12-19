package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.net.Uri
import android.provider.DocumentsContract
import androidx.compose.runtime.snapshotFlow
import androidx.core.net.toUri
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import dev.ondori.digues.FolderDocuments
import dev.ondori.digues.R
import dev.ondori.digues.domain.*
import kotlinx.coroutines.flow.first

internal class FolderSyncUiTest : DualProfileFlow() {
    private val setting = R.string.android_folder_sync
    private fun settings() {
        click(text(R.string.d_settings) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))
        ui.onNode(text(R.string.d_chat_folders)).performScrollTo().performClick()
        ui.onNode(text(setting)).performScrollTo().assertIsDisplayed()
    }

    private fun granted(): Uri {
        val link = requireNotNull(store.options.profile(active(first)).folderSync)
        val tree = link.tree.toUri()
        check(tree.authority == "com.android.externalstorage.documents")
        check(DocumentsContract.getTreeDocumentId(tree).matches(Regex("primary:Documents/Digues-Test-[0-9]+")))
        check(app.contentResolver.persistedUriPermissions.any { it.uri == tree && it.isReadPermission && it.isWritePermission })
        return tree
    }

    private fun synced(id: Long, accept: (ProfileOptions) -> Boolean = { true }) = runBlocking {
        withTimeout(12_000) {
            snapshotFlow {
                val status = store.folderSync.status
                val profile = store.options.profile(id)
                if (status?.accountId == id && status.failed) error("Folder sync failed")
                profile.takeIf { status?.accountId == id && status.syncedAt != null && it.folderSync != null &&
                    it.folderRevision == it.folderSync?.lastRevision && accept(it) }
            }.first { it != null }.let(::requireNotNull)
        }
    }

    @Test fun persistedTreeSyncsBothWaysAndEachProfileHasItsOwnFile() = launch("diguesFolderSync") {
        dual()
        if (store.profile?.name == second) switch(first)
        val id = active(first)
        val tree = granted()
        val docs = FolderDocuments(app.contentResolver, tree)
        val original = synced(id)
        val link = checkNotNull(original.folderSync)
        val chats = requireNotNull(store.dialogs).all
        fun read() = FolderSnapshot.decode(docs.read(checkNotNull(docs.find(link.file))))
        check(original.folders.isNotEmpty())
        assertTrue(original.sameFolders(read().applyTo(original, chats)))
        settings()
        visible(text(setting)).assertIsOn()
        click(text(R.string.d_show_folder_tags))
        val changed = synced(id) { it.showTags != original.showTags }
        assertEquals(changed.showTags, read().applyTo(original, chats).showTags)
        val later = changed.recordFolderEdit(changed.copy(showTags = original.showTags), System.currentTimeMillis() + 10)
        runBlocking { requireNotNull(docs.reconcile(later, chats, System.currentTimeMillis()) { true }) }
        ui.onNode(text(R.string.android_folder_sync_now)).performScrollTo().performClick()
        val pulled = synced(id) { it.folderRevision == later.folderRevision }
        assertTrue(original.sameFolders(pulled))
        click(icon(R.string.d_back))
        click(text(R.string.d_chats) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))
        val other = switch(second)
        val elsewhere = store.options.profile(other)
        check(elsewhere.folderSync == null)
        settings()
        visible(text(setting)).assertIsOff()
        val selection = ui.runOnIdle { store.folderSync.select(other, tree) }
        runBlocking { selection.join() }
        val copy = synced(other)
        val otherLink = checkNotNull(copy.folderSync)
        assertNotEquals(link.file, otherLink.file)
        assertTrue(elsewhere.sameFolders(copy))
        assertTrue(original.sameFolders(read().applyTo(original, chats)))
        checkNotNull(docs.find(otherLink.file))
        click(text(setting))
        runBlocking { withTimeout(8000) { snapshotFlow { store.options.profile(other).folderSync }.first { it == null } } }
        assertTrue(app.contentResolver.persistedUriPermissions.any { it.uri == tree })
        click(icon(R.string.d_back))
        click(text(R.string.d_chats) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))
        switch(first)
        assertTrue(original.sameFolders(synced(id)))
        assertEquals(tree, granted())
    }

    @Test fun offlineKeepsLocalChangesPrivateAndDisablingReleasesTheGrant() = launch("diguesFolderSyncStop") {
        dual()
        val account = active(first)
        val tree = granted()
        val original = synced(account)
        val file = requireNotNull(original.folderSync).file
        val resolver = app.contentResolver
        val docs = FolderDocuments(resolver, tree)
        val before = docs.read(requireNotNull(docs.find(file)))
        val parent = DocumentsContract.getTreeDocumentId(tree)
        val root = DocumentsContract.buildDocumentUriUsingTree(tree, parent)
        val child = DocumentsContract.Document.COLUMN_DOCUMENT_ID
        fun entries(): Set<String> = requireNotNull(resolver.query(docs.children, arrayOf(child), null, null, null)).use {
            check(!it.extras.getBoolean(DocumentsContract.EXTRA_LOADING) && !it.extras.containsKey(DocumentsContract.EXTRA_ERROR))
            buildSet { while (it.moveToNext()) add(it.getString(0)) }
        }
        check(store.profiles.filter { it.id != account }.none { store.options.profile(it.id).folderSync != null })
        check(!store.options.offline)
        fun offline(value: Boolean) {
            ui.runOnIdle { store.update { it.copy(offline = value) } }
            if (value) runBlocking {
                withTimeout(8000) { snapshotFlow { store.folderSync.status }.first { it == null } }
            }
        }
        settings()
        try {
            offline(true)
            visible(text(R.string.d_offline))
            click(text(R.string.d_show_folder_tags))
            check(store.options.profile(account).showTags != original.showTags)
            assertArrayEquals(before, docs.read(requireNotNull(docs.find(file))))
            click(text(R.string.d_show_folder_tags))
            offline(false)
            assertTrue(original.sameFolders(synced(account)))
            offline(true)
            val disposable = store.profiles.map { checkNotNull(docs.find(folderFileName(it.address))) }.toSet()
            check(entries() == disposable)
            disposable.forEach { id ->
                FolderSnapshot.decode(docs.read(id))
                docs.delete(id)
            }
            check(entries().isEmpty())
            check(DocumentsContract.deleteDocument(resolver, root))
            click(text(setting))
            runBlocking { withTimeout(8000) { snapshotFlow { store.options.profile(account).folderSync }.first { it == null } } }
            visible(text(setting)).assertIsOff()
            assertTrue(original.sameFolders(store.options.profile(account)))
            assertFalse(resolver.persistedUriPermissions.any { it.uri == tree })
        } finally {
            if (store.options.profile(account).showTags != original.showTags)
                ui.runOnIdle { store.updateProfile(account) { it.copy(showTags = original.showTags) } }
            offline(false)
        }
    }
}
