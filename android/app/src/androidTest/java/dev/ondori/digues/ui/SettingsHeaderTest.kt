package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import com.google.zxing.RGBLuminanceSource
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.DeepLink
import dev.ondori.digues.domain.inspectLink
import kotlin.math.ceil

internal class SettingsHeaderTest : DualProfileFlow() {
    private val settings get() = text(R.string.d_settings) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)
    private fun field(label: Int) = hasSetTextAction() and text(label)

    @Test fun changingAndDiscardingEditsOnlyTouchesTheChosenProfile() = launch("diguesHeader") { activity ->
        dual()
        val account = active(first)
        val other = store.profiles.single { it.id != account }
        val me = requireNotNull(store.profile)
        fun status(id: Long) = runBlocking { store.client.getConfig(id, "selfstatus") }
        val original = status(account)
        val theirs = status(other.id)
        click(settings)
        val firstRow = visible(text(R.string.d_profiles) and hasClickAction()).fetchSemanticsNode().boundsInRoot
        val secondRow = visible(text(R.string.d_add_profile)).fetchSemanticsNode().boundsInRoot
        val scale = app.resources.displayMetrics.density
        assertEquals(ceil(12f * scale), firstRow.left, 1f)
        assertTrue(firstRow.height >= ceil(50f * scale))
        assertEquals(firstRow.bottom, secondRow.top, 1f)
        ui.onNode(text(R.string.d_share_digues)).performScrollTo()
        visible(text(R.string.d_settings) and !settings)
        ui.onNode(icon(R.string.d_change_photo)).assertDoesNotExist()
        click(icon(R.string.d_edit))
        visible(field(R.string.d_display_name)).performTextReplacement(" ")
        visible(icon(R.string.d_done)).assertIsNotEnabled()
        visible(field(R.string.d_bio)).performTextReplacement("Passeig per la Devesa")
        click(icon(R.string.d_back))
        visible(hasText(first))
        assertEquals(first, store.profile?.name)
        assertTrue(original == status(account))
        val caption = "Un cap de setmana a Girona"
        check(caption != original)
        try {
            fun update(next: String) {
                click(icon(R.string.d_edit))
                visible(field(R.string.d_display_name)).assertTextContains(first)
                visible(field(R.string.d_bio)).performTextReplacement(next)
                click(icon(R.string.d_done))
                visible(icon(R.string.d_edit))
                ui.waitUntil(7_000) { store.profile?.bio.orEmpty() == next }
                assertEquals(first, store.profile?.name)
                assertEquals(me.photo, store.profile?.photo)
                assertTrue(theirs == status(other.id))
                assertNull(store.error)
            }
            update(caption)
            assertTrue(caption == status(account))
            activity.recreate()
            ui.waitForIdle()
            click(settings)
            visible(hasText(caption))
            update(me.bio.orEmpty())
        } finally {
            if (status(account) != original) runBlocking { store.client.setConfig(account, "selfstatus", original) }
        }
        assertTrue(original == status(account))
    }

    private fun verifyFormats(id: Long, kind: String) {
        val group = kind != "VerifyContact"
        val standard = text(R.string.d_standard) and isSelectable()
        val share = text(if (group) R.string.d_share_link else R.string.d_share_my_link)
        val copy = text(if (group) R.string.d_copy_link else R.string.d_copy_my_link)
        visible(share)
        val code = icon(R.string.d_qr_code) and !hasClickAction()
        val image = ui.onNode(code)
        val all = SemanticsMatcher("all") { true }
        ui.waitUntil(7_000) {
            ui.onAllNodes(all).fetchSemanticsNodes().any { code.matches(it) && it.boundsInRoot.width > 0 }
        }
        visible(share).assertIsEnabled()
        visible(icon(R.string.android_share_qr)).assertIsEnabled()
        val original = image.fetchSemanticsNode().boundsInRoot
        val other = store.profiles.single { it.id != id }.id
        val clipboard = app.getSystemService(android.content.ClipboardManager::class.java)
        var firstLink: String? = null
        for (raw in listOf(false, true, false)) {
            if (firstLink != null) click(if (raw) standard else text(R.string.d_digues) and isSelectable())
            if (raw) visible(standard).assertIsSelected() else visible(standard).assertIsNotSelected()
            ui.waitForIdle()
            assertEquals(original, image.fetchSemanticsNode().boundsInRoot)
            val bitmap = image.captureToImage()
            val pixels = IntArray(bitmap.width * bitmap.height)
            bitmap.readPixels(pixels)
            assertEquals("Unexpected invite logo for $kind", !raw, hasInviteIcon(pixels))
            val decoded = requireNotNull(readQr(RGBLuminanceSource(bitmap.width, bitmap.height, pixels))) {
                "Unreadable QR, standard=$raw"
            }
            val link = DeepLink.parse(decoded) as DeepLink.Qr
            if (firstLink == null) firstLink = link.code
            assertTrue(firstLink == link.code)
            assertTrue(decoded == if (raw) link.code else DeepLink.shareable(link.code))
            // A second request to generate a QR would mint a new authentication token.
            val own = runBlocking { store.client.checkQr(id, link.code).kind }
            val foreign = runBlocking { store.client.checkQr(other, link.code).kind }
            assertEquals("withdraw$kind", own)
            assertEquals("ask$kind", foreign)
            click(copy)
            visible(text(R.string.d_copied))
            assertTrue(clipboard.primaryClip?.getItemAt(0)?.text?.toString() == decoded)
            if (android.os.Build.VERSION.SDK_INT >= 28) clipboard.clearPrimaryClip()
        }
    }

    @Test fun displayedQrDecodesToTheActiveInviteOnBothAccounts() = launch("diguesProfileQr") {
        dual()
        if (store.profile?.name != first) switch(first)
        try {
            for (name in listOf(first, second)) {
                if (store.profile?.name != name) switch(name)
                val id = active(name)
                click(settings)
                click(icon(R.string.d_qr_code))
                verifyFormats(id, "VerifyContact")
                click(icon(R.string.d_close))
                ui.waitForIdle()
                click(text(R.string.d_chats) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))
            }
        } finally {
            if (store.profile?.name == second) ui.runOnIdle { store.action { store.switchTo(store.profiles.single { it.name == first }.id) } }
            active(first)
        }
    }

    @Test fun groupAndBroadcastUseTheirOwnInviteNotTheProfile() = launch("diguesGroupQr") {
        dual()
        val account = active(first)
        for ((title, kind) in listOf("Girona en tren" to "VerifyGroup", "Horaris de Girona" to "JoinBroadcast")) {
            val row = hasText(title) and hasClickAction()
            click(row)
            visible(icon(R.string.d_attach))
            click(row)
            click(text(R.string.d_invite_link) and hasClickAction())
            verifyFormats(account, kind)
            click(icon(R.string.d_close))
            click(icon(R.string.d_back))
            visible(icon(R.string.d_attach))
            click(icon(R.string.d_back))
            visible(icon(R.string.d_new_message))
        }
    }

    @Test fun pastingAnInviteFromAContactNeedsAConfirmation() = launch("diguesPasteLink") { activity ->
        dual()
        val account = active(first)
        val contact = store.profiles.single { it.id != account }
        val link = runBlocking { store.client.getChatSecurejoinQrCode(contact.id) }
        val label = runBlocking { store.client.inspectLink(account, link) }.label
        val before = runBlocking { store.client.getChatlistEntries(account, null).toSet() }
        val clipboard = app.getSystemService(android.content.ClipboardManager::class.java)
        click(text(R.string.d_contacts) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))
        click(text(R.string.d_new_contact) and hasClickAction())
        visible(text(R.string.d_scan_qr_code))
        val action = text(R.string.d_paste_a_link) and hasClickAction()
        try {
            activity.onActivity { clipboard.setPrimaryClip(android.content.ClipData.newPlainText(null, "   ")) }
            click(action)
            visible(text(R.string.d_no_link_copied))
            click(text(R.string.d_ok))
            val message = app.getString(R.string.d_chat_with_me_on_digues_arg, DeepLink.shareable(link))
            for (item in listOf(message, link, link.substringAfter('#'))) {
                activity.onActivity { clipboard.setPrimaryClip(android.content.ClipData.newPlainText(null, item)) }
                click(action)
                visible(hasText(app.getString(R.string.d_chat_with_arg, label)))
                visible(text(R.string.d_start_chat))
                click(text(R.string.d_cancel))
                visible(hasSetTextAction()).assertTextContains("")
                assertEquals(account, store.accountId)
                assertEquals(before, runBlocking { store.client.getChatlistEntries(account, null).toSet() })
            }
        } finally {
            if (android.os.Build.VERSION.SDK_INT >= 28) clipboard.clearPrimaryClip()
        }
    }

    @Test fun focusScrollingStaysPutAndSlowFingerDragsSnapByHalfAnAvatar() = launch("diguesHeaderFocus") {
        require(store.profile?.name == first && !store.power.reduceMotion)
        click(settings)
        val marker = text(R.string.d_stickers_and_gifs)
        val page = visible(hasScrollAction() and hasAnyDescendant(marker))
        val scale = app.resources.displayMetrics.density
        fun offset() = page.fetchSemanticsNode().config[SemanticsProperties.VerticalScrollAxisRange].value()
        val focus = 18f * scale
        assertEquals(0f, offset(), 1f)
        page.performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.ScrollBy) { it(0f, focus) }
        ui.waitForIdle()
        assertEquals(focus, offset(), 1f)
        fun drag(distance: Int) {
            page.performTouchInput {
                val end = center.copy(y = center.y - scale * distance)
                down(center)
                for (i in 1..10) moveTo(androidx.compose.ui.geometry.lerp(center, end, i / 10f), 25L)
                moveTo(end, 180L)
                up()
            }
            ui.waitForIdle()
        }
        drag(22)
        assertEquals(0f, offset(), 1f)
        drag(95)
        assertTrue("The expanded avatar must clear the top edge after release", offset() > 95f * scale)
    }
}
