package dev.ondori.digues.domain

import dev.ondori.digues.core.*

internal enum class LinkAction {
    Contact, Group, Broadcast, Relay, Backup, Withdraw, Revive, Proxy, Web, Text,
    Mismatch, MissingAddress, BackupTooNew, Unsupported
}

// Keep credentials in the original code. Only the resolved label belongs in a dialog.
internal class LinkScan(
    val accountId: Long,
    val code: String,
    val result: QRResult,
    val action: LinkAction,
    val label: String
)

private fun String?.displayLabel() = this?.filterNot { it.isISOControl() || it in '\u202A'..'\u202E' || it in '\u2066'..'\u2069' }
    ?.trim()?.takeIf(String::isNotEmpty)

internal suspend fun CoreClient.inspectLink(accountId: Long, input: String): LinkScan {
    require(input.length <= DeepLink.maxLength && input.toByteArray().size <= DeepLink.maxLength)
    val code = DeepLink.pasted(input)
    require(code.isNotBlank() && code.toByteArray().size <= DeepLink.maxLength)
    val scan = checkQr(accountId, code)
    fun link(action: LinkAction, label: String = "") = LinkScan(accountId, code, scan, action, label)
    return when (scan.kind) {
        "askVerifyContact", "addr", "fprOk" -> {
            val id = requireNotNull(scan.contactId)
            val person = getContact(accountId, id)
            check(person.id == id)
            link(LinkAction.Contact, requireNotNull(person.displayName.displayLabel() ?: person.address.displayLabel()))
        }
        "askVerifyGroup" -> link(LinkAction.Group, requireNotNull(scan.grpname.displayLabel()))
        "askJoinBroadcast" -> link(LinkAction.Broadcast, requireNotNull(scan.name.displayLabel()))
        "fprMismatch" -> link(LinkAction.Mismatch)
        "fprWithoutAddr" -> link(LinkAction.MissingAddress)
        "account", "login" -> {
            val relay = requireNotNull((scan.domain ?: scan.address).displayLabel())
            require("://" !in relay && '?' !in relay && '#' !in relay)
            link(LinkAction.Relay, relay)
        }
        "backup2" -> link(LinkAction.Backup)
        "backupTooNew" -> link(LinkAction.BackupTooNew)
        "withdrawVerifyContact", "withdrawVerifyGroup", "withdrawJoinBroadcast" -> link(LinkAction.Withdraw)
        "reviveVerifyContact", "reviveVerifyGroup", "reviveJoinBroadcast" -> link(LinkAction.Revive)
        "proxy" -> scan.asProxy(accountId, code)
        "url", "text" -> {
            val value = scan.url ?: scan.text ?: code
            when {
                DeepLink.parse(code) != null || code.startsWith("DCBACKUP", true) -> link(LinkAction.Unsupported)
                scan.kind == "text" -> link(LinkAction.Text, value)
                MessageLinks.isAllowedExternal(value) -> link(LinkAction.Web, value)
                else -> link(LinkAction.Unsupported)
            }
        }
        else -> link(LinkAction.Unsupported)
    }
}

internal fun QRResult.asProxy(accountId: Long, code: String): LinkScan {
    val server = requireNotNull(host.displayLabel())
    require(kind == "proxy" && server == host && server.none { it.isWhitespace() || it in "@/\\?#" } && port in 1..65535)
    val label = if (':' in server && !server.startsWith('[')) "[$server]" else server
    return LinkScan(accountId, code, this, LinkAction.Proxy, label)
}

internal suspend fun CoreClient.applyLinkSettings(scan: LinkScan) {
    require(scan.action in setOf(LinkAction.Withdraw, LinkAction.Revive, LinkAction.Proxy))
    // After a sync the same code can perform the opposite action.
    val latest = checkQr(scan.accountId, scan.code)
    check(latest.kind == scan.result.kind && latest.host == scan.result.host && latest.port == scan.result.port)
    command("set_config_from_qr", scan.accountId, scan.code)
}

internal suspend fun CoreClient.existingChat(key: ChatKey): ChatInfo? {
    if (key.chatId <= 9 || key.accountId !in getAllAccountIds() || !isConfigured(key.accountId)) return null
    return getBasicChatInfo(key).takeIf { it.id == key.chatId }
}
