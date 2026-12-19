package dev.ondori.digues.domain

import dev.ondori.digues.core.*

internal enum class DraftRead { Unread, Loading, Ready, Failed }
internal enum class ChatBar { None, Device, Request, Composer, Retry }

internal val ChatInfo.allowsReply get() = canSend == true && !isContactRequest && !isDeviceChat && chatType != "InBroadcast"

internal fun ChatInfo?.bar(draft: DraftRead): ChatBar = when {
    this == null -> ChatBar.None
    isDeviceChat -> ChatBar.Device
    isContactRequest -> ChatBar.Request
    !allowsReply -> ChatBar.None
    draft == DraftRead.Ready -> ChatBar.Composer
    draft == DraftRead.Failed -> ChatBar.Retry
    else -> ChatBar.None
}

// The core implements block_chat for a group by deleting it.
internal fun supportsRequestBlock(chatType: String) = when (chatType) {
    "Single", "InBroadcast", "Mailinglist" -> true
    else -> false
}

internal enum class RequestDecision(val method: String) {
    Accept("accept_chat"), Block("block_chat"), Delete("delete_chat")
}

// The same request may already have been handled on another device while the dialog was open.
internal suspend fun CoreClient.resolveRequest(
    key: ChatKey, decision: RequestDecision, current: () -> Boolean
): Boolean {
    if (!current()) return false
    val chat = getFullChatById(key)
    if (!current() || chat.id != key.chatId || !chat.isContactRequest || chat.isDeviceChat || chat.isSelfTalk) return false
    if (decision == RequestDecision.Block && !supportsRequestBlock(chat.chatType)) return false
    command(decision.method, key.accountId, key.chatId)
    return true
}
