package dev.ondori.digues.domain

import dev.ondori.digues.core.wire
import kotlinx.serialization.json.*

internal sealed interface WebxdcAction {
    data class Update(val json: String) : WebxdcAction
    data class Share(val value: MiniAppShare) : WebxdcAction
    data class Send(val bytes: JsonArray) : WebxdcAction
    data object LoadFailed : WebxdcAction
    data object Join : WebxdcAction
    data object Leave : WebxdcAction

    companion object {
        const val maxChars = 90 * 1024 * 1024
        fun parse(source: String, maxUpdate: Int): WebxdcAction {
            require(source.length in 1..maxChars)
            val action = wire.parseToJsonElement(source).jsonObject
            return when (action.string("method")) {
                "update" -> {
                    val body = requireNotNull(action.field("body"))
                    require("payload" in body)
                    val value = body.toString()
                    require(value.toByteArray().size <= maxUpdate)
                    Update(value)
                }
                "share" -> {
                    val body = wire.decodeFromJsonElement<MiniAppShare>(requireNotNull(action.field("body")))
                    require(body.filename != null && body.base64 != null || body.name == null && !body.text.isNullOrEmpty())
                    require((body.text?.length ?: 0) <= 1_000_000)
                    Share(body)
                }
                "loadFailed" -> LoadFailed
                "join" -> Join
                "leave" -> Leave
                "realtime" -> {
                    val data = requireNotNull(action.array("body"))
                    require(data.size <= 128000 && data.all {
                        it is JsonPrimitive && !it.isString && (it.intOrNull ?: -1) in 0..255
                    })
                    Send(data)
                }
                else -> throw IllegalArgumentException("Invalid Webxdc operation")
            }
        }
    }
}
