package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.app.Notification
import android.app.NotificationManager
import android.app.RemoteInput
import android.content.Intent
import android.os.Bundle
import android.os.SystemClock
import android.view.accessibility.AccessibilityEvent
import android.accessibilityservice.AccessibilityService
import androidx.compose.ui.test.*
import androidx.core.app.NotificationCompat
import androidx.lifecycle.Lifecycle
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import dev.ondori.digues.notifications.MessageNotifications
import kotlinx.coroutines.flow.*

internal class NotificationUiTest : DualProfileFlow() {
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val manager get() = checkNotNull(app.getSystemService(NotificationManager::class.java))

    private fun notification(target: ChatKey): Notification? = manager.activeNotifications.singleOrNull {
        it.id == MessageNotifications.NOTIFICATION && it.tag == "chat/${target.accountId}/${target.chatId}"
    }?.notification

    private fun deliver(from: ChatKey, to: ChatKey, body: String, preview: Boolean = true): Notification {
        check(!store.foreground)
        val automation = instrumentation.uiAutomation
        val before = notification(to)?.`when`
        automation.executeAndWaitForEvent({
            runBlocking { store.client.sendMsg(from, MessageData(text = body)) }
        }, { event ->
            val change = when (event.eventType) {
                AccessibilityEvent.TYPE_NOTIFICATION_STATE_CHANGED -> event.packageName?.toString() == app.packageName
                AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED -> event.packageName?.toString() == "com.android.systemui"
                else -> false
            }
            change && notification(to)?.let { it.`when` != before } == true
        }, 20_000)
        val current = checkNotNull(notification(to)) { "No notice for receiving profile" }
        assertTrue(current.visibility == Notification.VISIBILITY_PRIVATE)
        val style = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(current)
        if (preview) {
            assertEquals(body, style?.messages?.lastOrNull()?.text?.toString())
            assertEquals(second, current.extras.getCharSequence(Notification.EXTRA_SUB_TEXT)?.toString())
        } else {
            assertNull(style)
            assertFalse(current.extras.getCharSequence(Notification.EXTRA_TEXT)?.contains(body) == true)
            assertTrue(current.actions.none { it.remoteInputs?.isNotEmpty() == true })
        }
        assertFalse(current.publicVersion.extras.getCharSequence(Notification.EXTRA_TEXT)?.contains(body) == true)
        return current
    }

    private fun waitForRead(target: ChatKey, text: String) {
        val result = runBlocking {
            withTimeoutOrNull(12_000) {
                store.events.filter { it.affects(target) }.map { Unit }.onStart { emit(Unit) }.conflate()
                    .map { history(target).singleOrNull { it.text == text }?.state }.first { it == 16 }
            }
        }
        assertEquals("Seen state after notification action for ${text.take(9)}", 16, result)
    }

    @Test fun actionsApplyToTheirOwnProfileAndCannotClearANewerAlert() = launch("diguesNotices") { scenario ->
        dual()
        val account = if (store.profile?.name == first) active(first) else switch(first)
        val primary = requireNotNull(store.dialogs).all.single { it.isEncrypted && it.name == second && it.dmChatContact != null }
        val other = store.profiles.single { it.name == second }.id
        val contact = runBlocking { store.client.loadDialogs(other).all.single { it.name == first && it.isEncrypted && it.dmChatContact != null } }
        val from = ChatKey(account, primary.id)
        val to = ChatKey(other, contact.id)
        val prior = store.options
        val token = SystemClock.elapsedRealtime().toString()
        val initial = "Arribem d’hora a l’estació · $token"
        val newer = "Esperem al vestíbul · $token"
        val response = "Ja us veig · $token"
        val hidden = "Tenim els bitllets · $token"
        val last = "Sortim cap al centre · $token"
        val secondDraft = runBlocking { store.client.getDraft(to) }?.text
        scenario.onActivity { store.update { it.copy(notifications = true, notificationPreview = true, notificationSound = false) } }
        try {
            scenario.moveToState(Lifecycle.State.CREATED)
            // Silent updates of an existing notification only change the shade's content.
            val automation = instrumentation.uiAutomation
            automation.executeAndWaitForEvent({
                check(automation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_NOTIFICATIONS))
            }, { it.packageName?.toString() == "com.android.systemui" }, 6_000)
            val a = deliver(from, to, initial)
            val read = a.actions.single { it.title == value(R.string.d_mark_as_read) }.actionIntent
            val b = deliver(from, to, newer)
            val style = requireNotNull(NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(b))
            assertEquals(listOf(initial, newer), style.messages.takeLast(2).map { it.text.toString() })
            read.send()
            waitForRead(to, initial)
            assertEquals(10, runBlocking { history(to).single { it.text == newer }.state })
            val current = checkNotNull(notification(to))
            val reply = current.actions.single { it.remoteInputs?.isNotEmpty() == true }
            val fill = Intent()
            RemoteInput.addResultsToIntent(reply.remoteInputs, fill, Bundle().apply {
                putCharSequence(reply.remoteInputs.single().resultKey, response)
            })
            reply.actionIntent.send(app, 0, fill)
            awaitHistory(from) { lines -> lines.any { !it.isOutgoing && it.text == response } }
            waitForRead(to, newer)
            assertEquals(secondDraft, runBlocking { store.client.getDraft(to) }?.text)
            assertEquals(account, active(first))
            instrumentation.runOnMainSync { store.update { it.copy(notificationPreview = false) } }
            val redacted = deliver(from, to, hidden, preview = false)
            redacted.actions.single().actionIntent.send()
            waitForRead(to, hidden)
            instrumentation.runOnMainSync { store.update { it.copy(notificationPreview = true) } }
            val open = deliver(from, to, last)
            val fresh = requireNotNull(NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(open))
            assertEquals(listOf(last), fresh.messages.map { it.text.toString() })
            automation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_DISMISS_NOTIFICATION_SHADE)
            scenario.moveToState(Lifecycle.State.RESUMED)
            open.contentIntent.send()
            // The chat list can already contain the text before navigation has finished.
            visible(icon(R.string.d_attach), 15_000)
            visible(hasText(last))
            assertEquals(other, active(second))
            waitForRead(to, last)
            click(icon(R.string.d_back))
            assertEquals(account, switch(first))
        } finally {
            if (scenario.state == Lifecycle.State.CREATED) {
                instrumentation.uiAutomation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_DISMISS_NOTIFICATION_SHADE)
                scenario.moveToState(Lifecycle.State.RESUMED)
            }
            instrumentation.runOnMainSync {
                store.update { it.copy(notifications = prior.notifications, notificationPreview = prior.notificationPreview,
                    notificationSound = prior.notificationSound) }
            }
        }
    }

    @Test fun failedRemoteInputPreservesTheExistingDraftAndKeepsThePublicNotificationRedacted() =
        launch("diguesNotices") { scenario ->
            dual()
            val account = if (store.profile?.name == first) active(first) else switch(first)
            val another = store.profiles.single { it.name == second }.id
            val from = ChatKey(account, requireNotNull(store.dialogs).all.single {
                it.isEncrypted && it.name == second && it.dmChatContact != null
            }.id)
            val to = ChatKey(another, runBlocking { store.client.loadDialogs(another).all.single {
                it.isEncrypted && it.name == first && it.dmChatContact != null
            }.id })
            val old = runBlocking { store.client.getDraft(from)?.text }
            check(runBlocking { store.client.getDraft(to) } == null)
            val prior = store.options
            val token = SystemClock.elapsedRealtime().toString()
            val initial = "Quedem a la sortida? · $token"
            val one = "Seré a l’andana · $token"
            val two = "Arribo de seguida · $token"
            val automation = instrumentation.uiAutomation
            scenario.onActivity { store.update { it.copy(notifications = true, notificationPreview = true, notificationSound = false) } }
            try {
                scenario.moveToState(Lifecycle.State.CREATED)
                automation.executeAndWaitForEvent({
                    check(automation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_NOTIFICATIONS))
                }, { it.packageName?.toString() == "com.android.systemui" }, 6_000)
                deliver(from, to, initial)
                val route = MessageRoute(to, runBlocking { history(to).single { it.text == initial }.id })
                fun recover(text: String, expectSaved: Boolean): Notification {
                    val summary = if (expectSaved) value(R.string.d_your_reply_was_saved_as_a_draft) else text
                    automation.executeAndWaitForEvent({
                        val saved = runBlocking { withContext(Dispatchers.Main) { store.notifications.replyFailed(route, text) } }
                        assertEquals(expectSaved, saved)
                    }, {
                        notification(to)?.extras?.getCharSequence(Notification.EXTRA_TEXT)?.toString() == summary
                    }, 15_000)
                    return requireNotNull(notification(to)).also { notice ->
                        assertEquals(Notification.VISIBILITY_PRIVATE, notice.visibility)
                        val public = notice.publicVersion.extras.getCharSequence(Notification.EXTRA_TEXT).toString()
                        assertFalse(public.contains(token))
                        assertEquals(value(R.string.d_reply_not_sent), notice.extras.getCharSequence(Notification.EXTRA_TITLE))
                    }
                }
                assertTrue(recover(one, true).actions.isNullOrEmpty())
                assertEquals(one, runBlocking { store.client.getDraft(to)?.text })
                val existing = recover(two, false)
                assertTrue(existing.actions.single().remoteInputs.isNotEmpty())
                assertEquals(one, runBlocking { store.client.getDraft(to)?.text })
                assertEquals(old, runBlocking { store.client.getDraft(from)?.text })
                assertTrue(runBlocking { history(from).none { it.text == one || it.text == two } })
                runBlocking { store.client.markThrough(route) }
                waitForRead(to, initial)
            } finally {
                runBlocking {
                    val current = store.client.getDraft(to)
                    if (current?.text == one && current.file == null && current.quote == null) {
                        store.client.command("remove_draft", another, to.chatId)
                    }
                }
                automation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_DISMISS_NOTIFICATION_SHADE)
                if (scenario.state == Lifecycle.State.CREATED) scenario.moveToState(Lifecycle.State.RESUMED)
                instrumentation.runOnMainSync {
                    store.update { it.copy(notifications = prior.notifications, notificationPreview = prior.notificationPreview,
                        notificationSound = prior.notificationSound) }
                }
            }
        }
}
