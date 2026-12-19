package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.core.getAllAccountIds
import dev.ondori.digues.domain.DeepLink
import java.io.File
import kotlinx.coroutines.flow.*

internal class OnboardingUiTest : DeviceFlow() {
    @Test fun createFirstEncryptedProfile() = launch("diguesOnboard") {
        check(store.accountId == null && runBlocking { store.client.getAllAccountIds().isEmpty() })
        visible(text(R.string.d_what_shall_we_do_what_shall_we_say))
        visible(text(R.string.d_say_we_re_minairons_pyrenean_sprites))
        visible(text(R.string.d_and_that_digues_means_say_in_catalan))
        click(text(R.string.d_i_already_have_a_profile))
        visible(text(R.string.d_scan_qr_code))
        visible(text(R.string.d_or_restore_from_a_backup))
        visible(text(R.string.d_link_this_device)).assertIsNotEnabled()
        click(icon(R.string.d_back))
        click(text(R.string.d_get_started))
        visible(text(R.string.d_continue)).assertIsNotEnabled()
        visible(hasSetTextAction()).performTextReplacement("Ada Digues")
        click(text(R.string.d_continue))
        visible(hasText("nine.testrun.org"))
        visible(text(R.string.d_privacy_policy))
        click(text(R.string.d_change))
        visible(hasSetTextAction()).performTextReplacement("not a relay")
        visible(icon(R.string.d_done)).assertIsNotEnabled()
        visible(hasSetTextAction()).performTextReplacement("nine.testrun.org")
        click(icon(R.string.d_done))
        click(text(R.string.d_create_profile))
        runBlocking {
            withTimeout(120_000L) { snapshotFlow { store.profile != null || store.error != null }.first { it } }
        }
        assertNull(store.error)
        visible(text(R.string.android_welcome_backup))
        click(text(R.string.d_not_now))
        visible(text(R.string.d_your_profile_is_ready))
        visible(icon(R.string.d_qr_code))
        visible(text(R.string.d_share_my_link)).assertIsEnabled()
        click(text(R.string.d_not_now))
        visible(icon(R.string.d_new_message), 20_000)
        assertEquals("Ada Digues", store.profiles.single().name)
        val invite = File(app.filesDir, "invite.txt").readText().trim()
        assertTrue(DeepLink.parse(invite) is DeepLink.Qr)
    }
}
