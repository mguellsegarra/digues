package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import kotlinx.serialization.json.*

class CallingTest {
    private val chat = ChatInfo(12, "Ada", "Single", "#abcdef", canSend = true)
    private fun event(kind: String, account: Long = 2L, chat: Long = 12L, id: Long = 13L) =
        requireNotNull(CoreEvent.parse(buildJsonObject {
            put("contextId", account)
            putJsonObject("event") {
                put("kind", kind)
                put("msg_id", id)
                put("chat_id", chat)
                when (kind) {
                    "IncomingCall" -> { put("place_call_info", "offer"); put("has_video", true) }
                    "OutgoingCallAccepted" -> put("accept_call_info", "answer")
                    "IncomingCallAccepted" -> put("from_this_device", false)
                }
            }
        }))

    @Test fun onlyAcceptedUnblockedSingleChatsCanCall() {
        assertTrue(chat.canCall())
        val basic = chat.copy(canSend = null)
        assertTrue(basic.canCall())
        assertFalse(basic.copy(isContactRequest = true).canCall())
        assertFalse(chat.copy(isSelfTalk = true).canCall())
        assertFalse(chat.copy(isDeviceChat = true).canCall())
        assertFalse(chat.copy(chatType = "Group").canCall())
        assertFalse(chat.copy(canSend = false).canCall())
        assertFalse(chat.copy(isContactRequest = true).canCall())
        assertFalse(chat.canCall(ContactInfo(22, "Ada", "", "", isBlocked = true)))
    }

    @Test fun aQuickAnswerIsReplayedOnceAfterPlacement() {
        val calls = CallSignals(ChatKey(2, 12))
        val answer = event("OutgoingCallAccepted")
        assertFalse(calls.matches(answer))
        assertFalse(calls.matches(event("CallEnded", account = 3)))
        assertFalse(calls.matches(event("CallEnded", chat = 4)))
        assertFalse(calls.matches(event("CallEnded", id = 14)))
        assertEquals(listOf(answer), calls.placed(13))
        assertTrue(calls.matches(event("CallEnded")))
        assertFalse(calls.matches(event("CallEnded", id = 18)))
        assertFalse(calls.matches(event("CallEnded", account = 1)))
        assertEquals("answer", answer.callInfo)
    }

    @Test fun remoteAcceptancesAndVideoOffersUseCoreFieldNames() {
        val incoming = event("IncomingCall")
        assertEquals(true, incoming.hasVideo)
        assertEquals("offer", incoming.callInfo)
        assertEquals(false, event("IncomingCallAccepted").fromThisDevice)
        assertFalse(CallSignals(ChatKey(1, 12), 13).matches(event("IncomingCallAccepted")))
    }

    @Test fun channelsTransmitExplicitBooleansAndCandidateMid() {
        val state = MutedState(audioEnabled = false, videoEnabled = false)
        assertEquals("""{"audioEnabled":false,"videoEnabled":false}""", wire.encodeToString(state))
        val relay = Candidate("candidate:1 1 udp 124 203.0.113.1 9000 typ relay", 0, "0")
        assertTrue(relay.valid && relay.relay && !relay.reflexive)
        assertEquals(relay, wire.decodeFromString<Candidate>(wire.encodeToString(relay)))
        assertFalse(relay.copy(candidate = relay.candidate + "\r\na=sendrecv").valid)
        assertFalse(relay.copy(sdpMLineIndex = -1).valid)
        assertTrue(IceServer(listOf("stun:relay", "turns:relay")).hasTurn)
        assertFalse(IceServer(listOf("stun:relay")).hasTurn)
    }

    @Test fun callDirectionDeterminesDeclinedSummary() {
        val rejected = wire.decodeFromString<CallInfo>("""{"hasVideo":true,"state":{"kind":"Declined"}}""")
        assertTrue(rejected.terminal)
        assertEquals(CallOutcome.Cancelled, rejected.outcome(true))
        assertEquals(CallOutcome.Missed, rejected.outcome(false))
        val completed = wire.decodeFromString<CallInfo>("""{"hasVideo":false,"state":{"kind":"Completed","duration":74}}""")
        assertEquals(CallOutcome.Incoming, completed.outcome(false))
        assertEquals(74L, completed.state.duration)
    }
}
