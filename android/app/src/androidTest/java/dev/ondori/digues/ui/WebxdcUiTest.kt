package dev.ondori.digues.ui

import org.junit.Test
import android.accessibilityservice.AccessibilityService
import android.app.NotificationManager
import androidx.core.app.NotificationCompat
import androidx.test.platform.app.InstrumentationRegistry
import androidx.lifecycle.Lifecycle
import dev.ondori.digues.notifications.MessageNotifications
import org.junit.Assert.*
import android.content.Intent
import java.io.File
import androidx.test.espresso.Espresso.onView
import androidx.test.espresso.matcher.ViewMatchers.isAssignableFrom
import androidx.test.espresso.action.ViewActions
import dev.ondori.digues.domain.AppOrigin
import kotlinx.coroutines.*
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.PollDraft
import dev.ondori.digues.domain.PollState
import dev.ondori.digues.R
import dev.ondori.digues.MainActivity
import dev.ondori.digues.webxdc.AppWebView
import androidx.test.core.app.ActivityScenario
import androidx.core.view.allViews
import androidx.compose.ui.graphics.toPixelMap
import kotlinx.serialization.json.*
import kotlin.math.abs

@OptIn(ExperimentalTestApi::class)
internal class WebxdcUiTest : DualProfileFlow() {
    private val question = "On ens trobem dissabte?"
    private val options = listOf("Al pont de Pedra", "A la plaça del Vi")

    private fun peer(): ChatKey {
        dual()
        val account = active(first)
        val chat = requireNotNull(store.dialogs).all.single { it.isEncrypted && it.name == "Test Peer" }
        check(!chat.isGroup && !chat.isContactRequest)
        click(hasText(chat.name) and hasClickAction())
        visible(icon(R.string.d_attach))
        return ChatKey(account, chat.id)
    }

    private fun pollMessages(chat: ChatKey) = runBlocking {
        history(chat).filter { it.isOutgoing && it.viewType == "Webxdc" && it.fileName == PollDraft.FILE }
    }

    private fun state(key: MessageKey) = runBlocking {
        val info = store.client.webxdcInfo(key)
        check(info.isPoll && info.isAppSender)
        val result = requireNotNull(PollState.reduce(store.client.webxdcUpdates(key)))
        check(result.question == question && !result.anonymous && result.options.map { it.text } == options)
        info to result
    }

    @Test fun createPublicPollAndVoteInTheEncryptedChat() = launch("diguesNewPoll") {
        val chat = peer()
        check(pollMessages(chat).isEmpty())
        click(icon(R.string.d_attach))
        val tab = text(R.string.d_poll) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)
        ui.waitUntilExactlyOneExists(tab, 15_000)
        ui.onNode(tab).performScrollTo().performClick()
        val fields = hasSetTextAction() and hasAnyAncestor(isDialog())
        ui.waitUntilNodeCount(fields, 3, 8_000)
        ui.onNode(text(R.string.d_create) and hasClickAction()).assertIsNotEnabled()
        val inputs = ui.onAllNodes(fields)
        for ((i, value) in (listOf(question) + options).withIndex()) inputs[i].performTextReplacement(value)
        val privacy = text(R.string.d_anonymous_voting) and isToggleable()
        ui.onNode(privacy).performScrollTo().assertIsOn().performClick()
        ui.onNode(privacy).assertIsOff()
        click(text(R.string.d_create) and hasClickAction())
        visible(text(R.string.d_public_poll), 20_000)
        visible(text(R.string.d_no_votes))
        click(hasText(options.first()) and hasClickAction())
        visible(text(R.string.d_view_results) and hasStateDescription(value(R.string.d_1_vote)))
        visible(hasText("100%"))
        visible(hasText("0%"))
        click(text(R.string.d_view_results))
        visible(text(R.string.d_poll_results))
        visible(hasText(first) and hasAnyAncestor(isDialog()))
        click(text(R.string.d_done) and hasAnyAncestor(isDialog()))
        awaitHistory(chat) { list -> list.any { it.isOutgoing && it.viewType == "Webxdc" && it.state >= 26 } }
        val poll = pollMessages(chat).single()
        val (info, result) = state(MessageKey(chat.accountId, poll.id))
        assertEquals(1, result.total)
        assertEquals(listOf("o1"), result.votes[info.selfAddr])
    }

    private fun openPoll(): MessageKey {
        val chat = peer()
        val key = MessageKey(chat.accountId, pollMessages(chat).single().id)
        val (info, result) = state(key)
        check(result.total == 2 && result.votes[info.selfAddr] == listOf("o1"))
        visible(text(R.string.d_view_results))
        ui.onAllNodes(hasText("50%"), useUnmergedTree = true).assertCountEquals(2)
        return key
    }

    @Test fun resultSheetAndMenuKeepThePollVisible() = launch("diguesPollMenu") {
        openPoll()
        click(text(R.string.d_view_results))
        visible(text(R.string.d_poll_results))
        for (person in listOf(first, "Test Peer")) visible(hasText(person) and hasAnyAncestor(isDialog()))
        click(text(R.string.d_done) and hasAnyAncestor(isDialog()))
        val bubble = visible(hasText(question))
        val bounds = bubble.fetchSemanticsNode().boundsInRoot
        val before = ui.onRoot().captureToImage().toPixelMap()
        bubble.performTouchInput { longClick() }
        visible(text(R.string.d_open_as_app))
        val first = visible(text(R.string.d_open_as_app)).fetchSemanticsNode().boundsInRoot
        val last = visible(text(R.string.d_delete)).fetchSemanticsNode().boundsInRoot
        val room = bounds.top - (last.bottom - first.top)
        if (room >= 156 * app.resources.displayMetrics.density) {
            assertTrue("The menu covers the poll despite room above it ($last vs $bounds)", last.bottom <= bounds.top)
            val lifted = ui.onRoot().captureToImage().toPixelMap()
            var same = 0
            var total = 0
            val bands = IntArray(10)
            var biggest = 0f
            for (x in bounds.left.toInt() + 40 until bounds.right.toInt() - 40 step 4) {
                for (y in bounds.top.toInt() + 30 until bounds.bottom.toInt() - 30 step 4) {
                    val a = before[x, y]
                    val b = lifted[x, y]
                    val delta = abs(a.red - b.red) + abs(a.green - b.green) + abs(a.blue - b.blue)
                    if (delta < .085f) same++ else bands[((y - bounds.top) * 10 / bounds.height).toInt()]++
                    biggest = maxOf(biggest, delta)
                    total++
                }
            }
            assertTrue("Visible poll pixels retained $same/$total, changed by row ${bands.toList()}, max $biggest", same > total * .95f)
        }
    }

    private inner class Runner(
        private val activity: ActivityScenario<MainActivity>, val key: MessageKey, private val href: String? = null
    ) {
        fun ready(): AppWebView {
            var view: AppWebView? = null
            ui.waitUntil(20_000) {
                activity.onActivity { screen ->
                    view = screen.window.decorView.allViews.filterIsInstance<AppWebView>().singleOrNull()
                        ?.takeIf { it.isShown && it.progress == 100 && it.url == AppOrigin(key).navigate(href) }
                }
                view != null
            }
            return requireNotNull(view)
        }

        val browser = ready()

        fun script(body: String): JsonElement = runBlocking {
            val result = CompletableDeferred<String>()
            activity.onActivity {
                check(browser.isAttachedToWindow)
                browser.evaluateJavascript(body) { response -> result.complete(response) }
            }
            wire.parseToJsonElement(withTimeout(7_000) { result.await() })
        }

        fun waitFor(condition: String) {
            ui.waitUntil(15_000) { script(condition).jsonPrimitive.booleanOrNull == true }
        }
    }

    private fun openBrowser(activity: ActivityScenario<MainActivity>): Runner {
        val key = openPoll()
        visible(hasText(question)).performTouchInput { longClick() }
        click(text(R.string.d_open_as_app))
        visible(icon(R.string.d_minimize))
        return Runner(activity, key).apply {
            waitFor("document.querySelectorAll('.res-pct').length === 2")
            assertEquals(question, script("document.querySelector('.poll-q').textContent").jsonPrimitive.content)
            assertTrue(script("[...document.querySelectorAll('.res-pct')].every(e=>e.textContent==='50%')").jsonPrimitive.boolean)
        }
    }

    @Test fun bridgeKeepsIdentityAndMinimizedStateAndImportsThroughAndroid() = launch("diguesWebxdcBridge") { activity ->
        with(openBrowser(activity)) {
            val info = state(key).first
            assertTrue(script("""
                webxdc.selfAddr===${JsonPrimitive(info.selfAddr)} && webxdc.selfName===${JsonPrimitive(first)}
                && webxdc.isAppSender && !webxdc.isBroadcast
                && webxdc.sendUpdateInterval===${info.sendUpdateInterval} && webxdc.sendUpdateMaxSize===${info.sendUpdateMaxSize}
                && window.RTCPeerConnection===undefined && window.WebSocket===undefined
                && navigator.geolocation===undefined && navigator.mediaDevices===undefined
            """).jsonPrimitive.boolean)
            script("window.__marker='Girona'")
            click(icon(R.string.d_minimize))
            visible(text(R.string.d_view_results))
            click(hasText(info.title) and hasClickAction() and !text(R.string.d_public_poll))
            visible(icon(R.string.d_minimize))
            assertSame(browser, ready())
            assertEquals("Girona", script("window.__marker").jsonPrimitive.content)

            val directory = File(app.cacheDir, "shared").apply { mkdirs() }
            val document = File.createTempFile("horaris-", ".txt", directory)
            val contents = "Girona · plaça de l’Àngel\n09.15 🚂"
            try {
                document.writeText(contents)
                script("""
                    document.addEventListener("click", event => {
                        event.preventDefault()
                        event.stopImmediatePropagation()
                        webxdc.importFiles({extensions:['.txt'], mimeTypes:['text/plain']}).then(async files => {
                            window.__imported = files.length===1 && files[0].name===${JsonPrimitive(document.name)}
                                && await files[0].text()===${JsonPrimitive(contents)}
                        })
                    }, {capture:true, once:true})
                    true
                """)
                choose(Intent.ACTION_OPEN_DOCUMENT, document) {
                    onView(isAssignableFrom(AppWebView::class.java)).perform(ViewActions.click())
                }
                waitFor("window.__imported!==undefined")
                assertTrue(script("window.__imported").jsonPrimitive.boolean)
            } finally { document.delete() }

            script("webxdc.sendToChat({text:'Horaris de Girona',file:{name:'horaris.txt',plainText:'09.15'}});true")
            visible(text(R.string.d_send_to_another_chat))
            visible(hasSetTextAction() and hasAnyAncestor(isDialog())).performTextReplacement("Test Peer")
            click(hasText("Test Peer") and hasClickAction() and hasAnyAncestor(hasScrollAction()) and !hasSetTextAction())
            visible(hasText("horaris.txt", substring = true) and hasAnyAncestor(isDialog()))
            click(text(R.string.d_cancel) and hasAnyAncestor(isDialog()))
            assertSame(browser, ready())
        }
    }

    @Test fun replacementListenerReplaysFromItsOwnSerial() = launch("diguesWebxdcReplay") { activity ->
        with(openBrowser(activity)) {
            val serials = runBlocking { store.client.webxdcUpdates(key).map { it.jsonObject.getValue("serial").jsonPrimitive.long } }
            check(serials.size >= 3)
            script("""
                window.__items=[]
                webxdc.setUpdateListener(() => {
                    webxdc.setUpdateListener(u => window.__items.push(u.serial), 0)
                }, 0).then(() => window.__done=true)
                true
            """)
            waitFor("window.__done===true")
            assertEquals(serials, script("window.__items").jsonArray.map { it.jsonPrimitive.long })
            script("webxdc.getAllUpdates().then(items=>window.__serials=items.map(u=>u.serial)); true")
            waitFor("Array.isArray(window.__serials)")
            assertEquals(serials, script("window.__serials").jsonArray.map { it.jsonPrimitive.long })
            assertTrue(script("""
                (()=>{try { webxdc.setUpdateListener(()=>{},4294967296); return false }
                      catch (error) { return error instanceof TypeError }})()
            """).jsonPrimitive.boolean)
        }
    }

    @Test fun deletingAnOpenLocalAppClosesItsWindowAndRemovesItsSite() = launch("diguesWebxdcDelete") { activity ->
        dual()
        val account = active(first)
        val row = requireNotNull(store.dialogs).all.single { it.isSelfTalk }
        val chat = ChatKey(account, row.id)
        val prompt = "Quin tren agafem?"
        check(runBlocking { store.client.getDraft(chat) } == null)
        val before = runBlocking { history(chat) }.map { it.id }
        val core = store.client
        val id = runBlocking {
            val file = store.webxdc.preparePoll()
            core.sendMsg(chat, MessageData(viewtype = "Webxdc", file = file.path, filename = PollDraft.FILE))
        }
        check(id !in before && id > 9)
        val key = MessageKey(account, id)
        try {
            runBlocking {
                val poll = PollDraft(prompt, listOf("09.15", "10.30"))
                val update = poll.creation(core.webxdcInfo(key).selfAddr)
                core.webxdcUpdate(key, update.envelope(requireNotNull(PollState.create(update))))
            }
            click(hasText(row.name) and hasClickAction())
            visible(hasText(prompt))
            visible(hasText("09.15") and hasClickAction()).performTouchInput { longClick() }
            ui.waitUntilAtLeastOneExists(text(R.string.d_open_as_app) or text(R.string.d_1_vote), 8_000)
            val snapshot = runBlocking { PollState.reduce(core.webxdcUpdates(key)) }
            assertEquals("Holding an option must not submit a vote", 0, snapshot?.total)
            click(text(R.string.d_open_as_app))
            visible(icon(R.string.d_minimize))
            val browser = Runner(activity, key)
            browser.waitFor("document.querySelector('.poll-q')?.textContent===${JsonPrimitive(prompt)}")
            browser.script("localStorage.setItem('test','private'); true")
            val marker = File(File(app.noBackupFilesDir, "webxdc"), AppOrigin(key).host)
            assertTrue(marker.isFile)
            runBlocking { core.deleteMessages(account, listOf(id)) }
            ui.waitUntil(20_000) { !marker.exists() }
            ui.onAllNodes(icon(R.string.d_minimize)).assertCountEquals(0)
            ui.onAllNodes(hasText(prompt)).assertCountEquals(0)
            visible(icon(R.string.d_attach))
            assertEquals(before, runBlocking { history(chat) }.map { it.id })
        } finally {
            runBlocking {
                if (id in core.existingMessages(account, listOf(id))) core.deleteMessages(account, listOf(id))
            }
        }
    }

    @Test fun tappingAnInfoMessageNavigatesTheSameOpenAppToItsFragment() = launch("diguesAppInfo") { activity ->
        dual()
        val here = testGroup(active(first))
        val there = testGroup(store.profiles.single { it.name == second }.id)
        val core = store.client
        val filename = "Horaris-Girona.xdc"
        val stops = listOf("Andana de Girona" to "#girona", "Andana de Figueres" to "#figueres")
        val key = runBlocking {
            val existing = history(there).singleOrNull { it.fileName == filename && it.isOutgoing }
            val id = existing?.id ?: run {
                val file = File.createTempFile("timetable-", ".xdc", app.cacheDir)
                try {
                    java.util.zip.ZipOutputStream(file.outputStream()).use { archive ->
                        fun write(name: String, data: String) {
                            archive.putNextEntry(java.util.zip.ZipEntry(name))
                            archive.write(data.toByteArray())
                            archive.closeEntry()
                        }
                        write("manifest.toml", "name = \"Horaris de tren\"\n")
                        write("index.html", """<!doctype html><meta charset="utf-8">
                            <meta name="viewport" content="width=device-width, initial-scale=1">
                            <script src="webxdc.js"></script>
                            <style>body{margin:24px;font:17px sans-serif;color:#352032}
                            h1{color:#A9309A} section{display:none}section:target{display:block}</style>
                            <section id="girona"><h1>Girona</h1><p>09.15 · Andana 2</p></section>
                            <section id="figueres"><h1>Figueres</h1><p>09.48 · Andana 1</p></section>""")
                    }
                    core.sendMsg(there, MessageData(viewtype = "Webxdc", file = file.path, filename = filename))
                } finally { file.delete() }
            }
            val outgoing = MessageKey(there.accountId, id)
            val timeline = history(there)
            for ((label, href) in stops) {
                if (timeline.none { it.parentId == id && it.text == label }) {
                    core.webxdcUpdate(outgoing, """{"payload":{},"info":"$label","href":"$href"}""")
                }
            }
            val delivered = awaitHistory(here) { messages ->
                stops.all { (label, _) -> messages.any { it.text == label && it.isInfo } }
            }
            val app = delivered.single { it.fileName == filename && !it.isOutgoing }
            for ((label, href) in stops) {
                val event = delivered.single { it.text == label && it.isInfo }
                assertEquals(app.id, event.parentId)
                assertEquals("WebxdcInfoMessage", event.systemMessageType)
                assertEquals(href, core.rpc<String?>("get_webxdc_href", here.accountId, event.id))
            }
            MessageKey(here.accountId, app.id)
        }
        openGroup()
        fun show(index: Int): Runner {
            val (label, href) = stops[index]
            val row = hasText(label) and hasClickAction()
            ui.onNode(hasScrollToIndexAction()).performScrollToNode(row)
            click(row)
            visible(icon(R.string.d_minimize))
            return Runner(activity, key, href).also {
                it.waitFor("document.querySelector(':target')?.id===location.hash.slice(1)")
            }
        }
        val browser = show(0)
        browser.script("window.seat = 17")
        click(icon(R.string.d_minimize))
        ui.waitUntilDoesNotExist(icon(R.string.d_minimize))
        val next = show(1)
        assertSame(browser.browser, next.browser)
        assertEquals(17, next.script("window.seat").jsonPrimitive.int)
        click(icon(R.string.d_close) and hasClickAction())
        ui.waitUntilDoesNotExist(icon(R.string.d_minimize))
        assertEquals(here.accountId, active(first))
    }

    @Test fun appNotificationResolvesTheReceivingProfileAndTheExactLocation() = launch("diguesAppNotify") { scenario ->
        dual()
        val sending = testGroup(active(first))
        val receiving = testGroup(store.profiles.single { it.name == second }.id)
        val filename = "Horaris-Girona.xdc"
        fun timetable(chat: ChatKey) = runBlocking {
            MessageKey(chat.accountId, history(chat).single { it.fileName == filename }.id)
        }
        val from = timetable(sending)
        val to = timetable(receiving)
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        val manager = checkNotNull(app.getSystemService(NotificationManager::class.java))
        val label = "Canvi d’andana a Figueres"
        val token = android.os.SystemClock.elapsedRealtime().toString()
        val update = """{"payload":{"time":"$token"},"notify":{"*":"$label"},"info":"$label","href":"#figueres"}"""
        val original = store.options
        fun notice() = manager.activeNotifications.singleOrNull {
            it.id == MessageNotifications.NOTIFICATION && it.tag == "chat/${receiving.accountId}/${receiving.chatId}"
        }?.notification
        scenario.onActivity { store.update { it.copy(notifications = true, notificationPreview = true, notificationSound = false) } }
        try {
            scenario.moveToState(Lifecycle.State.CREATED)
            automation.executeAndWaitForEvent({
                check(automation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_NOTIFICATIONS))
            }, { it.packageName?.toString() == "com.android.systemui" }, 6_000)
            val previous = notice()?.`when`
            automation.executeAndWaitForEvent({
                runBlocking { store.client.webxdcUpdate(from, update) }
            }, {
                (it.packageName?.toString() in setOf(app.packageName, "com.android.systemui")) &&
                    notice()?.let { alert -> alert.`when` != previous } == true
            }, 45_000)
            val alert = requireNotNull(notice())
            val style = requireNotNull(NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(alert))
            assertEquals(label, style.messages.last().text.toString())
            assertEquals(second, alert.extras.getCharSequence(android.app.Notification.EXTRA_SUB_TEXT).toString())
            automation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_DISMISS_NOTIFICATION_SHADE)
            scenario.moveToState(Lifecycle.State.RESUMED)
            alert.contentIntent.send()
            visible(icon(R.string.d_minimize), 20_000)
            assertEquals(receiving.accountId, active(second))
            val web = Runner(scenario, to, "#figueres")
            web.waitFor("document.querySelector(':target')?.id==='figueres'")
            click(icon(R.string.d_close) and hasClickAction())
            visible(icon(R.string.d_attach))
            click(icon(R.string.d_back))
            assertEquals(sending.accountId, switch(first))
        } finally {
            if (scenario.state == Lifecycle.State.CREATED) {
                automation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_DISMISS_NOTIFICATION_SHADE)
                scenario.moveToState(Lifecycle.State.RESUMED)
            }
            scenario.onActivity {
                store.update { it.copy(notifications = original.notifications, notificationPreview = original.notificationPreview,
                    notificationSound = original.notificationSound) }
            }
        }
    }
}
