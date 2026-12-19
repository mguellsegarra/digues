package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import kotlinx.serialization.Serializable

@Serializable
internal data class CallInfo(val hasVideo: Boolean, val state: Status) {
    @Serializable
    data class Status(val kind: String, val duration: Long? = null)
    val terminal get() = state.kind in setOf("Completed", "Missed", "Declined", "Canceled")

    fun outcome(outgoing: Boolean) = when {
        state.kind == "Missed" || state.kind == "Declined" && !outgoing -> CallOutcome.Missed
        state.kind == "Declined" || state.kind == "Canceled" -> CallOutcome.Cancelled
        outgoing -> CallOutcome.Outgoing
        else -> CallOutcome.Incoming
    }
}

internal enum class CallOutcome { Missed, Cancelled, Outgoing, Incoming }

// The basic metadata delivered for incoming calls omits canSend.
internal fun ChatInfo?.canCall(peer: ContactInfo? = null) = this != null && chatType == "Single" &&
    !isSelfTalk && !isDeviceChat && !isContactRequest && canSend != false && peer?.isBlocked != true

@Serializable
internal data class IceServer(val urls: List<String>, val username: String? = null, val credential: String? = null) {
    val hasTurn get() = urls.any { it.startsWith("turn:", true) || it.startsWith("turns:", true) }
}

@Serializable
internal data class Candidate(val candidate: String, val sdpMLineIndex: Int, val sdpMid: String?) {
    val relay get() = candidate.contains(" typ relay")
    val reflexive get() = candidate.contains(" typ srflx")
    val valid get() = candidate.startsWith("candidate:") && candidate.length in 12..4096 &&
        sdpMLineIndex in 0..127 && (sdpMid?.length ?: 0) <= 128 && '\n' !in candidate && '\r' !in candidate
}

@Serializable
internal data class MutedState(val audioEnabled: Boolean, val videoEnabled: Boolean)

internal class CallSignals(val key: ChatKey, message: Long? = null) {
    private val early = ArrayDeque<CoreEvent>()
    var messageId = message
        private set

    // A very fast answer can arrive on the event stream before place_outgoing_call returns.
    fun matches(event: CoreEvent): Boolean {
        if (event.contextId != key.accountId || event.chatId != key.chatId || event.msgId == null) return false
        if (event.kind !in setOf("CallEnded", "OutgoingCallAccepted", "IncomingCallAccepted")) return false
        if (messageId != null) return messageId == event.msgId
        if (early.size == 8) early.removeFirst()
        early.addLast(event)
        return false
    }

    fun placed(id: Long): List<CoreEvent> {
        check(messageId == null)
        messageId = id
        return early.filter { it.msgId == id }.also { early.clear() }
    }
}
