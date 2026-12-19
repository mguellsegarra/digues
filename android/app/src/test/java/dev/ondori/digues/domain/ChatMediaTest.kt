package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

internal class ChatMediaTest {
    private val friend = ContactInfo(20, "Ada", "ada@example.net", "#ff0000")
    private fun item(id: Long, type: String, path: String, whenSent: Long = id) =
        ChatMessage(id, 17, 20, "", 10, whenSent, id, id, friend, type,
            file = path, fileName = path.substringAfterLast('/'), fileBytes = 144)

    private fun client(vararg all: ChatMessage) = FakeCoreClient { name, args ->
        assertEquals(42L, args.first().jsonPrimitive.long)
        when (name) {
            "get_chat_media" -> {
                assertEquals(JsonNull, args[1])
                assertEquals(listOf(JsonNull, JsonNull), args.drop(3))
                wire.encodeToJsonElement(all.filter { it.viewType == args[2].jsonPrimitive.content }.map { it.id })
            }
            "get_messages" -> {
                val requested = args[1].jsonArray.map { it.jsonPrimitive.long }
                val record = all.filter { it.id in requested }.associate { message ->
                    message.id.toString() to JsonObject(wire.encodeToJsonElement(message).jsonObject + ("kind" to JsonPrimitive("message")))
                }
                JsonObject(record)
            }
            else -> error(name)
        }
    }

    @Test fun mergesStickerAndVectorTimelinesByDateWithoutDuplicates() = runBlocking {
        val store = client(item(11, "Sticker", "/a.png"), item(12, "Sticker", "/b.webp"),
            item(13, "File", "/plane.tgs", 99), item(14, "Sticker", "/a.png"), item(15, "File", "/list.pdf"))
        assertEquals(listOf(13L, 14L, 12L), store.recentMedia(42, MediaShelf.Stickers).map { it.id })
    }

    @Test fun captionedOrIncompleteAndOversizedFilesDontBecomeStickers() = runBlocking {
        val store = client(item(11, "File", "/a.tgs").copy(text = "draft"),
            item(12, "Sticker", "/b.webp").copy(downloadState = "Available"),
            item(13, "File", "/x.TGS").copy(fileBytes = StickerFiles.maxAnimation + 1L),
            item(14, "File", "/x.bin").copy(fileMime = "application/x-tgsticker"),
            item(15, "Sticker", "/missing.png").copy(file = null))
        assertEquals(listOf(14L), store.recentMedia(42, MediaShelf.Stickers).map { it.id })
    }

    @Test fun favoriteOutsideTheWindowResolvesOnlyForThisProfileAndTheCorrectKind() = runBlocking {
        val store = client(item(10, "Sticker", "/all.webp"), item(11, "Gif", "/first.gif"),
            item(12, "Gif", "/second.gif"), item(13, "Gif", "/third.gif"), item(14, "Gif", "/last.gif"))
        assertEquals(listOf(11L, 14L), store.recentMedia(42, MediaShelf.Gifs, limit = 1,
            favorites = listOf(10L, 11L, 52L, 11L)).map { it.id })
    }

    @Test fun failedReadIsNotReportedAsAnEmptyShelf() = runBlocking {
        val store = FakeCoreClient { _, _ -> throw java.io.IOException() }
        val error = runCatching { store.recentMedia(42, MediaShelf.Gifs) }.exceptionOrNull()
        assertTrue(error is java.io.IOException)
    }
}
