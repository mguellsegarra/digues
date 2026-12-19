package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

@ConsistentCopyVisibility
internal data class PeerDraft private constructor(
    val key: ChatKey,
    val contact: Long?,
    val details: Boolean,
    private val savedName: String,
    private val savedDescription: String?,
    private val savedPhoto: String?,
    val name: String = savedName,
    val description: String? = savedDescription,
    val photo: String? = savedPhoto
) {
    val nameChanged get() = name.trim() != savedName.trim()
    val descriptionChanged get() = details && savedDescription != null && description != null &&
        description.trim() != savedDescription.trim()
    val photoChanged get() = details && photo != savedPhoto
    val canSave get() = name.isNotBlank() && (nameChanged || descriptionChanged || photoChanged)

    fun rename(value: String) = copy(name = value)
    fun describe(value: String) = if (savedDescription != null && details) copy(description = value) else this
    fun picture(value: String?) = if (details) copy(photo = value) else this

    fun seedDescription(value: String?): PeerDraft {
        if (!details || savedDescription != null || value == null) return this
        return copy(savedDescription = value, description = description ?: value)
    }

    suspend fun save(client: CoreClient, active: () -> Boolean, applied: (PeerDraft) -> Unit) {
        require(canSave)
        suspend fun checkSelection() {
            currentCoroutineContext().ensureActive()
            if (!active()) throw CancellationException("Inactive peer editor")
        }
        var pending = this
        suspend fun apply(method: String, target: Long, value: String?, remaining: PeerDraft) {
            checkSelection()
            client.command(method, key.accountId, target, value)
            pending = remaining
            applied(pending)
        }
        if (nameChanged) {
            val value = name.trim()
            apply(if (contact == null) "set_chat_name" else "change_contact_name", contact ?: key.chatId, value,
                pending.copy(savedName = value))
        }
        if (descriptionChanged) {
            val value = requireNotNull(description).trim()
            apply("set_chat_description", key.chatId, value, pending.copy(savedDescription = value))
        }
        if (photoChanged) apply("set_chat_profile_image", key.chatId, photo, pending.copy(savedPhoto = photo))
    }

    companion object {
        fun start(key: ChatKey, info: ChatInfo, contact: ContactInfo?, description: String?): PeerDraft {
            require(key.chatId == info.id)
            if (contact != null) {
                require(info.chatType == "Single" && !info.isDeviceChat && !info.isSelfTalk && contact.id > 9)
                return PeerDraft(key, contact.id, false, contact.displayName, null, contact.profileImage)
            }
            require(info.canRename)
            return PeerDraft(key, null, info.editGroup, info.name,
                description?.takeIf { info.editGroup }, info.profileImage)
        }
    }
}
