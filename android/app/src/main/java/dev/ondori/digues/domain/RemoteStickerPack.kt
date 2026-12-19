package dev.ondori.digues.domain

import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.optional
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow

internal sealed interface PackProgress {
    data object Connecting : PackProgress
    class Waiting(val key: ChatKey, val name: String, val late: Boolean = false) : PackProgress
    class Failed(val message: Int) : PackProgress
    class Ready(val message: ChatMessage) : PackProgress
}

internal class RemoteStickerPack(
    private val account: Long, private val ref: StickerRef, private val title: String?,
    private val waitForReply: suspend () -> Unit = { delay(25_000) }
) {
    private val bot = requireNotNull(ref.bot)

    private data class Destination(val key: ChatKey, val sender: Long, val name: String)

    suspend fun receive(
        client: CoreClient, events: Flow<CoreEvent>, active: () -> Boolean,
        manifest: suspend (ChatMessage) -> PackManifest?, update: (PackProgress) -> Unit
    ) = coroutineScope {
        val changes = Channel<Unit>(Channel.CONFLATED)
        var chat: ChatKey? = null
        val listener = launch(start = CoroutineStart.UNDISPATCHED) {
            events.collect { event ->
                val key = chat
                if (event.overflow || event.contextId == account && (key == null || event.affects(key))) changes.trySend(Unit)
            }
        }
        var failure = R.string.d_couldn_t_connect_to_the_sticker_bot_please_try_again
        try {
            verify(active)
            update(PackProgress.Connecting)
            val to = connect(client, changes, active)
            chat = to.key
            failure = R.string.d_couldn_t_load_the_sticker_pack_please_try_again
            verify(active)
            val command = client.sendMsg(to.key, MessageData(text = ref.command))
            check(command > 0)
            verify(active)
            update(PackProgress.Waiting(to.key, to.name))
            val timeout = launch {
                waitForReply()
                if (active()) update(PackProgress.Waiting(to.key, to.name, late = true))
            }
            val pack = try {
                awaitPack(client, changes, active, to, command, manifest)
            } finally {
                timeout.cancel()
            }
            verify(active)
            // Closing the sheet or timing out keeps a queued request deliverable.
            optional {
                val sent = client.getMessage(MessageKey(account, command))
                if (sent.id == command && sent.chatId == to.key.chatId && sent.isOutgoing && sent.text == ref.command)
                    client.deleteMessagesForAll(account, listOf(command))
            }
            verify(active)
            update(PackProgress.Ready(pack))
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            if (active()) update(PackProgress.Failed(failure))
        } finally {
            listener.cancel()
        }
    }

    private suspend fun verify(active: () -> Boolean) {
        currentCoroutineContext().ensureActive()
        if (!active()) throw CancellationException("Sticker request no longer visible")
    }

    private suspend fun connect(client: CoreClient, changes: Channel<Unit>, active: () -> Boolean): Destination {
        val qr = client.checkQr(account, bot.code)
        check(qr.kind == "askVerifyContact")
        val sender = requireNotNull(qr.contactId)
        val contact = client.getContact(account, sender)
        require(contact.id == sender && !contact.isBlocked &&
            (contact.address.isBlank() || contact.address.equals(bot.address, true)))
        val existing = if (contact.e2eeAvail && contact.isKeyContact)
            client.rpc<Long?>("get_chat_id_by_contact_id", account, sender)?.takeIf { it > 9 } else null
        verify(active)
        val key = ChatKey(account, existing ?: client.rpc("secure_join", account, bot.code))
        check(key.chatId > 9)
        return checkNotNull(withTimeoutOrNull(20_000) {
            changes.trySend(Unit)
            for (event in changes) {
                verify(active)
                val chat = client.getFullChatById(key)
                check(chat.id == key.chatId && chat.chatType == "Single" && chat.contactIds?.singleOrNull() == sender)
                val target = client.getContact(account, sender)
                check(target.id == sender && !target.isBlocked)
                if (chat.isEncrypted && chat.allowsReply && target.e2eeAvail && target.address.equals(bot.address, true))
                    return@withTimeoutOrNull Destination(key, sender, chat.name.ifBlank { bot.address })
            }
            null
        })
    }

    private suspend fun awaitPack(
        client: CoreClient, changes: Channel<Unit>, active: () -> Boolean, to: Destination,
        command: Long, manifest: suspend (ChatMessage) -> PackManifest?
    ): ChatMessage {
        val checked = mutableSetOf<Long>()
        changes.trySend(Unit)
        while (true) {
            changes.receive()
            verify(active)
            val ids = optional { client.rpc<List<Long>>("get_chat_media", account, to.key.chatId, "Webxdc", null, null) }
                ?: continue
            val recent = ids.asReversed().asSequence().filter { it > command && it !in checked }
            for (batch in recent.chunked(32)) {
                val messages = optional { client.getMessages(account, batch) } ?: continue
                for (id in batch) {
                    val m = (messages[id] as? MessageResult.Message)?.message ?: continue
                    if (m.id != id || m.needsDownload || m.file == null) continue
                    if (m.chatId != to.key.chatId || m.fromId != to.sender || m.isOutgoing ||
                        m.viewType != "Webxdc" || !StickerFiles.pack(m.fileName)) {
                        checked.add(id)
                        continue
                    }
                    val pack = optional { manifest(m) } ?: continue
                    checked.add(id)
                    if (pack.matches(ref, title)) return m
                }
            }
        }
    }
}
