package dev.ondori.digues.core

import dev.ondori.digues.domain.PollDraft
import java.util.Base64
import kotlinx.coroutines.*
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

@Serializable
internal data class WebxdcInfo(
    val name: String, val icon: String = "", val document: String? = null, val summary: String? = null,
    val sourceCodeUrl: String? = null, val internetAccess: Boolean = false, val selfAddr: String,
    val isAppSender: Boolean = false, val isBroadcast: Boolean = false, val sendUpdateInterval: Int = 10000,
    val sendUpdateMaxSize: Int = 128000
) {
    val title get() = document?.takeIf(String::isNotBlank) ?: name
    val isPoll get() = sourceCodeUrl == PollDraft.SOURCE
}

internal suspend fun CoreClient.webxdcInfo(key: MessageKey) = rpc<WebxdcInfo>("get_webxdc_info", key.accountId, key.messageId)

internal suspend fun CoreClient.webxdcHref(key: MessageKey) = rpc<String?>("get_webxdc_href", key.accountId, key.messageId)

internal suspend fun CoreClient.webxdcBlob(key: MessageKey, path: String, limit: Int = 32 shl 20) = withContext(Dispatchers.IO) {
    val data = rpc<String>("get_webxdc_blob", key.accountId, key.messageId, path)
    require(data.length.toLong() <= (limit + 2L) / 3 * 4)
    Base64.getDecoder().decode(data).also { require(it.size <= limit) }
}

internal suspend fun CoreClient.webxdcUpdates(key: MessageKey, serial: Long = 0): JsonArray = withContext(Dispatchers.Default) {
    wire.parseToJsonElement(rpc<String>("get_webxdc_status_updates", key.accountId, key.messageId, serial)).jsonArray
}

internal suspend fun CoreClient.webxdcUpdate(key: MessageKey, json: String) =
    command("send_webxdc_status_update", key.accountId, key.messageId, json, null)
