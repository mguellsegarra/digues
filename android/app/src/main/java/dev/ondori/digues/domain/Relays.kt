package dev.ondori.digues.domain

import dev.ondori.digues.*
import dev.ondori.digues.core.*
import java.net.URI
import kotlinx.coroutines.*
import org.jsoup.Jsoup
import org.jsoup.nodes.Element
import org.jsoup.nodes.TextNode

internal val relayLocations = linkedMapOf(
    "nine.testrun.org" to R.string.d_germany,
    "chat.digues.me" to R.string.d_digues,
    "mehl.cloud" to R.string.d_germany,
    "mailchat.pl" to R.string.d_poland,
    "chatmail.woodpeckersnest.space" to R.string.d_italy,
    "chatmail.culturanerd.it" to R.string.d_italy,
    "chat.adminforge.de" to R.string.d_falkenstein_germany,
    "chika.aangat.lahat.computer" to R.string.d_santa_clara_usa,
    "tarpit.fun" to R.string.d_nuremberg_germany,
    "d.gaufr.es" to R.string.d_roubaix_france,
    "chtml.ca" to R.string.d_quebec_canada,
    "chatmail.au" to R.string.d_melbourne_australia,
    "e2ee.wang" to R.string.d_johannesburg_south_africa,
    "chat.privittytech.com" to R.string.d_bangalore_india,
    "e2ee.im" to R.string.d_orastie_romania,
    "chatmail.email" to R.string.d_warsaw_poland,
    "danneskjold.de" to R.string.d_helsinki_finland,
    "chat.in-the.eu" to R.string.d_falkenstein_germany,
    "chat.nuvon.app" to R.string.d_prague_czechia,
    "nibblehole.com" to R.string.d_zug_switzerland,
    "chat.zashm.org" to R.string.d_lviv_ukraine,
    "chat.sus.fr" to R.string.d_iceland_japan_kenya_south_africa,
    "delta.thelab.uno" to R.string.d_gravelines_france,
    "chat.vim.wtf" to R.string.d_frankfurt_germany,
    "uninterest.ing" to R.string.d_elk_grove_village_usa,
    "sweetfern.net" to R.string.d_ashburn_usa,
    "delta.disobey.net" to R.string.d_roon_netherlands
)

internal enum class RelayLevel { OK, Warning, Error }

internal data class RelayStatus(val connection: RelayLevel?, val state: String?, val usage: String?, val percent: Int?,
                                val quotaLevel: RelayLevel?) {
    val detail get() = if (connection == RelayLevel.OK && usage != null) usage else
        listOfNotNull(state, usage).joinToString(" · ").ifBlank { null }

    companion object {
        private fun Element.level() = when {
            hasClass("red") -> RelayLevel.Error
            hasClass("yellow") -> RelayLevel.Warning
            else -> RelayLevel.OK
        }

        fun parse(source: String): List<RelayStatus> = Jsoup.parse(source).select("li.transport").map { relay ->
            val lamp = relay.selectFirst("span.dot")
            val state = (lamp?.nextElementSibling()?.nextSibling() as? TextNode)?.text()?.trim()?.ifBlank { null }
            val quota = relay.selectFirst("ul.quota-list > li")
            val progress = quota?.selectFirst("div.progress")
            val percent = progress?.text()?.removeSuffix("%")?.trim()?.toIntOrNull()
            quota?.select("div.bar")?.remove()
            RelayStatus(lamp?.level(), state, quota?.text()?.trim()?.ifBlank { null }, percent, progress?.level())
        }
    }
}

internal data class RelayInventory(val addresses: List<String>, val statuses: Map<String, RelayStatus>) {
    val domains = addresses.mapNotNull(::relayDomain).toSet()
    val canAdd get() = addresses.size < 5
    val canRemove get() = addresses.size > 1
}

internal fun relayDomain(address: String): String? {
    val i = address.lastIndexOf('@')
    if (i <= 0) return null
    return address.substring(i + 1).trim().lowercase().takeIf { it.isNotEmpty() }
}

internal fun relayCandidates(addresses: List<String>): List<Pair<String, Int>> =
    addresses.mapNotNull(::relayDomain).filter { it !in relayLocations }
        .groupingBy { it }.eachCount().toList().sortedWith(compareByDescending<Pair<String, Int>> { it.second }.thenBy { it.first })

internal suspend fun CoreClient.discoverRelays(): List<Pair<String, Int>> {
    val addresses = mutableListOf<String>()
    for (profile in getAllAccountIds()) {
        if (isConfigured(profile)) addresses += rpc<List<ContactInfo>>("get_contacts", profile, 0, null).map { it.address }
    }
    return withContext(Dispatchers.Default) { relayCandidates(addresses) }
}

internal suspend fun CoreClient.readRelays(account: Long, previous: RelayInventory?): RelayInventory {
    val addresses = listTransports(account).map { it.addr }
    val lines = optional {
        val html = rpc<String>("get_connectivity_html", account)
        withContext(Dispatchers.Default) { RelayStatus.parse(html) }
    }
    val status = when {
        lines == null -> previous?.statuses.orEmpty().filterKeys { it in addresses }
        lines.size != addresses.size -> emptyMap()
        else -> addresses.zip(lines).toMap()
    }
    return RelayInventory(addresses, status)
}

internal class RelayProposal(val qr: String, val label: String?)

internal suspend fun CoreClient.inspectRelay(account: Long, raw: String, fromScanner: Boolean): RelayProposal {
    val value = raw.trim()
    val credential = value.startsWith("dcaccount:", true) || value.startsWith("dclogin:", true)
    val invalid = UserError(R.string.d_scan_a_chatmail_relay_or_email_login_qr_code)
    if (fromScanner && !credential) throw invalid
    val qr = if (credential) value else relayQr(value)
    if (qr.toByteArray().size > 4096) throw invalid
    val result = optional { checkQr(account, qr) } ?: throw invalid
    val label = when (result.kind) {
        "account" -> result.domain
        "login" -> result.address ?: result.domain
        else -> throw invalid
    }
    return RelayProposal(qr, label?.takeIf { it.isNotBlank() && !it.contains("://") })
}

internal suspend fun CoreClient.removeRelay(account: Long, address: String) {
    val addresses = listTransports(account).map { it.addr }
    require(addresses.size > 1 && address in addresses)
    command("delete_transport", account, address)
}

internal class ProxyList(val enabled: Boolean, val urls: List<String>) {
    val active get() = if (enabled) urls.firstOrNull() else null
    companion object {
        fun host(url: String): String? {
            val parsed = runCatching { URI(url) }.getOrNull() ?: return null
            val host = parsed.host ?: return null
            if (parsed.scheme.equals("ss", true) && parsed.port < 0 && parsed.userInfo == null) return null
            return host
        }
        fun type(url: String) = when (url.substringBefore(':').lowercase()) {
            "socks5" -> "SOCKS5"
            "ss" -> "Shadowsocks"
            "https" -> "HTTPS"
            "http" -> "HTTP"
            else -> null
        }
    }
}

internal suspend fun CoreClient.proxyList(account: Long): ProxyList {
    val settings = rpc<Map<String, String?>>("batch_get_config", account, listOf("proxy_url", "proxy_enabled"))
    val urls = settings.getValue("proxy_url").orEmpty().lineSequence().filter(String::isNotBlank).distinct().toList()
    return ProxyList(settings.getValue("proxy_enabled") == "1", urls)
}

internal suspend fun CoreClient.inspectProxy(account: Long, link: String): LinkScan {
    val url = link.trim()
    val invalid = UserError(R.string.d_digues_supports_socks5_shadowsocks_and_http_proxies)
    if (ProxyList.type(url) == null || url.toByteArray().size > DeepLink.maxLength ||
        url.any { it.isISOControl() || it.isWhitespace() }) throw invalid
    return optional { checkQr(account, url).asProxy(account, url) } ?: throw invalid
}

internal suspend fun CoreClient.setProxy(account: Long, link: String) {
    val proxy = inspectProxy(account, link)
    command("set_config_from_qr", account, proxy.code)
}

internal suspend fun CoreClient.deleteProxy(account: Long, url: String) {
    val list = proxyList(account)
    if (url !in list.urls) return
    if (list.active == url) setConfig(account, "proxy_enabled", "0")
    setConfig(account, "proxy_url", list.urls.filter { it != url }.joinToString("\n").ifBlank { null })
}
