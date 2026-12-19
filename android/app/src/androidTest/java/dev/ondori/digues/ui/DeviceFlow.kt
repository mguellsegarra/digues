package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.Manifest
import android.app.Activity
import android.app.Instrumentation
import android.content.Intent
import android.content.IntentFilter
import androidx.core.content.FileProvider
import java.io.File
import android.os.Build
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.test.core.app.ActivityScenario
import dev.ondori.digues.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import kotlinx.coroutines.flow.*
import org.junit.Assume.assumeTrue
import org.junit.Rule

/** These tests only run on a disposable device when the corresponding option was given. */
internal abstract class DeviceFlow {
    @get:Rule val ui = createEmptyComposeRule()
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    protected val app get() = instrumentation.targetContext.applicationContext as DiguesApplication
    protected val store get() = app.store

    protected fun launch(option: String, permissions: List<String> = emptyList(), body: (ActivityScenario<MainActivity>) -> Unit) {
        assumeTrue(InstrumentationRegistry.getArguments().getString(option) == "true")
        check(Build.FINGERPRINT.contains("generic") || Build.HARDWARE in setOf("ranchu", "goldfish"))
        runBlocking { withTimeout(20_000) { store.awaitStarted() } }
        val notifications = if (Build.VERSION.SDK_INT >= 33) listOf(Manifest.permission.POST_NOTIFICATIONS) else emptyList()
        for (permission in permissions + notifications) {
            if (app.checkSelfPermission(permission) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                instrumentation.uiAutomation.grantRuntimePermission(app.packageName, permission)
            }
        }
        ActivityScenario.launch(MainActivity::class.java).use(body)
    }

    protected fun paired(): ChatKey = runBlocking {
        withTimeout(20_000) {
            check(store.profiles.single().name == "Ada Digues")
            val id = requireNotNull(store.accountId)
            val peer = snapshotFlow { store.dialogs?.all?.singleOrNull { it.isEncrypted && it.name == "Test Peer" } }
                .filterNotNull().first()
            ChatKey(id, peer.id)
        }
    }

    protected suspend fun history(chat: ChatKey): List<ChatMessage> {
        val ids = store.client.getMessageIds(chat)
        return store.client.getMessages(chat.accountId, ids).values.mapNotNull { (it as? MessageResult.Message)?.message }
    }

    protected fun awaitHistory(chat: ChatKey, predicate: (List<ChatMessage>) -> Boolean) = runBlocking {
        withTimeout(60_000L) {
            store.events.filter { it.affects(chat) }.map { Unit }.onStart { emit(Unit) }.conflate()
                .map { history(chat) }.first(predicate)
        }
    }

    // Only the system file chooser is intercepted. The returned URI goes through the production content resolver.
    protected fun choose(action: String, document: File, click: () -> Unit) {
        val uri = FileProvider.getUriForFile(app, "${app.packageName}.shared", document)
        val filter = IntentFilter(action).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            addDataType("*/*")
        }
        val monitor = instrumentation.addMonitor(filter, Instrumentation.ActivityResult(Activity.RESULT_OK, Intent().setData(uri)), true)
        try {
            click()
            ui.waitUntil(7_000) { monitor.hits > 0 }
            assertEquals(1, monitor.hits)
        } finally { instrumentation.removeMonitor(monitor) }
    }

    protected fun setFontScale(activity: ActivityScenario<MainActivity>, scale: Float) {
        if (app.resources.configuration.fontScale == scale) return
        val command = "settings put system font_scale $scale"
        android.os.ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use {
            assertTrue(it.readBytes().isEmpty())
        }
        ui.waitUntil(7_000) { app.resources.configuration.fontScale == scale }
        activity.onActivity { assertEquals(scale, it.resources.configuration.fontScale, .001f) }
        ui.waitForIdle()
    }

    protected fun value(id: Int) = app.getString(id)
    protected fun text(id: Int) = hasText(value(id))
    protected fun icon(id: Int) = hasContentDescription(value(id))

    @OptIn(ExperimentalTestApi::class)
    protected fun visible(matcher: SemanticsMatcher, timeout: Long = 12_000): SemanticsNodeInteraction {
        ui.waitUntilExactlyOneExists(matcher, timeout)
        return ui.onNode(matcher).assertIsDisplayed()
    }

    protected fun click(matcher: SemanticsMatcher) {
        visible(matcher).assertIsEnabled().performClick()
        ui.waitForIdle()
    }

    @OptIn(ExperimentalTestApi::class)
    protected fun latest(matcher: SemanticsMatcher): SemanticsNodeInteraction {
        ui.waitUntilAtLeastOneExists(matcher, 12_000)
        ui.waitForIdle()
        val matches = ui.onAllNodes(matcher)
        val index = matches.fetchSemanticsNodes().indices.maxBy { matches[it].fetchSemanticsNode().boundsInRoot.top }
        return matches[index].assertIsDisplayed()
    }

    protected fun visibleDialog(name: String): SemanticsNodeInteraction {
        val row = hasText(name) and hasClickAction()
        val vertical = SemanticsMatcher.keyIsDefined(androidx.compose.ui.semantics.SemanticsProperties.VerticalScrollAxisRange)
        visible(hasScrollToIndexAction() and vertical).performScrollToNode(row)
        return visible(row)
    }

    protected fun enterTestChat(): ChatKey {
        val key = paired()
        click(hasText("Test Peer") and hasClickAction())
        visible(icon(R.string.d_attach))
        return key
    }
}
