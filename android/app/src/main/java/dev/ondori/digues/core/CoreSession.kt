package dev.ondori.digues.core

import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

internal class CoreSession private constructor(private val transport: NativeTransport) {
    val client = RPCClient(transport)
    val dispatcher = EventDispatcher(client)
    private val io = Mutex()
    private var running = false

    suspend fun reconcile(online: Boolean, restart: Boolean = false) = withContext(Dispatchers.IO) {
        io.withLock {
            if (running && !online || restart) transport.stopIo()
            if (online && (!running || restart)) transport.startIo()
            running = online
        }
    }

    suspend fun networkChanged(online: Boolean) = withContext(Dispatchers.IO) {
        io.withLock { if (running) transport.networkChanged(online) }
    }

    companion object {
        // The accounts directory has one writer and one long-polling event consumer per process.
        private val sessions = mutableMapOf<File, CoreSession>()
        suspend fun open(directory: File) = withContext(Dispatchers.IO) {
            val path = directory.canonicalFile
            synchronized(sessions) {
                sessions.getOrPut(path) { CoreSession(NativeTransport(path)) }
            }
        }
    }
}
