package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.domain.AppCatalog
import dev.ondori.digues.domain.AppPin
import kotlinx.coroutines.runBlocking

@OptIn(ExperimentalTestApi::class)
internal class AppCatalogUiTest : DualProfileFlow() {
    private val custom = "https://catalog.example.org/unavailable/"

    private fun tab(id: Int) = text(id) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)
    private fun row(id: Int) = text(id) and hasClickAction()
    private fun chooseTab(id: Int) {
        val tab = tab(id)
        ui.waitUntilExactlyOneExists(tab, 15_000)
        ui.onNode(tab).performScrollTo().performClick()
        ui.waitForIdle()
    }

    @Test fun failedSourceCanRecoverTheCachedDefaultWithoutForgettingTheCustomAddress() = launch("diguesAppCatalog") {
        dual()
        val account = active(first)
        val before = store.options
        require(!before.offline)
        val lib = store.appLibrary
        val current = runBlocking { lib.fetch(account, AppCatalog.digues, force = true) }
        val example = current.first { it.id != AppPin.POLL_ID }
        lib.forget(account)
        assertNull(lib.cached(account, AppCatalog.digues))
        assertEquals(current, runBlocking { lib.saved(account, AppCatalog.digues) })
        assertNull(lib.cached(store.profiles.single { it.name == second }.id, AppCatalog.digues))
        lib.forget(account)
        try {
            ui.runOnIdle { store.update { it.copy(offline = true, catalogUrl = custom, customCatalog = custom) } }
            openGroup()
            click(icon(R.string.d_attach))
            chooseTab(R.string.d_app)
            visible(hasText("catalog.example.org"))
            click(row(R.string.d_retry))
            visible(text(R.string.d_couldn_t_load_apps))
            ui.onNode(hasText(example.name)).assertDoesNotExist()
            click(row(R.string.d_use_default_catalog))
            assertEquals(AppCatalog.digues, store.options.catalogUrl)
            assertEquals(custom, store.options.customCatalog)
            visible(hasText(example.name) and hasClickAction())
            ui.onNode(text(R.string.d_couldn_t_load_apps)).assertDoesNotExist()
            ui.onNode(row(R.string.d_use_default_catalog)).assertDoesNotExist()
            assertEquals(current, lib.cached(account, AppCatalog.digues))
            val field = hasSetTextAction() and hasAnyAncestor(isDialog())
            visible(field).performTextReplacement("  " + example.name.uppercase() + "  ")
            visible(hasText(example.name) and hasClickAction())
            click(row(if (example.category == "game") R.string.d_tools else R.string.d_games))
            ui.onNode(hasText(example.name) and hasClickAction()).assertDoesNotExist()
            click(row(R.string.d_all))
            click(hasText(example.name) and hasClickAction())
            click(row(R.string.d_cancel))
            assertEquals(account, store.accountId)
        } finally {
            ui.runOnIdle { store.update { it.copy(offline = before.offline, catalogUrl = before.catalogUrl, customCatalog = before.customCatalog) } }
        }
    }

    @Test fun pinRealCatalogAppPickItsIconMoveItAndCheckItOffline() = launch("diguesAppPin") {
        dual()
        val account = active(first)
        val other = store.profiles.single { it.name == second }.id
        val before = store.options
        val original = before.profile(account).pins
        check(!before.offline && original == listOf(AppPin.poll) && before.catalogUrl == AppCatalog.digues)
        val entries = runBlocking { store.appLibrary.fetch(account, AppCatalog.digues) }
        val example = entries.first { it.id != AppPin.POLL_ID && (it.bytes ?: 0L) < 400_000 &&
            it.name.length in 3..24 && it.icon != null && entries.count { other -> other.name == it.name } == 1 }
        fun pins() = store.options.profile(account).pins
        fun openBar() {
            click(tab(R.string.d_settings))
            ui.waitUntilExactlyOneExists(row(R.string.d_attachment_bar), 10_000)
            ui.onNode(row(R.string.d_share_digues)).performScrollTo()
            ui.onNode(row(R.string.d_attachment_bar)).performScrollTo().assertIsDisplayed().performClick()
            visible(row(R.string.d_add_app))
        }
        fun closeEditor() {
            androidx.test.espresso.Espresso.pressBack()
            ui.waitUntilDoesNotExist(row(R.string.d_remove_from_bar), 8_000)
        }
        val target = hasText(example.name) and hasClickAction() and !hasSetTextAction()
        val choose = SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.RadioButton)
        val heart = icon(R.string.d_heart) and choose
        val editor = row(R.string.d_change_app)
        try {
            openBar()
            click(row(R.string.d_add_app))
            visible(hasSetTextAction()).performTextReplacement(example.name)
            click(target)
            visible(editor, 30_000)
            val shortcut = pins().last()
            assertEquals(example.id, shortcut.appId)
            val file = runBlocking { store.shortcuts.file(account, shortcut) }
            assertTrue(file.isFile && file.length() > 0L)
            assertFalse(java.io.File(app.filesDir, "apps/$other/${file.name}").exists())
            val buttons = ui.onAllNodes(choose).fetchSemanticsNodes()
            assertEquals(30, buttons.size)
            assertEquals(30, buttons.map { it.config[SemanticsProperties.ContentDescription].single() }.distinct().size)
            assertEquals(1, buttons.count { it.config[SemanticsProperties.Selected] })
            visible(icon(R.string.d_app_icon) and choose).assertIsSelected()
            click(heart)
            visible(heart).assertIsSelected()
            assertEquals("heart", pins().last().icon)
            closeEditor()
            click(icon(R.string.d_move_up) and isEnabled())
            assertEquals(shortcut.token, pins().first().token)
            click(row(R.string.d_add_app))
            visible(hasSetTextAction()).performTextReplacement(example.name)
            visible(target).assertIsNotEnabled().assert(hasStateDescription(value(R.string.d_already_in_the_attachment_bar)))
            click(icon(R.string.d_back))
            click(row(R.string.d_poll))
            click(icon(R.string.android_pin_star) and choose)
            assertEquals("star", pins().last().icon)
            closeEditor()
            assertEquals(before.profile(other).pins, store.options.profile(other).pins)
            ui.runOnIdle { store.update { it.copy(offline = true) } }
            click(icon(R.string.d_back))
            click(tab(R.string.d_chats))
            openGroup()
            click(icon(R.string.d_attach))
            val tab = hasText(example.name) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)
            ui.waitUntilExactlyOneExists(tab, 15_000)
            ui.onNode(tab).performScrollTo().performClick()
            visible(hasText(app.getString(R.string.d_send_to_arg, "Girona en tren")) and hasClickAction()).assertIsEnabled()
            assertEquals(file, runBlocking { store.shortcuts.file(account, pins().first()) })
            click(icon(R.string.d_cancel))
            click(icon(R.string.d_back))
            openBar()
            click(target)
            visible(heart).assertIsSelected()
            click(row(R.string.d_remove_from_bar))
            ui.waitUntil(7_000) { !file.exists() }
            assertTrue(pins().single().isPoll)
            click(row(R.string.d_reset_to_default))
            assertEquals(original, pins())
        } finally {
            ui.runOnIdle {
                if (pins() != original) store.shortcuts.change(account, original)
                store.update { it.copy(offline = before.offline) }
            }
        }
    }
}
