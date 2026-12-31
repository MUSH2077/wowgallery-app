/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.steam

import io.wowgallery.wowgallery.wallpaper.scene.PkgArchive
import io.wowgallery.wowgallery.wallpaper.web.WebLibrary
import io.wowgallery.wowgallery.wallpaper.web.WebPaths
import `in`.dragonbra.javasteam.steam.cdn.Server
import `in`.dragonbra.javasteam.util.SteamKitWebRequestException
import `in`.dragonbra.javasteam.types.ChunkData
import java.io.IOException
import java.net.InetAddress
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.*
import kotlinx.coroutines.selects.select
import kotlinx.coroutines.sync.Mutex
import okhttp3.ConnectionPool
import okhttp3.Dns
import okhttp3.OkHttpClient

// A host can have several edges. Never change the request URL, TLS identity or grant.
internal class VideoEndpoints(
    private val http: OkHttpClient,
    private val network: () -> Long?,
    private val details: TransferTrace?,
    private val trace: (Diagnostic) -> Unit,
    private val trial: InetAddress? = EndpointNames.trialAddress,
    private val slowMs: Long = 4_000,
) {
    private class Edge(val address: InetAddress, val client: OkHttpClient)
    private val probe = Mutex()
    private val clients = mutableMapOf<InetAddress, Edge>()
    private var nextProbe = 0L
    private val initialNetwork = network()
    @Volatile private var selected: Edge? = null
    @Volatile private var changedNetwork = false

    private fun sameNetwork(): Boolean {
        if (initialNetwork == null || changedNetwork) return false
        if (network() == initialNetwork) return true
        changedNetwork = true
        selected = null
        details?.log("默认网络变化，退出地址优选")
        return false
    }

    private fun edge(address: InetAddress): Edge = clients.getOrPut(address) {
        val dns = object : Dns {
            override fun lookup(hostname: String) = if (hostname == backupHost) listOf(address) else http.dns.lookup(hostname)
        }
        Edge(address, http.newBuilder().connectionPool(ConnectionPool()).dns(dns).build())
    }

    // Platform DNS may ignore interrupts. A finished block or user cancellation must not wait for it.
    private suspend fun resolve(): List<InetAddress> = suspendCancellableCoroutine { waiting ->
        val lookup = http.dispatcher.executorService.submit {
            try {
                waiting.resume(http.dns.lookup(backupHost))
            } catch (e: Exception) {
                waiting.resumeWithException(e)
            }
        }
        waiting.invokeOnCancellation { lookup.cancel(true) }
    }

    private suspend fun candidate(current: InetAddress): Edge? {
        val active = selected
        if (active != null && active.address != current) return active
        val now = System.nanoTime() / 1_000_000
        if (now < nextProbe) return null
        nextProbe = now + 15_000
        val addresses = try {
            withTimeoutOrNull(2_000) { resolve() } ?: throw java.net.SocketTimeoutException()
        } catch (e: IOException) {
            details?.log("低速重新解析失败 ${TransferTrace.failure(e)}")
            return null
        }
        currentCoroutineContext().ensureActive()
        val other = addresses.firstOrNull { it != current } ?: trial?.takeUnless { it == current }
        details?.log("低速重新解析 当前=${EndpointNames.address(current)} " +
            "DNS=${addresses.joinToString { EndpointNames.address(it) }} 候选=${EndpointNames.address(other)}")
        if (other != null) return edge(other)
        // A single lagging socket can hold up an otherwise fast file. Try a fresh pool once.
        if (active == null && current in addresses) return edge(current)
        return null
    }

    suspend fun read(
        server: Server, chunk: ChunkData, buffers: BlockBuffers,
        verified: suspend (OkHttpClient, VideoBlock, BlockBuffers) -> ByteArray,
    ): ByteArray {
        val block = VideoBlock(buffers.compressed(chunk.compressedLength), chunk.offset)
        if (server.vHost != backupHost || server.protocol != Server.ConnectionProtocol.HTTPS ||
            server.port != 443 || !sameNetwork()) return verified(http, block, buffers)
        val active = selected
        suspend fun primary(): ByteArray {
            if (active == null) return verified(http, block, buffers)
            try {
                return verified(active.client, block, buffers)
            } catch (e: Exception) {
                currentCoroutineContext().ensureActive()
                if (e is SteamKitWebRequestException && e.statusCode in listOf(401, 403, 429)) throw e
                if (e !is IOException && e !is SteamKitWebRequestException) throw e
                if (selected === active) selected = null
                details?.log("优选地址失败，回到系统解析 ${TransferTrace.failure(e)}")
                return verified(http, block, buffers)
            }
        }
        if (chunk.compressedLength !in 65536..2097152 || chunk.uncompressedLength > 2097152) return primary()
        return coroutineScope {
            val started = System.nanoTime()
            val probing = CompletableDeferred<Unit>()
            val original = async {
                try {
                    Result.success(primary())
                } catch (e: SteamKitWebRequestException) {
                    if (!retryableCdnStatus(e.statusCode)) throw e
                    Result.failure(e)
                } catch (e: IOException) {
                    currentCoroutineContext().ensureActive()
                    Result.failure(e)
                }
            }
            val alternate = async {
                delay(slowMs)
                while (isActive) {
                    if (!sameNetwork()) break
                    val current = block.address
                    if (current != null && probe.tryLock()) {
                        try {
                            val target = candidate(current)
                            if (target != null && sameNetwork()) {
                                probing.complete(Unit)
                                return@async tryBlock(chunk, target, current, started, verified)
                            }
                        } finally {
                            probe.unlock()
                        }
                    }
                    delay(500)
                }
                null
            }
            try {
                select {
                    original.onAwait { result ->
                        if (result.isFailure && probing.isCompleted) alternate.await() ?: result.getOrThrow()
                        else result.getOrThrow()
                    }
                    alternate.onAwait { bytes ->
                        if (bytes == null) original.await().getOrThrow() else {
                            original.cancel()
                            buffers.discardCompressed()
                            bytes
                        }
                    }
                }
            } finally {
                alternate.cancel()
            }
        }
    }

    private suspend fun tryBlock(
        chunk: ChunkData, target: Edge, current: InetAddress, started: Long,
        verified: suspend (OkHttpClient, VideoBlock, BlockBuffers) -> ByteArray,
    ): ByteArray? {
        val before = System.nanoTime()
        val originalMs = elapsedMs(started)
        val buffers = BlockBuffers()
        val block = VideoBlock(buffers.compressed(chunk.compressedLength), chunk.offset)
        val label = "试传@${chunk.offset} ${EndpointNames.address(current)} → ${EndpointNames.address(target.address)}"
        details?.log("$label 原请求已用=${originalMs}ms")
        val bytes = try {
            withTimeoutOrNull(4_000) { verified(target.client, block, buffers) }
        } catch (e: Exception) {
            currentCoroutineContext().ensureActive()
            if (e is SteamKitWebRequestException && e.statusCode == 429) throw e
            details?.log("$label 失败 ${TransferTrace.failure(e)}，保留原请求")
            return null
        }
        if (bytes == null) {
            details?.log("$label 超时，保留原请求")
            return null
        }
        currentCoroutineContext().ensureActive()
        val ms = elapsedMs(before).coerceAtLeast(1)
        val speed = chunk.compressedLength * 1000L / ms
        val prefer = target.address != current && block.address == target.address &&
            ms * 2 <= originalMs && speed >= 500_000 && sameNetwork()
        if (prefer && selected !== target) {
            selected = target
            trace(Diagnostic(Event.EDGE_SELECTED, speed = speed, ms = ms.toLong()))
        }
        details?.log("$label 校验通过 ${ms}ms ${speed}B/s 优选=$prefer")
        return bytes
    }

    fun close() {
        clients.values.forEach { it.client.connectionPool.evictAll() }
    }
}
