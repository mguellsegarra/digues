package dev.ondori.digues.ui

import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.runtime.snapshotFlow
import android.content.Intent
import android.net.Uri
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.DeepLink
import dev.ondori.digues.domain.loadDialogs
import java.io.File
import kotlinx.coroutines.flow.*

import androidx.test.core.app.ActivityScenario
import dev.ondori.digues.MainActivity

internal abstract class DualProfileFlow : DeviceFlow() {
    protected val first = "Ada Digues"
    protected val second = "Núria Digues"

    protected fun active(name: String): Long = runBlocking {
        withTimeout(120_000L) {
            snapshotFlow { store.error != null || !store.changing && store.profile?.name == name }.first { it }
        }
        check(store.error == null)
        val id = requireNotNull(store.accountId)
        assertEquals(id, store.client.getSelectedAccountId())
        val invite = File(app.filesDir, "invite.txt").readText().trim()
        check(DeepLink.parse(invite) is DeepLink.Qr)
        assertEquals("withdrawVerifyContact", store.client.checkQr(id, invite).kind)
        id
    }

    protected fun switch(name: String): Long {
        click(icon(R.string.d_switch_profile))
        click(hasText(name) and hasClickAction() and isNotSelected())
        val id = active(name)
        visible(icon(R.string.d_new_message))
        return id
    }

    protected fun dual() {
        check(store.profiles.map { it.name }.sorted() == listOf(first, second))
        check(store.profiles.all { it.address.endsWith("@nine.testrun.org") })
    }

    protected fun testGroup(account: Long): ChatKey {
        val chat = runBlocking {
            store.client.loadDialogs(account).all.single { it.isEncrypted && it.isGroup && it.name == "Girona en tren" }
        }
        val key = ChatKey(account, chat.id)
        val members = runBlocking { store.client.getFullChatById(key).contactIds.orEmpty().filter { it > 9 } }
        val expected = store.profiles.single { it.id != account }.name
        check(runBlocking { store.client.getContact(account, members.single()).displayName } == expected)
        return key
    }

    protected fun openGroup() {
        visibleDialog("Girona en tren").performClick()
        visible(icon(R.string.d_attach))
    }

    protected fun ActivityScenario<MainActivity>.deliver(link: String) = onActivity {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.callActivityOnNewIntent(it, Intent(Intent.ACTION_VIEW, Uri.parse(link)))
    }
}
