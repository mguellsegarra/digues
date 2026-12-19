package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.domain.MessageSearch

internal class SearchUiTest : DeviceFlow() {
    @OptIn(ExperimentalTestApi::class)
    @Test fun chatSearchNavigatesMessagesListAndDateWithoutLosingTheOriginalDraft() = launch("diguesSearch") {
        val key = enterTestChat()
        val before = visible(hasSetTextAction()).fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsProperties.EditableText]
        val term = "pont de Pedra"
        val known = runBlocking { MessageSearch(store.client, key.accountId).ids(term, key.chatId) }
        assertEquals(2, known.size)
        click(icon(R.string.d_search_in_chat))
        val field = visible(hasSetTextAction())
        field.performTextReplacement(term)
        visible(hasText(app.getString(R.string.d_count_of_count, 1, 2)))
        visible(icon(R.string.d_newer_result)).assertIsNotEnabled()
        click(icon(R.string.d_older_result))
        visible(hasText(app.getString(R.string.d_count_of_count, 2, 2)))
        visible(icon(R.string.d_older_result)).assertIsNotEnabled()
        click(icon(R.string.d_show_as_list))
        val results = hasText(term, substring = true) and hasClickAction() and !hasSetTextAction()
        ui.waitUntilNodeCount(results, 2, 12_000)
        ui.onAllNodes(results)[0].assertIsDisplayed().performClick()
        visible(hasText(app.getString(R.string.d_count_of_count, 1, 2)))
        click(icon(R.string.d_jump_to_date))
        click(text(R.string.d_go))
        click(icon(R.string.d_clear_search))
        ui.onAllNodes(icon(R.string.d_show_as_list)).assertCountEquals(0)
        click(icon(R.string.d_close))
        visible(icon(R.string.d_attach))
        val now = visible(hasSetTextAction()).fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsProperties.EditableText]
        assertEquals(before, now)
    }

    @Test fun globalSearchFindsTheExactMessageAndRecordsOnlyTheSelectedChat() = launch("diguesSearch") {
        val key = paired()
        val starting = store.options.profile(key.accountId).recentSearches
        try {
            val engine = MessageSearch(store.client, key.accountId)
            val term = "passejada"
            val target = runBlocking {
                val ids = engine.ids(term)
                val chatIds = engine.ids(term, key.chatId)
                assertTrue(chatIds.isNotEmpty())
                assertEquals(chatIds, ids.filter { it in chatIds })
                engine.messages(chatIds.take(1)).single().text
            }
            click(icon(R.string.d_search))
            val editor = visible(hasSetTextAction())
            editor.performTextReplacement("xyz_zz%")
            visible(hasText(app.getString(R.string.d_no_results_for_arg, "xyz_zz%")))
            editor.performTextReplacement(term)
            click(hasText(target) and hasText("Test Peer") and hasClickAction())
            visible(icon(R.string.d_attach))
            visible(hasText(target))
            assertEquals(key.chatId, store.options.profile(key.accountId).recentSearches.first())
            click(icon(R.string.d_back))
            visible(hasSetTextAction()).assertTextContains(term)
            click(icon(R.string.d_clear_search))
            visible(text(R.string.d_recent))
            click(text(R.string.d_clear_recent_searches))
            assertTrue(store.options.profile(key.accountId).recentSearches.isEmpty())
        } finally {
            ui.runOnIdle { store.updateProfile(key.accountId) { it.copy(recentSearches = starting) } }
        }
    }

    @OptIn(ExperimentalTestApi::class)
    @Test fun voiceMediaAndLinksOpenOnlyTheRequestedType() = launch("diguesSearch") {
        paired()
        click(icon(R.string.d_search))
        fun tab(id: Int) {
            val label = text(id) and hasClickAction()
            ui.onNode(label).performScrollTo()
            click(label)
        }
        tab(R.string.d_links)
        val result = hasText("Test Peer") and hasClickAction()
        val links = result and hasText("https://www.girona.cat", substring = true)
        ui.waitUntilNodeCount(links, 2, 12_000)
        ui.onAllNodes(links)[0].assertIsDisplayed().assertTextContains("Girona", substring = true)
        ui.onAllNodes(links)[1].assertIsDisplayed()
        tab(R.string.d_voice)
        ui.waitUntilAtLeastOneExists(result and hasText(value(R.string.d_voice_message), substring = true), 12_000)
        tab(R.string.d_files)
        visible(result and hasText("document.pdf", substring = true))
        tab(R.string.d_media)
        visible(result and hasText("Dues fotos de la passejada"))
        val editor = visible(hasSetTextAction())
        editor.performTextReplacement("passejada")
        visible(result and hasText("Dues fotos de la passejada"))
        editor.performTextReplacement("no_such_%match")
        visible(hasText(app.getString(R.string.d_no_results_for_arg, "no_such_%match")))
    }
}
