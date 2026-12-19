package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import dev.ondori.digues.*
import dev.ondori.digues.R
import dev.ondori.digues.core.ChatKey
import dev.ondori.digues.domain.*

@OptIn(ExperimentalTestApi::class)
internal class AppearanceUiTest : DualProfileFlow() {
    private fun tab(id: Int) = text(id) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)
    private fun row(id: Int) = text(id) and hasClickAction()
    private fun open() {
        click(tab(R.string.d_settings))
        ui.onNode(row(R.string.d_app_catalog)).performScrollTo()
        setting(R.string.d_appearance)
        visible(text(R.string.d_chat_themes))
    }
    private fun setting(id: Int) {
        ui.waitUntilExactlyOneExists(row(id), 8_000)
        ui.onNode(row(id)).performScrollTo().assertIsDisplayed().performClick()
        ui.waitForIdle()
    }
    private fun slider(id: Int, progress: Float) {
        visible(icon(id) and SemanticsMatcher.keyIsDefined(SemanticsProperties.ProgressBarRangeInfo)).performSemanticsAction(SemanticsActions.SetProgress) { it(progress) }
        ui.waitForIdle()
    }
    private fun editHex(hex: String) {
        val field = hasSetTextAction() and hasAnyAncestor(isDialog())
        visible(field).performTextReplacement("ZZZZZZ")
        ui.onNode(field).assert(!hasText("ZZZZZZ"))
        ui.onNode(field).performTextReplacement(hex.take(4))
        visible(row(R.string.d_done)).assertIsNotEnabled()
        ui.onNode(field).performTextReplacement("#$hex")
        click(row(R.string.d_done))
        ui.waitUntilDoesNotExist(field, 3_000)
    }
    private fun restore(old: UserOptions, account: Long? = null) {
        ui.runOnIdle {
            store.update { current ->
                val updated = if (account == null) current.profiles else {
                    val prior = old.profile(account)
                    current.profiles + (account to current.profile(account).copy(
                        chatStyles = prior.chatStyles, darkChatStyles = prior.darkChatStyles,
                        savedWallpapers = prior.savedWallpapers))
                }
                current.copy(night = old.night, brightnessThreshold = old.brightnessThreshold,
                    lightPalette = old.lightPalette, darkPalette = old.darkPalette, themeId = old.themeId,
                    themes = old.themes, overrides = old.overrides, wallpaperGallery = old.wallpaperGallery,
                    contactsTab = old.contactsTab, bottomBar = old.bottomBar, launcher = old.launcher,
                    messageSize = old.messageSize, profiles = updated)
            }
        }
    }

    @Test fun createCustomizeUseAndRemoveAnIndependentTheme() = launch("diguesTheme") {
        val old = store.options
        require(store.profile?.name == first && old.themes.isEmpty())
        try {
            ui.runOnIdle { store.update { it.copy(night = "light") } }
            open()
            click(row(R.string.d_spring))
            assertEquals("spring", store.options.themeId)
            click(row(R.string.d_chat_themes))
            val back = visible(icon(R.string.d_back)).fetchSemanticsNode().boundsInRoot
            val create = visible(icon(R.string.d_create_theme)).fetchSemanticsNode().boundsInRoot
            val bar = visible(text(R.string.d_chat_themes)).fetchSemanticsNode().boundsInRoot
            val frame = ui.onRoot().fetchSemanticsNode().boundsInRoot
            assertEquals(back.center.y, create.center.y, 1f)
            assertEquals(frame.right - create.right, back.left - frame.left, 1f)
            assertEquals(back.width, create.width, 1f)
            assertTrue(bar.left > back.right && bar.right < create.left)
            assertEquals(frame.center.x, bar.center.x, 1f)
            click(icon(R.string.d_create_theme))
            val title = "Passeig vora el Ter"
            visible(hasSetTextAction()).performTextReplacement(title)
            click(row(R.string.d_save))
            val theme = store.options.themes.single()
            assertEquals(title, theme.name)
            assertEquals("spring", theme.base)
            assertEquals(theme.id, store.options.themeId)
            val before = store.options
            val preview = hasAnyAncestor(isDialog())
            click(row(R.string.d_edit_colors) and preview)
            click(icon(R.string.d_custom_color) and preview)
            editHex("4F3B86")
            val save = row(R.string.d_save) and preview
            ui.onNode(save).performScrollTo().assertIsDisplayed().performClick()
            ui.waitForIdle()
            assertEquals(argb(0x4F3B86), store.options.resolve(false).accent)
            assertEquals(before.resolve(true), store.options.resolve(true))
            assertEquals(before.themeFor("classic", "spring"), store.options.themeFor("classic", "spring"))
            val exported = ThemeExchange.export(theme, store.options)
            val imported = ThemeExchange.import(exported, UserOptions())
            assertEquals(argb(0x4F3B86), imported.resolve(false).accent)
            click(icon(R.string.d_back))
            setting(R.string.d_message_corners)
            slider(R.string.d_bubble_corner_radius, 9f)
            click(row(R.string.d_done))
            assertEquals(9f, store.options.resolve(false).radius)
            setting(R.string.d_text_size)
            if (old.messageSize == null) click(row(R.string.d_use_system_text_size))
            slider(R.string.d_message_text_size, 21f)
            click(row(R.string.d_done))
            assertEquals(21, store.options.messageSize)
            setting(R.string.d_auto_night_mode)
            click(row(R.string.d_scheduled))
            visible(row(R.string.d_from))
            visible(row(R.string.d_to))
            assertEquals("scheduled", store.options.night)
            click(row(R.string.d_by_brightness))
            slider(R.string.d_brightness_threshold, .47f)
            assertEquals(.47f, store.options.brightnessThreshold, .0001f)
            click(row(R.string.d_appearance_system))
            assertEquals("system", store.options.night)
            click(icon(R.string.d_back))
            setting(R.string.d_chat_themes)
            ui.onNode(icon(R.string.d_more)).performScrollTo().assertIsDisplayed().performClick()
            click(row(R.string.d_delete) and preview)
            visible(text(R.string.d_delete_theme))
            click(row(R.string.d_cancel))
            assertEquals(listOf(theme), store.options.themes)
            click(icon(R.string.d_more))
            click(row(R.string.d_delete) and preview)
            click(row(R.string.d_delete) and preview)
            assertTrue(store.options.themes.isEmpty())
            assertEquals("home", store.options.themeId)
            assertTrue(store.options.overrides.keys.none { it.startsWith("${theme.id}/") })
            assertNull(store.error)
        } finally { restore(old) }
    }

    @Test fun changingOneChatRetainsTheOtherPaletteAccountAndGallery() = launch("diguesPerChat") { activity ->
        dual()
        val account = active(first)
        val other = store.profiles.single { it.name == second }.id
        val saved = requireNotNull(store.dialogs).all.single { it.isSelfTalk }
        val myChat = ChatKey(account, saved.id)
        val theirChat = ChatKey(other, runBlocking { store.client.loadDialogs(other).all.single { it.isSelfTalk }.id })
        check(myChat.chatId == theirChat.chatId)
        val old = store.options
        require(old.backgrounds(false, myChat).isEmpty())
        fun sameElsewhere() {
            assertEquals(old.resolve(true, myChat), store.options.resolve(true, myChat))
            assertEquals(old.resolve(false, theirChat), store.options.resolve(false, theirChat))
            assertEquals(old.resolve(false), store.options.resolve(false))
            assertEquals(old.backgrounds(false, theirChat), store.options.backgrounds(false, theirChat))
        }
        try {
            ui.runOnIdle { store.update { it.copy(night = "light") } }
            val self = hasText(saved.name) and hasClickAction()
            click(self)
            visible(icon(R.string.d_attach))
            click(self)
            click(row(R.string.d_more_187897ce))
            click(row(R.string.d_chat_theme))
            click(row(R.string.d_snow))
            val snow = store.options.resolve(false, myChat)
            assertEquals("snow", snow.preset)
            setting(R.string.d_message_corners)
            slider(R.string.d_bubble_corner_radius, 5f)
            click(row(R.string.d_done))
            sameElsewhere()
            setting(R.string.d_chat_wallpaper)
            click(row(R.string.d_set_a_color))
            visible(text(R.string.d_wallpaper_preview))
            click(icon(R.string.d_add_color))
            editHex("E1C1F9")
            ui.onNode(row(R.string.d_choose_from_photos)).assertDoesNotExist()
            click(icon(R.string.d_cat_pattern))
            slider(R.string.d_intensity, .71f)
            assertTrue(store.options.backgrounds(false, myChat).isEmpty())
            click(icon(R.string.d_apply))
            ui.waitUntil(7_000) { store.options.backgrounds(false, myChat).size == 1 }
            val custom = store.options.resolve(false, myChat)
            assertEquals(5f, custom.radius)
            assertEquals("cats", custom.wallpaper)
            assertEquals(argb(0xE1C1F9), custom.backgroundColors.last())
            assertEquals(.71f, custom.intensity)
            assertEquals(snow.accent, custom.accent)
            sameElsewhere()
            activity.recreate()
            visible(row(R.string.d_choose_from_photos))
            visible(icon(R.string.d_cat_pattern) and isSelected())
            click(text(R.string.d_edit) and hasClickAction())
            click(icon(R.string.d_cat_pattern) and isEnabled())
            click(row(R.string.d_delete))
            assertTrue(store.options.backgrounds(false, myChat).isEmpty())
            assertEquals(custom.withBackdrop(old.resolve(false)), store.options.resolve(false, myChat))
            click(icon(R.string.d_back))
            setting(R.string.d_reset_to_default)
            assertEquals(old.resolve(false), store.options.resolve(false, myChat))
            sameElsewhere()
            assertNull(store.error)
        } finally { restore(old, account) }
    }

    @Test fun hidingTabsLeavesSettingsReachableAndCanBeReversed() = launch("diguesToggleTabs") {
        val old = store.options
        require(store.profile?.name == first && old.bottomBar && old.contactsTab)
        try {
            open()
            setting(R.string.d_contacts_tab)
            click(icon(R.string.d_back))
            visible(tab(R.string.d_settings)).assertIsSelected()
            ui.onNode(tab(R.string.d_contacts)).assertDoesNotExist()
            click(tab(R.string.d_chats))
            visible(icon(R.string.d_new_message))
            open()
            setting(R.string.d_tab_bar)
            click(icon(R.string.d_back))
            visible(icon(R.string.d_settings))
            ui.onNode(tab(R.string.d_chats)).assertDoesNotExist()
            click(icon(R.string.d_settings))
            setting(R.string.d_appearance)
            setting(R.string.d_contacts_tab)
            setting(R.string.d_tab_bar)
            click(icon(R.string.d_back))
            click(icon(R.string.d_back))
            click(tab(R.string.d_contacts))
            visible(text(R.string.d_new_group))
            click(tab(R.string.d_chats))
            visible(icon(R.string.d_new_message))
            assertTrue(store.options.bottomBar && store.options.contactsTab)
            assertNull(store.error)
        } finally { restore(old) }
    }

    @Test fun changingTheLauncherIconKeepsOneEntryAndPreservesOpenRoutes() = launch("diguesLauncher") { activity ->
        val old = store.options
        require(store.profile?.name == first && old.launcher == LauncherIcon.Default.name)
        val home = android.content.Intent(android.content.Intent.ACTION_MAIN).setPackage(app.packageName)
            .addCategory(android.content.Intent.CATEGORY_LAUNCHER)
        fun checkIcon(alias: String) {
            val actual = app.packageManager.queryIntentActivities(home, 0)
                .single { it.activityInfo.packageName == app.packageName }.activityInfo
            assertEquals(app.packageName + ".Digues" + alias, actual.name)
            assertEquals(app.packageName + ".MainActivity", actual.targetActivity)
            assertEquals("Digues", actual.loadLabel(app.packageManager))
            val name = android.content.ComponentName(actual.packageName, actual.name)
            val manager = app.packageManager
            val state = manager.getComponentEnabledSetting(name)
            assertTrue(state == android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                state == android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_DEFAULT && actual.enabled)
            assertEquals(name, manager.getLaunchIntentForPackage(app.packageName)?.component)
        }
        checkIcon("")
        var live: MainActivity? = null
        activity.onActivity { live = it }
        try {
            open()
            ui.onNode(text(R.string.d_app_icon)).performScrollTo()
            val strip = hasScrollToIndexAction() and hasAnyDescendant(text(R.string.d_aqua))
            ui.onNode(strip).performScrollTo().assertIsDisplayed()
            visible(row(R.string.d_default)).assertIsSelected()
            ui.onNode(strip).performScrollToKey("Minai")
            click(row(R.string.d_minai))
            ui.waitUntil(7_000) { store.options.launcher == "Minai" }
            checkIcon("Minai")
            activity.onActivity { assertSame(live, it) }
            visible(row(R.string.d_minai)).assertIsSelected()
            val changed = hasScrollToIndexAction() and hasAnyDescendant(text(R.string.d_minai))
            ui.onNode(changed).performScrollToKey("Default")
            click(row(R.string.d_default))
            ui.waitUntil(7_000) { store.options.launcher == "Default" }
            checkIcon("")
            click(icon(R.string.d_back))
            visible(tab(R.string.d_settings)).assertIsSelected()
            assertNull(store.error)
        } finally {
            runBlocking { LauncherIcon.Default.activate(app) }
            restore(old)
        }
    }

    @Test fun customFontMatchesThePreviewAndSystemModeFollowsLiveScaleChanges() = launch("diguesFont") { activity ->
        val old = store.options
        val original = app.resources.configuration.fontScale
        require(store.profile?.name == first && old.bottomBar)
        val chat = requireNotNull(store.dialogs).all.single { it.isEncrypted && it.name == "Test Peer" }
        val last = runBlocking {
            history(ChatKey(requireNotNull(store.accountId), chat.id)).filter { it.viewType == "Text" && !it.isInfo }.maxBy { it.id }
        }
        val system = row(R.string.d_use_system_text_size)
        val sizeControl = icon(R.string.d_message_text_size) and SemanticsMatcher.keyIsDefined(SemanticsProperties.ProgressBarRangeInfo)
        fun measured(matcher: SemanticsMatcher, unmerged: Boolean = false): Float {
            val result = mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
            ui.onNode(matcher, useUnmergedTree = unmerged)
                .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { assertTrue(it(result)) }
            val layout = result.single().layoutInput
            if (!unmerged) assertEquals(last.text, layout.text.text)
            return with(layout.density) { layout.style.fontSize.toDp().value }
        }
        fun preview() = measured(text(R.string.d_it_s_morning_in_valls) and hasAnyAncestor(isDialog()), true)
        val body = hasText(last.text) and !hasText(chat.name) and SemanticsMatcher.keyIsDefined(SemanticsActions.GetTextLayoutResult)
        fun chat() {
            click(icon(R.string.d_back))
            click(tab(R.string.d_chats))
            click(hasText("Test Peer") and hasClickAction())
            visible(icon(R.string.d_attach))
            ui.waitUntilExactlyOneExists(body, 9_000)
        }
        try {
            setFontScale(activity, 1f)
            open()
            setting(R.string.d_text_size)
            click(row(R.string.d_reset))
            visible(system, 3000).assertIsOn()
            ui.onNode(sizeControl).assertDoesNotExist()
            click(system)
            slider(R.string.d_message_text_size, 23f)
            assertEquals(23f, preview(), .01f)
            setFontScale(activity, 1.3f)
            visible(system).assertIsOff()
            assertEquals(23f, preview(), .01f)
            click(row(R.string.d_done))
            assertEquals(23, store.options.messageSize)
            chat()
            assertEquals(23f, measured(body), .01f)
            setFontScale(activity, 1f)
            assertEquals(23f, measured(body), .01f)
            click(icon(R.string.d_back))
            open()
            setting(R.string.d_text_size)
            visible(system).assertIsOff()
            click(system)
            assertEquals(16f, preview(), .01f)
            setFontScale(activity, 1.3f)
            val systemSize = preview()
            assertTrue(systemSize > 16f)
            click(row(R.string.d_done))
            assertNull(store.options.messageSize)
            chat()
            assertEquals(systemSize, measured(body), .01f)
            setFontScale(activity, 1f)
            assertEquals(16f, measured(body), .01f)
        } finally {
            setFontScale(activity, original)
            restore(old)
        }
    }

    @Test fun barIconsTrackTheActiveChatAndRestoreOnExit() = launch("diguesWallpaperBars") { activity ->
        dual()
        val account = active(first)
        val old = store.options
        val saved = requireNotNull(store.dialogs).all.single { it.isSelfTalk }
        val chat = ChatKey(account, saved.id)
        fun checkBars(want: WallpaperBars) {
            ui.waitForIdle()
            activity.onActivity {
                val window = it.window
                val controller = androidx.core.view.WindowCompat.getInsetsController(window, window.decorView)
                assertEquals(want.lightStatusBar, controller.isAppearanceLightStatusBars)
                assertEquals(want.lightNavigationBar, controller.isAppearanceLightNavigationBars)
            }
        }
        try {
            ui.runOnIdle { store.update { it.copy(night = "light") } }
            visibleDialog(saved.name).performClick()
            visible(icon(R.string.d_attach))
            for ((color, expected) in listOf(
                0x111111 to WallpaperBars(false, false), 0xffffff to WallpaperBars(true, true),
                0xcacaca to WallpaperBars(true, false)
            )) {
                ui.runOnIdle {
                    store.update { it.setStyle(false, chat, Appearance().painted(listOf(argb(color)), "solid")) }
                }
                ui.waitUntil(7_000) { store.chatBars == ChatBars(chat, expected) }
                checkBars(expected)
            }
            val forest = Appearance(wallpaper = "forest", dimmed = true)
            val photo = requireNotNull(forest.photoKey(account))
            ui.runOnIdle { store.update { it.setStyle(false, chat, forest) } }
            ui.waitUntil(7_000) { WallpaperSamples.warm(photo) != null && store.chatBars?.icons == WallpaperBars(false, false) }
            checkBars(WallpaperBars(false, false))
            assertTrue(requireNotNull(WallpaperSamples.warm(photo)?.bitmap).width in 1..90)
            click(icon(R.string.d_back))
            visible(icon(R.string.d_new_message))
            ui.waitUntil(5_000) { store.chatBars == null }
            checkBars(WallpaperBars(true, true))
        } finally { restore(old, account) }
    }
}
