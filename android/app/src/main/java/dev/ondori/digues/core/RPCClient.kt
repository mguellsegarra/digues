package dev.ondori.digues.core

import java.io.Closeable
import java.io.File
import java.io.IOException
import java.util.concurrent.atomic.AtomicLong
import kotlin.concurrent.thread
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.*

internal val wire = Json { ignoreUnknownKeys = true }

internal fun JsonElement?.scalar() = (this as? JsonPrimitive)?.takeUnless { it.isString }
internal fun JsonElement?.string() = (this as? JsonPrimitive)?.takeIf { it.isString }?.content

private fun JsonObject.result(): JsonElement {
    val error = get("error")
    if (error != null && error != JsonNull) {
        val fields = error as? JsonObject ?: throw SerializationException("Invalid RPC error")
        val code = fields["code"].scalar()?.intOrNull ?: throw SerializationException("Invalid RPC error code")
        val message = fields["message"].string() ?: throw SerializationException("Invalid RPC error message")
        throw CoreError(code, message)
    }
    return get("result") ?: throw SerializationException("Missing RPC result")
}

internal interface CoreClient {
    suspend fun request(method: String, params: JsonArray): JsonElement
}

internal class CoreError(val code: Int, message: String) : IOException(message)

internal interface RpcTransport : Closeable {
    fun request(data: ByteArray): Boolean
    fun nextResponse(): ByteArray?
}

internal object Native {
    init { System.loadLibrary("digues_core") }

    external fun open(path: ByteArray): Long
    external fun request(handle: Long, bytes: ByteArray): Boolean
    external fun nextResponse(handle: Long): ByteArray?
    external fun startIo(handle: Long)
    external fun stopIo(handle: Long)
    external fun maybeNetwork(handle: Long)
    external fun networkLost(handle: Long)
    external fun close(handle: Long)
}

internal class NativeTransport(directory: File) : RpcTransport {
    private val handle = Native.open(directory.canonicalPath.encodeToByteArray()).also {
        if (it == 0L) throw IOException("Accounts directory unavailable")
    }

    override fun request(data: ByteArray) = Native.request(handle, data)
    override fun nextResponse() = Native.nextResponse(handle)
    fun startIo() = Native.startIo(handle)
    fun stopIo() = Native.stopIo(handle)
    fun networkChanged(online: Boolean) = if (online) Native.maybeNetwork(handle) else Native.networkLost(handle)
    override fun close() = Native.close(handle)
}

internal class RPCClient(private val transport: RpcTransport) : CoreClient, Closeable {
    private val nextId = AtomicLong()
    private val pending = mutableMapOf<Long, CompletableDeferred<JsonElement>>()
    private var failure: Exception? = null
    internal val pendingCount get() = synchronized(pending) { pending.size }

    init {
        thread(name = "Digues RPC", isDaemon = true) {
            try {
                while (true) {
                    val bytes = transport.nextResponse() ?: break
                    val response = wire.parseToJsonElement(bytes.decodeToString()).jsonObject
                    val id = response["id"].scalar()?.longOrNull
                        ?: throw SerializationException("Invalid RPC identifier")
                    val waiter = synchronized(pending) { pending.remove(id) } ?: continue
                    // An invalid result with a known id belongs to just that request.
                    try {
                        waiter.complete(response.result())
                    } catch (e: Exception) {
                        waiter.completeExceptionally(e)
                    }
                }
                fail(IOException("RPC response channel closed"))
            } catch (e: Exception) {
                fail(e)
            }
        }
    }

    override suspend fun request(method: String, params: JsonArray): JsonElement = withContext(Dispatchers.IO) {
        val id = nextId.incrementAndGet()
        val message = buildJsonObject {
            put("jsonrpc", "2.0")
            put("id", id)
            put("method", method)
            put("params", params)
        }.toString().encodeToByteArray()
        val waiter = CompletableDeferred<JsonElement>()
        ensureActive()
        synchronized(pending) {
            failure?.let { throw it }
            pending[id] = waiter
        }
        try {
            ensureActive()
            if (!transport.request(message)) throw IOException("Closed RPC session")
            waiter.await()
        } finally {
            synchronized(pending) { pending.remove(id) }
        }
    }

    private fun fail(error: Exception) {
        val waiters = synchronized(pending) {
            if (failure != null) return
            failure = error
            pending.values.toList().also { pending.clear() }
        }
        waiters.forEach { it.completeExceptionally(error) }
    }

    override fun close() {
        fail(IOException("Closed RPC session"))
        transport.close()
    }
}
