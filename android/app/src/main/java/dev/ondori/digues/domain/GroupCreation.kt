package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

internal class GroupCreation(private val account: Long, private val broadcast: Boolean) {
    private val lock = Mutex()
    private val members = mutableSetOf<Long>()
    private var appliedPhoto: String? = null
    var chat: ChatKey? = null
        private set

    fun alreadyAdded(contact: Long) = contact in members

    suspend fun submit(client: CoreClient, name: String, photo: String?, selected: Set<Long>): ChatKey = lock.withLock {
        require(name.isNotBlank())
        require(!broadcast || selected.isEmpty())
        val key = chat ?: run {
            val id = if (broadcast) client.rpc<Long>("create_broadcast", account, name.trim())
                else client.rpc<Long>("create_group_chat", account, name.trim(), true)
            ChatKey(account, id).also { chat = it }
        }
        if (photo != appliedPhoto) {
            client.command("set_chat_profile_image", account, key.chatId, photo)
            appliedPhoto = photo
        }
        for (id in selected) {
            if (id > 9 && id !in members) {
                client.command("add_contact_to_chat", account, key.chatId, id)
                members.add(id)
            }
        }
        key
    }
}
