package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.runtime.snapshotFlow
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import java.io.File
import kotlinx.coroutines.flow.first

/** Opt-in preparation for measuring the real launcher list with more than three screens of content. */
internal class ScrollFixtureTest : DeviceFlow() {
    private val drafts = listOf(
        "Sortides en bicicleta" to "Divendres fem la via verda?",
        "Club de lectura" to "He reservat el llibre a la biblioteca",
        "Concerts al parc" to "Puc portar les entrades",
        "Classes de guitarra" to "Ens veiem dimarts al vespre",
        "Cuina a casa" to "Ja tenim els ingredients",
        "Taller de fotografia" to "Porteu les càmeres",
        "Passejades amb gossos" to "Quedem a la font?",
        "Mercat de dissabte" to "Em falta comprar verdura",
        "Escalada" to "Aquest cap de setmana farà bon temps",
        "Cinema en català" to "A quina hora comença la sessió?",
        "Sortida a la neu" to "Encara hi ha places",
        "Cursa de muntanya" to "Ens trobem al pavelló",
        "Diumenges al mar" to "Tenim la barca a punt",
        "Excursions en tren" to "Heu mirat els horaris?",
        "Berenar a la plaça" to "Portaré suc de poma",
        "Torneig d’escacs" to "Necessitem dos taulers més",
        "Velers de la Costa Brava" to "Quin vent farà?",
        "Campaments d’estiu" to "S’ha obert la inscripció",
        "L’hort de casa" to "Demà plantem els tomàquets",
        "Estudi de disseny" to "Ja tinc les proves de color",
        "Vespre de jocs" to "Porto el dòmino",
        "Assaig de la coral" to "Tinc les partitures a la carpeta",
        "Sopar de festa major" to "Quants serem?",
        "Grup de bàsquet" to "El partit és a les sis"
    )

    private fun account(): Long {
        check(store.profile?.name == "Ada Digues" && store.profiles.all { it.address.endsWith("@nine.testrun.org") })
        return requireNotNull(store.accountId)
    }

    private fun ledger(id: Long) = File(app.noBackupFilesDir, "scroll-fixture-$id")

    @Test fun addTemporaryGroupsAndDrafts() = launch("diguesScrollSetup") {
        val account = account()
        val ledger = ledger(account)
        val before = requireNotNull(store.dialogs)
        val peer = before.all.single { it.isEncrypted && it.name == "Test Peer" }
        check(before.accountId == account && !peer.isArchived && !peer.isMuted)
        check(before.all.none { row -> drafts.any { it.first == row.name } })
        check(ledger.createNewFile())
        ledger.writeText("${peer.id} ${peer.isPinned}\n")
        runBlocking {
            for ((i, row) in drafts.withIndex().reversed()) {
                val chat = store.client.rpc<Long>("create_group_chat", account, row.first, true)
                ledger.appendText("$i $chat\n")
                val key = ChatKey(account, chat)
                check(store.client.getFullChatById(key).contactIds.orEmpty().none { it > 9 })
                store.client.setDraft(key, row.second, null)
                if (i % 7 == 1) store.client.mute(key, null)
                if (i == drafts.lastIndex) store.client.command("set_chat_visibility", account, chat, "Archived")
            }
            if (!peer.isPinned) store.client.command("set_chat_visibility", account, peer.id, "Pinned")
            store.refresh()
            withTimeout(15_000) {
                snapshotFlow { store.dialogs }.first { data ->
                    data != null && data.main.size >= before.main.size + drafts.size - 1 &&
                        data.main.first().id == peer.id && data.main.first().isPinned
                }
            }
        }
        ui.waitForIdle()
    }

    @Test fun removeOnlyUntouchedTemporaryGroups() = launch("diguesScrollCleanup") {
        val account = account()
        val ledger = ledger(account)
        val saved = ledger.readLines()
        val (peer, pinned) = saved.first().split(" ")
        val before = requireNotNull(store.dialogs)
        check(before.byId.getValue(peer.toLong()).name == "Test Peer")
        runBlocking {
            for (record in saved.drop(1)) {
                val (index, id) = record.split(" ").map(String::toInt)
                val entry = before.byId[id.toLong()] ?: continue
                val key = ChatKey(account, entry.id)
                check(entry.name == drafts[index].first)
                check(store.client.getDraft(key)?.text?.let { it == drafts[index].second } != false)
                check(store.client.getFullChatById(key).contactIds.orEmpty().none { it > 9 })
                check(history(key).none { it.isOutgoing && !it.isInfo })
                store.client.command("delete_chat", account, key.chatId)
            }
            if (pinned == "false") store.client.command("set_chat_visibility", account, peer.toLong(), "Normal")
            check(store.client.loadDialogs(account).all.none { row -> drafts.any { it.first == row.name } })
            check(ledger.delete())
        }
    }
}
