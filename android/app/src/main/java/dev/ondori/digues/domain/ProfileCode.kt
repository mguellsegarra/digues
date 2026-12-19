package dev.ondori.digues.domain

import dev.ondori.digues.R
import dev.ondori.digues.UserError
import dev.ondori.digues.core.*

internal class ProfileCode private constructor(val text: String, private val existing: Boolean) {
    suspend fun resolve(client: CoreClient, account: Long): QRResult {
        val invalid = if (existing) R.string.d_this_isn_t_a_qr_code_for_linking_a_device
            else R.string.d_this_code_can_t_create_a_profile
        if (text.isBlank() || text.toByteArray().size > DeepLink.maxLength) throw UserError(invalid)
        val result = client.checkQr(account, text)
        when (result.kind) {
            "backupTooNew" -> throw UserError(R.string.d_the_other_device_uses_a_newer_version_update_digues_first)
            "backup2" -> if (!existing) throw UserError(invalid)
            "login" -> Unit
            "account", "addr", "fprOk", "askVerifyContact", "askVerifyGroup", "askJoinBroadcast" ->
                if (existing) throw UserError(invalid)
            else -> throw UserError(invalid)
        }
        return result
    }

    companion object {
        fun link(code: String) = ProfileCode(DeepLink.pasted(code), true)
        fun invite(code: String) = ProfileCode(DeepLink.pasted(code), false)
    }
}

internal class ChatInvitation(val accountId: Long, private val result: QRResult, private val code: String) {
    suspend fun join(client: CoreClient): ChatKey {
        val chatId = when (result.kind) {
            "askVerifyContact", "askVerifyGroup", "askJoinBroadcast" -> client.rpc<Long>("secure_join", accountId, code)
            "addr", "fprOk" -> client.chatByPerson(accountId, requireNotNull(result.contactId))
                ?: throw UserError(R.string.d_blocked_contact)
            else -> throw UserError(R.string.d_ask_them_to_send_a_new_invite_link)
        }
        val chat = ChatKey(accountId, chatId)
        if (result.kind in setOf("addr", "fprOk") && !result.draft.isNullOrEmpty() && client.getDraft(chat) == null)
            client.setDraft(chat, result.draft, null)
        return chat
    }
}
