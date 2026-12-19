package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.Manifest
import android.content.Intent
import android.graphics.Bitmap
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import java.io.File

internal class RelayUiTest : DualProfileFlow() {
    private fun closeSheet() {
        val handle = SemanticsMatcher.keyIsDefined(SemanticsActions.Dismiss)
        visible(handle).performSemanticsAction(SemanticsActions.Dismiss)
        ui.waitForIdle()
    }

    private fun relays() {
        click(text(R.string.d_settings) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))
        click(text(R.string.d_relays) and hasClickAction())
        visible(text(R.string.d_your_relays))
    }

    private fun prompt(action: Int, url: String) {
        click(text(action) and hasClickAction())
        visible(hasSetTextAction()).performTextReplacement(url)
        click(text(R.string.d_save))
    }

    @Test fun scannedProxiesWaitForConfirmationAndDeletingAnActiveProxyDisablesIt() =
        launch("diguesProxies", listOf(Manifest.permission.CAMERA)) {
            dual()
            val id = active(first)
            val other = store.profiles.single { it.id != id }.id
            val socks = "socks5://127.0.0.1:19850"
            val http = "http://localhost:19191"
            val offline = store.options.offline
            check(!store.inCall && !store.sharingLocation)
            fun state(profile: Long) = runBlocking { store.client.proxyList(profile) }
            val before = state(id)
            val previous = state(other)
            check(!before.enabled && before.urls.isEmpty())
            val document = File.createTempFile("proxy-", ".png", File(app.cacheDir, "shared").also { it.mkdirs() })
            val toggle = text(R.string.d_use_proxy) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Switch)
            fun verify(on: Boolean, vararg urls: String) {
                visible(toggle and isEnabled() and (if (on) isOn() else isOff()))
                val list = state(id)
                assertEquals(on, list.enabled)
                assertEquals(urls.toList(), list.urls)
                assertEquals(if (on) urls.first() else null, list.active)
                assertTrue(store.options.offline)
                assertEquals(id, store.accountId)
                val unchanged = state(other)
                assertEquals(previous.enabled, unchanged.enabled)
                assertEquals(previous.urls, unchanged.urls)
            }
            fun scan() {
                click(text(R.string.d_scan_qr_code))
                choose(Intent.ACTION_GET_CONTENT, document) { click(icon(R.string.d_choose_qr_screenshot)) }
                visible(hasText(app.getString(R.string.d_connect_through_the_proxy_arg_arg, "localhost", "19191")))
            }
            fun delete(host: String) {
                click(icon(R.string.d_more) and hasAnyAncestor(hasText(host)))
                click(text(R.string.d_delete))
                visible(text(R.string.d_delete_proxy))
                click(text(R.string.d_delete) and hasAnyAncestor(isDialog()))
            }
            try {
                checkNotNull(runBlocking { qrBitmap(http) }).let { image ->
                    document.outputStream().use { check(image.compress(Bitmap.CompressFormat.PNG, 100, it)) }
                }
                ui.runOnIdle { store.update { it.copy(offline = true) } }
                runBlocking { store.client.stopIOForAllAccounts() }
                relays()
                click(text(R.string.d_proxy) and hasClickAction())
                verify(false)
                prompt(R.string.d_add_proxy, "https://example.org/a")
                visible(text(R.string.d_digues_supports_socks5_shadowsocks_and_http_proxies))
                click(text(R.string.d_ok))
                verify(false)
                prompt(R.string.d_add_proxy, socks)
                visible(hasText("127.0.0.1"))
                verify(true, socks)
                click(toggle)
                verify(false, socks)
                click(toggle)
                verify(true, socks)
                scan()
                assertEquals(socks, state(id).active)
                click(text(R.string.d_cancel))
                verify(true, socks)
                scan()
                click(text(R.string.d_use_proxy) and hasClickAction() and hasAnyAncestor(isDialog()))
                visible(hasText("localhost"))
                verify(true, http, socks)
                click(hasText("127.0.0.1") and hasClickAction())
                verify(true, socks, http)
                visible(icon(R.string.d_in_use))
                val host = hasText("127.0.0.1") and hasClickAction()
                visible(host).performTouchInput { swipeRight() }
                visible(text(R.string.d_share_link))
                closeSheet()
                visible(host).performTouchInput { longClick() }
                visible(text(R.string.d_share))
                click(text(R.string.d_delete))
                click(text(R.string.d_cancel))
                visible(host).performTouchInput { swipeLeft() }
                visible(text(R.string.d_delete_proxy))
                click(text(R.string.d_cancel))
                verify(true, socks, http)
                delete("127.0.0.1")
                verify(false, http)
                delete("localhost")
                verify(false)
                ui.onNode(text(R.string.d_proxies)).assertDoesNotExist()
            } finally {
                document.delete()
                runBlocking {
                    val current = store.client.proxyList(id)
                    check(current.urls.all { it == http || it == socks })
                    if (current.enabled) store.client.setConfig(id, "proxy_enabled", "0")
                    if (current.urls.isNotEmpty()) store.client.setConfig(id, "proxy_url", null)
                }
                ui.runOnIdle { store.update { it.copy(offline = offline) } }
            }
        }

    @Test fun relayInspectionAndDiscoveryNeverChangeAccountsAndOnlyTheAddedTransportIsRemoved() = launch("diguesRelays") {
        dual()
        val id = active(first)
        val other = store.profiles.single { it.id != id }.id
        fun addresses(profile: Long) = runBlocking { store.client.listTransports(profile).map { it.addr } }
        val original = addresses(id).single()
        val otherAddresses = addresses(other)
        val domain = "nine.testrun.org"
        check(relayDomain(original) == domain && !store.options.offline)
        fun checkOriginal() {
            check(addresses(id) == listOf(original))
            check(addresses(other) == otherAddresses)
            check(store.accountId == id)
        }
        fun promptLabel(label: String) = hasText(app.getString(
            R.string.d_add_arg_as_a_relay_for_arg_contacts_will_reach_you_through_it_too, label, first))
        fun row(value: String) = hasText(value) and hasClickAction()
        relays()
        visible(row(original)).performTouchInput { swipeLeft() }
        ui.onNode(text(R.string.d_remove_relay)).assertDoesNotExist()
        click(row(original))
        visible(text(R.string.d_copy_address))
        ui.onNode(text(R.string.d_remove_relay)).assertDoesNotExist()
        closeSheet()
        val discovered = runBlocking { store.client.discoverRelays().filter { it.first != domain } }
        ui.onNode(text(R.string.d_discover_from_contacts)).performScrollTo().assertIsDisplayed().performClick()
        if (discovered.isEmpty()) visible(text(R.string.d_no_new_relays)) else {
            val result = app.resources.getQuantityString(R.plurals.d_found_count_new_relay_inflect_true,
                discovered.size, discovered.size)
            visible(hasText(result))
        }
        ui.onNode(row(domain)).assertDoesNotExist()
        prompt(R.string.d_paste_a_link, "mailto:qa@example.org")
        visible(text(R.string.d_scan_a_chatmail_relay_or_email_login_qr_code))
        click(text(R.string.d_ok))
        prompt(R.string.d_paste_a_link, "dclogin://qa@relay.example/?p=localTestOnly&v=1")
        visible(promptLabel("qa@relay.example"))
        ui.onNode(hasText("localTestOnly", substring = true)).assertDoesNotExist()
        click(text(R.string.d_cancel))
        prompt(R.string.d_paste_a_link, "DCACCOUNT:https://$domain/new")
        visible(promptLabel(domain))
        click(text(R.string.d_cancel))
        checkOriginal()
        prompt(R.string.d_custom_server_name, domain.uppercase())
        visible(promptLabel(domain))
        click(text(R.string.d_add) and hasClickAction())
        visible(text(R.string.d_relay_added), 90_000)
        val current = addresses(id)
        check(current.size == 2 && original in current)
        val additional = current.single { it != original }
        check(relayDomain(additional) == domain)
        try {
            val extra = row(additional)
            visible(extra).performTouchInput { swipeLeft() }
            visible(text(R.string.d_remove_relay))
            click(text(R.string.d_cancel))
            check(addresses(id) == current)
            visible(extra).performTouchInput {
                swipe(Offset(.88f * width, height / 2f), Offset(.61f * width, height / 2f), 420)
            }
            click(icon(R.string.d_remove_relay))
            click(text(R.string.d_remove) and hasClickAction())
            visible(text(R.string.d_messages_reach_you_on_each_of_these_addresses))
            ui.onNode(extra).assertDoesNotExist()
            visible(row(original))
            checkOriginal()
        } finally {
            if (addresses(id) == current) runBlocking { store.client.removeRelay(id, additional) }
        }
    }
}
