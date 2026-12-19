package dev.ondori.digues.domain

import dev.ondori.digues.core.ChatKey
import java.net.URI
import java.security.SecureRandom

internal object RecoveryKey {
    private const val alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"

    fun generate(random: SecureRandom = SecureRandom()): String =
        ByteArray(24).also { random.nextBytes(it) }.map { alphabet[it.toInt() and 31] }
            .joinToString("").chunked(4).joinToString("-")

    fun parse(input: String): String? = input.uppercase().filterNot { it.isWhitespace() || it == '-' }
        .replace('0', 'O').replace('1', 'I').replace('8', 'B')
        .takeIf { it.length == 24 && it.all(alphabet::contains) }?.chunked(4)?.joinToString("-")

    fun wrongKey(message: String?) = listOf("not a database", "passphrase", "decrypt").any {
        message?.contains(it, ignoreCase = true) == true
    }
}

internal sealed interface DeepLink {
    data class Chat(val key: ChatKey) : DeepLink
    data class Qr(val code: String) : DeepLink {
        override fun toString() = "Qr"
    }

    companion object {
        const val maxLength = 4096
        private const val core = "i.delta.chat"
        private const val digues = "i.digues.me"
        private val bare = Regex("#?[A-Fa-f0-9]{40}&.+")
        private val schemes = setOf("openpgp4fpr", "dcaccount", "dclogin", "mailto")

        private val credential = Regex("dc(?:login|account|backup[0-9]*):", RegexOption.IGNORE_CASE)

        fun containsCredential(text: String) = credential.containsMatchIn(text)

        fun shareable(code: String) = if (code.startsWith("https://$core/#")) {
            "https://$digues/#" + code.substringAfter('#')
        } else code

        fun pasted(text: String): String {
            val value = text.trim()
            for (word in value.split(Regex("\\s+"))) {
                val qr = parse(word) as? Qr
                if (qr != null) return qr.code
            }
            val expanded = "https://$core/#" + value.removePrefix("#")
            return if (bare.matches(value) && parse(expanded) is Qr) expanded else value
        }

        fun sharedInvite(texts: List<String>): String? {
            val text = texts.singleOrNull()?.trim() ?: return null
            val scheme = text.substringBefore(':').lowercase()
            return if (scheme == "https" || scheme == "openpgp4fpr") (parse(text) as? Qr)?.code else null
        }

        fun parse(text: String): DeepLink? {
            if (text.isEmpty() || text.length > maxLength || text.toByteArray().size > maxLength) return null
            val uri = runCatching { URI(text) }.getOrNull() ?: return null
            val scheme = uri.scheme?.lowercase() ?: return null
            if (scheme in schemes) return Qr(text)
            val host = uri.host?.lowercase() ?: return null
            if (uri.rawUserInfo != null || uri.port != -1) return null
            if ((scheme == "https" && host in setOf(core, digues)) || (scheme == "digues" && host == "invite")) {
                val fragment = uri.rawFragment?.takeIf { it.isNotBlank() } ?: return null
                val code = if (host == core) text else "https://$core/#$fragment"
                return code.takeIf { it.toByteArray().size <= maxLength }?.let(::Qr)
            }
            if (scheme != "digues" || host != "chat") return null
            val pairs = mutableMapOf<String, String>()
            for (item in uri.rawQuery?.split('&') ?: return null) {
                fun decode(value: String) = java.net.URLDecoder.decode(value.replace("+", "%2B"), "UTF-8")
                val key = decode(item.substringBefore('='))
                if (pairs.put(key, decode(item.substringAfter('=', ""))) != null) return null
            }
            fun id(key: String) = pairs[key]?.takeIf { s -> s.all { it in '0'..'9' } }
                ?.toLongOrNull()?.takeIf { it in 1..4294967295L }
            return Chat(ChatKey(id("accountId") ?: return null, id("chatId")?.takeIf { it > 9 } ?: return null))
        }
    }
}
