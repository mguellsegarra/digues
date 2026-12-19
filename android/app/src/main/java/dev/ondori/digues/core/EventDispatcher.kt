package dev.ondori.digues.core

import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.serialization.json.*

private fun JsonElement?.identifier() = scalar()?.longOrNull?.takeIf { it in 0..4294967295L }

internal class CoreEvent private constructor(
    val contextId: Long,
    val kind: String,
    val chatId: Long?,
    val msgId: Long?,
    val contactId: Long?,
    val progress: Int?,
    val skipped: ULong?,
    val message: String?,
    val text: String?,
    val href: String?,
    val callInfo: String?,
    val hasVideo: Boolean?,
    val fromThisDevice: Boolean?,
    val realtimeData: ByteArray?
) {
    val overflow get() = kind == "EventChannelOverflow"

    fun affects(key: ChatKey) = overflow ||
        (contextId == key.accountId && (chatId == null || chatId == 0L || chatId == key.chatId))

    companion object {
        fun parse(element: JsonElement): CoreEvent? {
            val root = element as? JsonObject ?: return null
            val context = root["contextId"].identifier() ?: return null
            val event = root["event"] as? JsonObject ?: return null
            val kind = event["kind"].string() ?: return null
            // The core uses snake case for calls and ChatDeleted, camel case for message events.
            val chat = (event["chatId"] ?: event["chat_id"]).identifier()
            val msg = (event["msgId"] ?: event["msg_id"]).identifier()
            val contact = (event["contactId"] ?: event["contact_id"]).identifier()
            if (kind in messageEvents && (chat == null || msg == null)) return null
            if (kind in chatEvents && chat == null || kind in webxdcEvents && msg == null) return null
            if (kind == "ChatlistItemChanged" && event.hasInvalidValue("chatId", chat)) return null
            val progress = event["progress"].scalar()?.intOrNull?.takeIf { it in 0..65535 }
            if (kind in progressEvents && progress == null) return null
            val skipped = if (kind == "EventChannelOverflow") {
                event["n"].scalar()?.content?.toULongOrNull() ?: return null
            } else null
            val callInfo = when (kind) {
                "IncomingCall" -> event["place_call_info"].string() ?: return null
                "OutgoingCallAccepted" -> event["accept_call_info"].string() ?: return null
                else -> null
            }
            val hasVideo = if (kind == "IncomingCall") event["has_video"].scalar()?.booleanOrNull ?: return null else null
            val fromHere = if (kind == "IncomingCallAccepted") {
                event["from_this_device"].scalar()?.booleanOrNull ?: return null
            } else null
            val data = if (kind == "WebxdcRealtimeData") {
                val bytes = event["data"] as? JsonArray ?: return null
                ByteArray(bytes.size) { i ->
                    val byte = bytes[i].scalar()?.intOrNull ?: return null
                    if (byte !in 0..255) return null
                    byte.toByte()
                }
            } else null
            val message = event["msg"].string()
            if (kind in logEvents && event.hasInvalidValue("msg", message)) return null
            val text = event["text"].string()
            val href = event["href"].string()
            if (kind == "IncomingWebxdcNotify" && (event.hasInvalidValue("text", text) ||
                    event.hasInvalidValue("href", href) || event.hasInvalidValue("contactId", contact))) return null
            return CoreEvent(context, kind, chat, msg, contact, progress, skipped, message,
                text, href, callInfo, hasVideo, fromHere, data)
        }

        private fun JsonObject.hasInvalidValue(key: String, decoded: Any?) =
            decoded == null && containsKey(key) && get(key) != JsonNull

        private val messageEvents = setOf(
            "MsgsChanged", "IncomingMsg", "MsgDelivered", "MsgRead", "MsgFailed", "IncomingWebxdcNotify",
            "ReactionsChanged", "IncomingCall", "IncomingCallAccepted", "OutgoingCallAccepted", "CallEnded",
            "IncomingReaction", "MsgDeleted", "MsgReadCountChanged"
        )
        private val chatEvents = setOf(
            "MsgsNoticed", "ChatModified", "ChatDeleted", "ChatEphemeralTimerModified", "PinnedMessagesChanged"
        )
        private val webxdcEvents = setOf(
            "WebxdcStatusUpdate", "WebxdcRealtimeData", "WebxdcInstanceDeleted", "WebxdcRealtimeAdvertisementReceived"
        )
        private val progressEvents = setOf("ImexProgress", "ConfigureProgress", "SecurejoinInviterProgress", "SecurejoinJoinerProgress")
        private val logEvents = setOf("Info", "Warning", "Error")
    }
}

internal class EventDispatcher(private val client: CoreClient) {
    private val bus = MutableSharedFlow<CoreEvent>(extraBufferCapacity = 128)
    private val error = MutableStateFlow<Exception?>(null)
    val events = bus.asSharedFlow()
    val failure = error.asStateFlow()
    private var reader: Job? = null

    @Synchronized
    fun start(scope: CoroutineScope): Job = reader ?: scope.launch(Dispatchers.IO) {
        try {
            while (isActive) {
                val batch = client.request("get_next_event_batch", JsonArray(emptyList())).jsonArray
                if (batch.isEmpty()) break
                for (event in batch) CoreEvent.parse(event)?.let { bus.emit(it) }
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error.value = e
        }
    }.also { reader = it }
}
