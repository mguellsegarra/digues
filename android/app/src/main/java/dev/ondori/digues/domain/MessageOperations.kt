package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

internal fun ChatMessage.canReplyPrivately(type: String) =
    (type == "Group" || type == "InBroadcast" || type == "Mailinglist") && !isInfo && fromId > 9 && id > 0

internal suspend fun CoreClient.preparePrivateReply(target: ChatKey, message: ChatMessage) {
    require(target.chatId != message.chatId && message.id > 0 && message.fromId > 9 && !message.isInfo)
    val existing = getDraft(target)
    check(existing == null || existing.chatId == target.chatId)
    if (!existing?.file.isNullOrEmpty()) return
    currentCoroutineContext().ensureActive()
    setDraft(target, existing?.text.orEmpty(), message.id)
}

internal suspend fun CoreClient.changeBookmark(source: ChatKey, shown: ChatMessage) {
    require(shown.chatId == source.chatId && !shown.isInfo && shown.id > 0)
    val current = getMessage(MessageKey(source.accountId, shown.id))
    check(current.id == shown.id && current.chatId == source.chatId && !current.isInfo)
    val savedId = shown.savedMessageId
    if (savedId == null) {
        if (current.savedMessageId == null) command("save_msgs", source.accountId, listOf(shown.id))
        return
    }
    if (current.savedMessageId != savedId) return
    val saved = getMessage(MessageKey(source.accountId, savedId))
    check(saved.id == savedId && saved.originalMsgId == shown.id && saved.chatId != source.chatId)
    check(getBasicChatInfo(ChatKey(source.accountId, saved.chatId)).isSelfTalk)
    currentCoroutineContext().ensureActive()
    deleteMessages(source.accountId, listOf(savedId))
}

internal suspend fun CoreClient.forwardFrom(source: ChatKey, ids: List<Long>, target: ChatKey) {
    require(ids.isNotEmpty() && ids.all { it > 0 })
    val destination = getFullChatById(target)
    check(destination.id == target.chatId && destination.allowsReply)
    currentCoroutineContext().ensureActive()
    if (target.accountId == source.accountId) forwardMessages(target, ids)
    else command("forward_messages_to_account", source.accountId, ids, target.accountId, target.chatId)
}

internal fun ChatMessage.reportExcerpt(): String {
    val trimmed = text.trim()
    return if (trimmed.length <= 2000 || trimmed.codePointCount(0, trimmed.length) <= 2000) trimmed
        else trimmed.take(trimmed.offsetByCodePoints(0, 2000)) + "…"
}
