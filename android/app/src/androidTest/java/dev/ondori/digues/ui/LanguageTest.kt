package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.icu.text.PluralRules
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import dev.ondori.digues.*
import dev.ondori.digues.R
import kotlinx.serialization.json.*

internal class PackagedCatalogTest {
    @Test fun allLocalizedResourcesSurvivePackagingAndFormatting() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val app = instrumentation.targetContext
        val catalog = instrumentation.context.assets.open("catalog.json").bufferedReader().use {
            Json.parseToJsonElement(it.readText()).jsonObject
        }
        assertEquals(16, catalog.size)
        assertEquals(languages.keys, catalog.keys)
        val counts = listOf(0, 1, 2, 5, 11, 21, 100, 1_000_000)
        val formatToken = Regex("""%(\d+)\$([sd])""")
        fun arguments(template: String): Array<Any> {
            val slots = formatToken.findAll(template).associate {
                it.groupValues[1].toInt() to if (it.groupValues[2] == "s") "Digues" else 23L
            }
            return Array(slots.keys.maxOrNull() ?: 0) { slots.getValue(it + 1) }
        }
        for ((language, pack) in catalog) {
            val resources = app.localized(language).resources
            val locale = resources.configuration.locales[0]
            assertEquals(language.substringBefore('-'), locale.language)
            val rules = PluralRules.forLocale(locale)
            val messages = pack.jsonObject.getValue("messages").jsonArray.map { it.jsonPrimitive.content }
            assertEquals(120, messages.size)
            assertEquals(messages, resources.getStringArray(R.array.core_messages).toList())
            assertEquals(messages.size, messages.map { it.substringBefore('=') }.distinct().size)
            val expected = pack.jsonObject.getValue("values").jsonObject
            assertTrue(expected.size >= 1538)
            for ((name, value) in expected) {
                val type = if (value is JsonObject) "plurals" else "string"
                val id = resources.getIdentifier(name, type, app.packageName)
                val label = "$language $name"
                assertNotEquals(label, 0, id)
                if (value is JsonObject) {
                    for (n in counts) {
                        val quantity = rules.select(n.toDouble())
                        val template = (value[quantity] ?: value.getValue("other")).jsonPrimitive.content
                        assertEquals("$label at $n", template, resources.getQuantityString(id, n))
                        val args = arguments(template)
                        assertEquals(label, String.format(locale, template, *args), resources.getQuantityString(id, n, *args))
                    }
                } else {
                    val template = value.jsonPrimitive.content
                    assertEquals(label, template, resources.getString(id))
                    val args = arguments(template)
                    if (args.isNotEmpty()) assertEquals(label, String.format(locale, template, *args), resources.getString(id, *args))
                }
            }
        }
    }
}

@OptIn(ExperimentalTestApi::class)
internal class LanguageUiTest : DeviceFlow() {
    @Test fun everyPickerChoiceUpdatesTabsSettingsAndCoreWithoutRelaunch() = launch("diguesLanguages") { activity ->
        check(store.profiles.any { it.name == "Ada Digues" && it.address.endsWith("@nine.testrun.org") })
        val original = store.options.language
        var live: MainActivity? = null
        activity.onActivity { live = it }
        fun tab(language: String, id: Int) = hasText(app.localized(language).getString(id)) and
            SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)
        fun setting(language: String, id: Int) = hasText(app.localized(language).getString(id)) and hasClickAction()
        click(tab(original, R.string.d_settings))
        try {
            for (next in (languages.keys + "").filter { it != original } + original) {
                val before = store.options.language
                ui.onNode(setting(before, R.string.d_share_digues)).performScrollTo()
                ui.onNode(setting(before, R.string.d_language)).performScrollTo().assertIsDisplayed().performClick()
                val choice = languages[next] ?: app.localized(before).getString(R.string.d_system)
                val list = hasScrollToIndexAction() and hasAnyAncestor(isDialog())
                ui.waitUntilExactlyOneExists(list, 6_000)
                ui.onNode(list).performScrollToKey("")
                val rows = hasClickAction() and hasAnyAncestor(list)
                ui.waitUntilAtLeastOneExists(rows, 5_000)
                val label = ui.onAllNodes(rows).fetchSemanticsNodes().first().config[SemanticsProperties.Text].first().text
                assertEquals("System language in the $before picker", app.localized(before).getString(R.string.d_system), label)
                ui.onNode(list).performScrollToKey(next)
                click(hasText(choice) and hasAnyAncestor(hasScrollToIndexAction()))
                visible(tab(next, R.string.d_settings)).assertIsSelected()
                visible(tab(next, R.string.d_chats)).assertIsNotSelected()
                ui.onNode(setting(next, R.string.d_language)).performScrollTo().assertIsDisplayed()
                ui.onNode(setting(next, R.string.d_advanced)).performScrollTo().assertIsDisplayed()
                val expected = app.localized(next).resources.getStringArray(R.array.core_messages)
                    .associate { it.substringBefore('=') to it.substringAfter('=') }
                ui.waitUntil(7_000) { store.options.language == next && store.stockStrings == expected }
                val savedName = expected.getValue("69")
                val deviceName = expected.getValue("68")
                ui.waitUntil(5_000) {
                    val chats = store.dialogs?.all.orEmpty()
                    chats.singleOrNull { it.isSelfTalk }?.name == savedName &&
                        chats.singleOrNull { it.isDeviceTalk }?.name == deviceName
                }
                assertNull(store.error)
                activity.onActivity { assertSame(live, it) }
            }
        } finally {
            if (store.options.language != original) ui.runOnIdle { store.update { it.copy(language = original) } }
        }
    }
}
