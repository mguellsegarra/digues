package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

class RelaysTest {
    @Test fun connectionReportKeepsAddressOrderAndSeparateQuotaSeverity() {
        val html = """
            <ul><li class="transport"><span class="green dot"></span> <b>one.example:</b> Connected<br />
              <ul class="quota-list"><li>442 MiB of 500 MiB used<div class="bar"><div class="progress yellow">88%</div></div></li></ul></li>
            <li class="transport"><span class="red dot"></span> <b>two.example:</b> Error &amp; offline<br /></li></ul>
            <h3>Outgoing</h3><span class="yellow dot"></span> Connecting
        """
        val statuses = RelayStatus.parse(html)
        assertEquals(2, statuses.size)
        assertEquals("442 MiB of 500 MiB used", statuses.first().detail)
        assertEquals(88, statuses.first().percent)
        assertEquals(RelayLevel.Warning, statuses.first().quotaLevel)
        assertEquals(RelayLevel.Error, statuses.last().connection)
        assertEquals("Error & offline", statuses.last().detail)
        assertTrue(RelayStatus.parse("<h3>offline</h3>").isEmpty())
    }

    @Test fun failedOrMismatchedStatusDoesNotMixAcrossTransports() = runBlocking {
        var fail = true
        val client = FakeCoreClient { op, _ ->
            when (op) {
                "list_transports" -> arg(listOf(mapOf("addr" to "a@one"), mapOf("addr" to "b@two")))
                "get_connectivity_html" -> if (fail) error("network") else arg("<li class='transport'>one</li>")
                else -> error(op)
            }
        }
        val status = RelayStatus(null, "active", null, null, null)
        val old = RelayInventory(listOf("a@one", "c@three"), mapOf("a@one" to status, "c@three" to status))
        assertEquals(mapOf("a@one" to status), client.readRelays(42, old).statuses)
        fail = false
        assertTrue(client.readRelays(42, old).statuses.isEmpty())
    }

    @Test fun relayDiscoveryExcludesPublicDomainsAndOrdersByContactCount() {
        val domains = relayCandidates(listOf("a@a.net", "x@b.NET ", "y@b.net", "y@nine.testrun.org", "@no", "z@"))
        assertEquals(listOf("b.net" to 2, "a.net" to 1), domains)
        assertEquals(27, relayLocations.size)
    }

    @Test fun relayQrRejectsUnrelatedSchemesBeforeCallingCoreAndProtectsLastAddress() = runBlocking {
        var scans = 0
        val client = FakeCoreClient { op, _ ->
            when (op) {
                "check_qr" -> { scans++; arg(mapOf("kind" to "account", "domain" to "nine.testrun.org")) }
                "list_transports" -> arg(listOf(mapOf("addr" to "a@one")))
                else -> error(op)
            }
        }
        assertTrue(runCatching { client.inspectRelay(4, "mailto:example@example.org", true) }.isFailure)
        assertEquals(0, scans)
        assertEquals("nine.testrun.org", client.inspectRelay(4, "DCACCOUNT:https://nine.testrun.org/new", true).label)
        assertTrue(runCatching { client.removeRelay(4, "a@one") }.isFailure)
    }

    @Test fun proxyRemovalRefreshesOtherEntriesAndNeverAutoSelectsAnAlternative() = runBlocking {
        val a = "socks5://host:5000"
        val b = "http://host:3000"
        val changes = mutableListOf<Pair<String, String?>>()
        var fail = true
        val client = FakeCoreClient { op, args ->
            when (op) {
                "batch_get_config" -> if (fail) error("reload") else arg(mapOf("proxy_url" to "$a\n$b", "proxy_enabled" to "1"))
                "set_config" -> { changes.add(args[1].jsonPrimitive.content to args[2].jsonPrimitive.contentOrNull); JsonNull }
                else -> error(op)
            }
        }
        assertTrue(runCatching { client.deleteProxy(1, a) }.isFailure)
        assertTrue(changes.isEmpty())
        fail = false
        client.deleteProxy(1, a)
        assertEquals(listOf("proxy_enabled" to "0", "proxy_url" to b), changes)
        assertEquals("example.org", ProxyList.host("socks5://name:password@example.org:5555"))
        assertNull(ProxyList.host("ss://encoded"))
    }

    @Test fun proxyScanShowsTheExactServerAndOnlyAppliesTheConfirmedDestination() = runBlocking {
        var next = QRResult("proxy", host = "2001:db8::1", port = 1080)
        val written = mutableListOf<String>()
        val client = FakeCoreClient { op, args ->
            assertEquals(42L, args.first().jsonPrimitive.long)
            when (op) {
                "check_qr" -> wire.encodeToJsonElement(next)
                "set_config_from_qr" -> { written += args[1].jsonPrimitive.content; JsonNull }
                else -> error(op)
            }
        }
        val url = "socks5://name:password@[2001:db8::1]:1080"
        val proposal = client.inspectProxy(42, "  $url ")
        assertEquals("[2001:db8::1]", proposal.label)
        assertTrue(written.isEmpty())
        for (invalid in listOf("dcaccount:https://example.org/new", "$url dcaccount:https://example.org", "$url\n$url",
                "http://" + "a".repeat(4096))) {
            assertTrue(runCatching { client.inspectProxy(42, invalid) }.isFailure)
        }
        for (changed in listOf(QRResult("account"), next.copy(host = "different"), next.copy(port = 8080))) {
            next = changed
            assertTrue(runCatching { client.applyLinkSettings(proposal) }.isFailure)
        }
        for (host in listOf("a@example.org", "example\u202e.com", "exa mple", "proxy?secret", "")) {
            next = proposal.result.copy(host = host)
            assertTrue(runCatching { client.inspectProxy(42, url) }.isFailure)
        }
        assertTrue(written.isEmpty())
        next = proposal.result
        client.applyLinkSettings(proposal)
        assertEquals(listOf(url), written)
    }
}
