package dev.ondori.digues.core

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.*

internal fun arg(value: Any?): JsonElement = when (value) {
    null -> JsonNull
    is JsonElement -> value
    is Number -> JsonPrimitive(value)
    is String -> JsonPrimitive(value)
    is Boolean -> JsonPrimitive(value)
    is List<*> -> JsonArray(value.map(::arg))
    is Map<*, *> -> JsonObject(value.entries.associate { it.key.toString() to arg(it.value) })
    is MessageData -> wire.encodeToJsonElement(value)
    is TransportLogin -> wire.encodeToJsonElement(value)
    else -> throw IllegalArgumentException("Unsupported RPC parameter type")
}

internal suspend inline fun <reified T> CoreClient.rpc(method: String, vararg params: Any?): T = withContext(Dispatchers.Default) {
    wire.decodeFromJsonElement<T>(request(method, JsonArray(params.map(::arg))))
}

internal suspend fun CoreClient.command(method: String, vararg params: Any?) {
    if (request(method, JsonArray(params.map(::arg))) != JsonNull) throw SerializationException("Expected null result")
}

internal suspend fun CoreClient.getAllAccountIds() = rpc<List<Long>>("get_all_account_ids")
internal suspend fun CoreClient.addAccount() = rpc<Long>("add_account")
internal suspend fun CoreClient.removeAccount(accountId: Long) = command("remove_account", accountId)
internal suspend fun CoreClient.selectAccount(accountId: Long) = command("select_account", accountId)
internal suspend fun CoreClient.getSelectedAccountId() = rpc<Long?>("get_selected_account_id")
internal suspend fun CoreClient.getAccountInfo(accountId: Long) = rpc<AccountInfo>("get_account_info", accountId)
internal suspend fun CoreClient.isConfigured(accountId: Long) = rpc<Boolean>("is_configured", accountId)
internal suspend fun CoreClient.getConfig(accountId: Long, key: String) = rpc<String?>("get_config", accountId, key)
internal suspend fun CoreClient.setConfig(accountId: Long, key: String, value: String?) =
    command("set_config", accountId, key, value)
internal suspend fun CoreClient.batchSetConfig(accountId: Long, config: Map<String, String?>) =
    command("batch_set_config", accountId, config)
internal suspend fun CoreClient.addTransportFromQr(accountId: Long, qr: String) = command("add_transport_from_qr", accountId, qr)
internal suspend fun CoreClient.addOrUpdateTransport(accountId: Long, param: TransportLogin) =
    command("add_or_update_transport", accountId, param)
internal suspend fun CoreClient.listTransports(accountId: Long) = rpc<List<TransportAddress>>("list_transports", accountId)
internal suspend fun CoreClient.getBackup(accountId: Long, qr: String) = command("get_backup", accountId, qr)
internal suspend fun CoreClient.checkQr(accountId: Long, qr: String) = rpc<QRResult>("check_qr", accountId, qr)
internal suspend fun CoreClient.startIOForAllAccounts() = command("start_io_for_all_accounts")
internal suspend fun CoreClient.stopIOForAllAccounts() = command("stop_io_for_all_accounts")
internal suspend fun CoreClient.maybeNetwork() = command("maybe_network")
internal suspend fun CoreClient.getChatlistEntries(
    accountId: Long, flags: Int? = null, query: String? = null, contactId: Long? = null
) = rpc<List<Long>>("get_chatlist_entries", accountId, flags, query, contactId)

internal suspend fun CoreClient.getChatlistItemsByEntries(accountId: Long, entries: List<Long>) =
    withContext(Dispatchers.Default) {
        rpc<Map<Long, JsonObject>>("get_chatlist_items_by_entries", accountId, entries).mapValues { (_, v) ->
            when (v["kind"]?.jsonPrimitive?.content) {
                "ChatListItem" -> ChatListEntry.Chat(wire.decodeFromJsonElement<ChatListItem>(v))
                "ArchiveLink" -> ChatListEntry.ArchiveLink(v.getValue("freshMessageCounter").jsonPrimitive.int)
                "Error" -> ChatListEntry.Error(v.getValue("error").jsonPrimitive.content)
                else -> throw SerializationException("Unknown chat list result")
            }
        }
    }

internal suspend fun CoreClient.getFullChatById(key: ChatKey) = rpc<ChatInfo>("get_full_chat_by_id", key.accountId, key.chatId)
internal suspend fun CoreClient.getBasicChatInfo(key: ChatKey) = rpc<ChatInfo>("get_basic_chat_info", key.accountId, key.chatId)
internal suspend fun CoreClient.getMessageIds(key: ChatKey, infoOnly: Boolean = false, addDaymarker: Boolean = false) =
    rpc<List<Long>>("get_message_ids", key.accountId, key.chatId, infoOnly, addDaymarker)

internal suspend fun CoreClient.getMessages(accountId: Long, ids: List<Long>) = withContext(Dispatchers.Default) {
    rpc<Map<Long, JsonObject>>("get_messages", accountId, ids).mapValues { (_, v) ->
        when (v["kind"]?.jsonPrimitive?.content) {
            "message" -> MessageResult.Message(wire.decodeFromJsonElement<ChatMessage>(v))
            "loadingError" -> MessageResult.Error(v.getValue("error").jsonPrimitive.content)
            else -> throw SerializationException("Unknown message result")
        }
    }
}

internal suspend fun CoreClient.getMessage(key: MessageKey) = rpc<ChatMessage>("get_message", key.accountId, key.messageId)
internal suspend fun CoreClient.addDeviceMessage(accountId: Long, label: String, text: String?) =
    rpc<Long?>("add_device_message", accountId, label, text?.let { MessageData(text = it) })
internal suspend fun CoreClient.markseenMsgs(accountId: Long, ids: List<Long>) = command("markseen_msgs", accountId, ids)
internal suspend fun CoreClient.marknoticedChat(key: ChatKey) = command("marknoticed_chat", key.accountId, key.chatId)
internal suspend fun CoreClient.getContact(accountId: Long, contactId: Long) = rpc<ContactInfo>("get_contact", accountId, contactId)
internal suspend fun CoreClient.getFreshMsgCnt(key: ChatKey) = rpc<Int>("get_fresh_msg_cnt", key.accountId, key.chatId)
internal suspend fun CoreClient.getConnectivity(accountId: Long) = rpc<Int>("get_connectivity", accountId)
internal suspend fun CoreClient.createQrSvg(text: String) = rpc<String>("create_qr_svg", text)
internal suspend fun CoreClient.getChatSecurejoinQrCode(accountId: Long, chatId: Long? = null) =
    rpc<String>("get_chat_securejoin_qr_code", accountId, chatId)
internal suspend fun CoreClient.miscSendTextMessage(key: ChatKey, text: String) =
    rpc<Long>("misc_send_text_message", key.accountId, key.chatId, text)
internal suspend fun CoreClient.setLocation(latitude: Double, longitude: Double, accuracy: Double) =
    rpc<Boolean>("set_location", latitude, longitude, accuracy)
internal suspend fun CoreClient.getLocations(
    accountId: Long, chatId: Long?, contactId: Long? = null, from: Long = 0, to: Long = 0
) = rpc<List<LocationPoint>>("get_locations", accountId, chatId, contactId, from, to)
internal suspend fun CoreClient.sendLocationsToChat(key: ChatKey, seconds: Int) =
    command("send_locations_to_chat", key.accountId, key.chatId, seconds)
internal suspend fun CoreClient.isSendingFinished() = rpc<Boolean>("is_sending_finished")
internal suspend fun CoreClient.isSendingLocations(accountId: Long) = rpc<Boolean>("is_sending_locations", accountId)
internal suspend fun CoreClient.isSendingLocationsToChat(key: ChatKey) =
    rpc<Boolean>("is_sending_locations_to_chat", key.accountId, key.chatId)
internal suspend fun CoreClient.stopSendingLocations() = command("stop_sending_locations")
internal suspend fun CoreClient.sendMsg(key: ChatKey, data: MessageData) =
    rpc<Long>("send_msg", key.accountId, key.chatId, data)
internal suspend fun CoreClient.sendReaction(key: MessageKey, reaction: List<String>) =
    rpc<Long>("send_reaction", key.accountId, key.messageId, reaction)
internal suspend fun CoreClient.existingMessages(accountId: Long, ids: List<Long>) =
    rpc<List<Long>>("get_existing_msg_ids", accountId, ids)
internal suspend fun CoreClient.deleteMessages(accountId: Long, ids: List<Long>) = command("delete_messages", accountId, ids)
internal suspend fun CoreClient.deleteMessagesForAll(accountId: Long, ids: List<Long>) =
    command("delete_messages_for_all", accountId, ids)
internal suspend fun CoreClient.forwardMessages(target: ChatKey, ids: List<Long>) =
    command("forward_messages", target.accountId, ids, target.chatId)
internal suspend fun CoreClient.sendEditRequest(key: MessageKey, text: String) =
    command("send_edit_request", key.accountId, key.messageId, text)
internal suspend fun CoreClient.downloadFullMessage(key: MessageKey) =
    command("download_full_message", key.accountId, key.messageId)
internal suspend fun CoreClient.setDraft(key: ChatKey, text: String?, quotedMessageId: Long?, attachment: MessageData? = null) =
    command("misc_set_draft", key.accountId, key.chatId, text, attachment?.file, attachment?.filename, quotedMessageId, attachment?.viewtype)
internal suspend fun CoreClient.getDraft(key: ChatKey) = rpc<ChatMessage?>("get_draft", key.accountId, key.chatId)
