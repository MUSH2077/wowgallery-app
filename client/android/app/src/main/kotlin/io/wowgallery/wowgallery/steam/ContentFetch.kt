/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.steam

import io.wowgallery.wowgallery.wallpaper.scene.PkgArchive
import io.wowgallery.wowgallery.wallpaper.web.WebLibrary
import io.wowgallery.wowgallery.wallpaper.web.WebPaths
import `in`.dragonbra.javasteam.steam.cdn.Server
import `in`.dragonbra.javasteam.util.SteamKitWebRequestException
import java.io.IOException
import java.net.SocketTimeoutException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull

internal class ContentNodeUnavailable(message: String, val transient: Boolean = false) : Exception(message)
internal class InvalidContentBlock : IOException()
internal class NodeGrant(val host: String, token: String, val expiresAtMillis: Long) {
    val token = token.removePrefix("?")
}
internal class InvalidNodeGrant : IOException()
internal const val MANIFEST_BUDGET_MS = 28_000L
internal fun retryableCdnStatus(code: Int) = code == 408 || code in 500..599

internal enum class ContentStage(val label: String) {
    MANIFEST("文件清单"), PROJECT("作品描述"), VIDEO("视频块"), SCENE("场景文件"), WEB("网页文件"),
}

internal class CorruptContentBlock(stage: ContentStage) : UserFailure(
    if (stage == ContentStage.VIDEO) "视频块校验失败，请重试" else "作品数据块校验失败，请重试",
)

internal fun ContentStage.isDepotBlock() =
    this == ContentStage.VIDEO || this == ContentStage.SCENE || this == ContentStage.WEB

internal class ContentFetch(
    private val trace: (Diagnostic) -> Unit,
    private val nowMillis: () -> Long = System::currentTimeMillis,
    private val labels: NodeLabels = NodeLabels(),
    private val waitToRetry: suspend (Long) -> Unit = { delay(it + kotlin.random.Random.nextLong(250)) },
    private val nanoTime: () -> Long = System::nanoTime,
    private val authorize: suspend (String) -> NodeGrant,
) {
    private val grants = ConcurrentHashMap<Pair<String, Boolean>, NodeGrant>()
    private val authorization = ConcurrentHashMap<Pair<String, Boolean>, Mutex>()
    private val proven = ConcurrentHashMap.newKeySet<Pair<ContentStage, NodeLabel>>()
    private val started = nanoTime()

    private fun NodeGrant.expired() = expiresAtMillis in 1..nowMillis()

    private suspend fun grant(key: Pair<String, Boolean>, stage: ContentStage, node: NodeLabel,
        status: Int? = null): NodeGrant = authorization.getOrPut(key) { Mutex() }.withLock {
        currentCoroutineContext().ensureActive()
        grants[key]?.takeUnless { it.expired() }?.let { return@withLock it }
        trace(Diagnostic(Event.CDN_GRANT, stage = stage, node = node, status = status))
        val (host, local) = key
        val result = if (local) {
            try {
                withTimeoutOrNull(4_000) { authorize(host) } ?: throw SocketTimeoutException()
            } catch (e: Exception) {
                currentCoroutineContext().ensureActive()
                if (e is UserFailure || e is IOException || e is SteamLinkLost) throw e
                throw IOException("节点授权暂不可用", e)
            }
        } else authorize(host)
        if (result.host != host || local && (result.expiresAtMillis <= nowMillis() || result.token.isBlank())) {
            throw InvalidNodeGrant()
        }
        if (result.expired()) throw UserFailure("Steam 内容节点授权已过期，请检查系统时间后重试")
        grants[key] = result
        result
    }

    private suspend fun <T> request(server: Server, stage: ContentStage, node: NodeLabel,
        block: suspend (Server, NodeGrant?) -> T, beforeBlock: () -> Unit = {}): T {
        val local = server.protocol == Server.ConnectionProtocol.HTTP
        if (local && (!stage.isDepotBlock() || !server.localCache())) throw InvalidNodeGrant()
        // Steam identifies the server by host. JavaSteam uses vHost only for the URL.
        val key = requireNotNull(server.host) to local
        var current = grants[key]?.takeUnless { it.expired() }
            ?: if (local || grants.containsKey(key)) grant(key, stage, node) else null
        var refreshed = false
        while (true) {
            try {
                beforeBlock()
                return block(server, current)
            } catch (e: Exception) {
                val status = when (e) {
                    is SteamKitWebRequestException -> e.statusCode
                    is EdgeRefused -> if (current != null) 403 else throw e
                    else -> throw e
                }
                if (status != 401 && status != 403) throw e
                // A late rejection must not evict a newer grant issued to another worker.
                if (local && current != null) grants.remove(key, current)
                if (refreshed || current != null && !current.expired()) throw e
                current = grant(key, stage, node, status)
                refreshed = true
            }
        }
    }

    suspend fun preAuthorizeLocal(nodes: ContentNodes, stage: ContentStage) = coroutineScope {
        nodes.localServers().map { server ->
            launch {
                try {
                    grant(requireNotNull(server.host) to true, stage, labels.forServer(server))
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    // The normal request path remains responsible for fallback and retry.
                }
            }
        }.joinAll()
    }

    suspend fun <T : Any> fetch(
        nodes: ContentNodes, stage: ContentStage, bytes: Int = 0, block: suspend (Server, NodeGrant?) -> T,
    ): T {
        val requestStarted = nanoTime()
        var retries = 0
        var corruptRetries = 0
        val failures = BlockFailures()
        while (true) {
            failures.invalid = false
            try {
                return attempt(
                    nodes, stage, bytes, retries + corruptRetries > 0, failures, requestStarted, block,
                )
            } catch (e: ContentNodeUnavailable) {
                currentCoroutineContext().ensureActive()
                if (!stage.isDepotBlock()) {
                    if (!e.transient || retries >= 2 || remainingMs(stage, requestStarted) < 2_000) throw e
                    trace(Diagnostic(Event.METADATA_RETRY, stage = stage, count = ++retries))
                    waitToRetry(400L * retries)
                    if (remainingMs(stage, requestStarted) <= 0) throw e
                } else if (failures.transient && retries < 3) {
                    trace(Diagnostic(Event.BLOCK_RETRY, count = ++retries))
                    waitToRetry(600L * retries * retries)
                } else if (failures.invalid && corruptRetries < 2) {
                    trace(Diagnostic(Event.BLOCK_RETRY, Fault.INVALID, count = ++corruptRetries))
                    waitToRetry(300L * corruptRetries)
                } else if (failures.invalid && !failures.network && !failures.httpFailure) {
                    throw CorruptContentBlock(stage)
                } else throw e
            }
        }
    }

    private fun remainingMs(stage: ContentStage, requestStarted: Long): Long {
        if (stage in setOf(ContentStage.SCENE, ContentStage.WEB)) {
            return 34_000L - TimeUnit.NANOSECONDS.toMillis(nanoTime() - requestStarted)
        }
        val deadline = if (stage == ContentStage.MANIFEST) MANIFEST_BUDGET_MS else 34_000L
        return deadline - TimeUnit.NANOSECONDS.toMillis(nanoTime() - started)
    }

    private class BlockFailures {
        val refused = mutableSetOf<Server>()
        var status = 0
        var httpFailure = false
        var network = false
        var invalid = false
        var transient = false
    }

    private suspend fun <T : Any> attempt(
        nodes: ContentNodes, stage: ContentStage, bytes: Int, retry: Boolean, failures: BlockFailures,
        requestStarted: Long, block: suspend (Server, NodeGrant?) -> T,
    ): T {
        failures.transient = false
        val tried = failures.refused.toMutableSet()
        var linkLost: SteamLinkLost? = null
        while (true) {
            currentCoroutineContext().ensureActive()
            val server = nodes.acquire(tried, bytes > 0) ?: break
            var start = nanoTime()
            var failed: Boolean? = null
            var retire = false
            var edgeRefused = false
            val node = labels.forServer(server)
            fun record(reason: Fault, code: Int? = null) {
                failed = true
                proven.remove(stage to node)
                trace(Diagnostic(Event.CDN_FAILURE, reason, stage = stage, node = node,
                    status = code, ms = elapsedMs(start)))
            }
            try {
                val result = if (stage.isDepotBlock()) request(server, stage, node, block) {
                    start = nanoTime()
                } else {
                    // Metadata shares its task budget; each scene resource gets its own timeout window.
                    val budget = remainingMs(stage, requestStarted) / nodes.remainingAttempts(tried)
                    withTimeoutOrNull(budget) { request(server, stage, node, block) } ?: throw SocketTimeoutException()
                }
                failed = false
                if (proven.add(stage to node) || tried.isNotEmpty() || retry) {
                    trace(Diagnostic(if (tried.isEmpty() && !retry) Event.CDN_OK else Event.CDN_RECOVERY,
                        stage = stage, node = node, ms = elapsedMs(start)))
                }
                return result
            } catch (e: CancellationException) {
                throw e
            } catch (e: SteamKitWebRequestException) {
                currentCoroutineContext().ensureActive()
                val code = e.statusCode
                if (code == 0) failures.invalid = true
                if (code == 0) record(Fault.INVALID) else record(Fault.HTTP, code)
                if (code == 429) throw UserFailure("${stage.label}请求过于频繁（HTTP 429），请稍后再试")
                if (retryableCdnStatus(code)) failures.transient = true
                retire = server.protocol == Server.ConnectionProtocol.HTTP && code in 300..399
                if (code == 401 || code == 403) {
                    edgeRefused = true
                    failures.refused.add(server)
                    if (!failures.httpFailure) failures.status = code
                    continue
                }
                if (code != 0 && (!retire || !failures.httpFailure)) failures.status = code
                if (code != 0 && !retire) failures.httpFailure = true
            } catch (_: InvalidNodeGrant) {
                currentCoroutineContext().ensureActive()
                retire = true
                record(Fault.AUTH)
            } catch (_: EdgeRefused) {
                currentCoroutineContext().ensureActive()
                edgeRefused = true
                failures.refused.add(server)
                if (!failures.httpFailure) failures.status = 403
                record(Fault.HTTP, 403)
            } catch (e: IOException) {
                currentCoroutineContext().ensureActive()
                if (e is InvalidContentBlock) failures.invalid = true else {
                    failures.network = true
                    if (connectionFailure(e).retryable) failures.transient = true
                }
                record(Fault.of(e).let { if (it == Fault.IO) Fault.NETWORK else it })
            } catch (e: SteamLinkLost) {
                currentCoroutineContext().ensureActive()
                linkLost = e
                failures.network = true
                if (connectionFailure(e).retryable) failures.transient = true
                record(Fault.DISCONNECTED)
            } catch (e: Exception) {
                currentCoroutineContext().ensureActive()
                record(Fault.of(e))
                throw e
            } finally {
                tried.add(server)
                nodes.release(server, bytes, nanoTime() - start, failed, retire, edgeRefused)
            }
        }
        linkLost?.let { throw it }
        val status = failures.status
        if (!stage.isDepotBlock() && failures.invalid && status == 0 && !failures.network) {
            throw UserFailure("${stage.label}校验失败，请重试")
        }
        if (failures.refused.isNotEmpty() && !failures.network && !failures.httpFailure && !failures.invalid) {
            throw UserFailure("${stage.label}请求被内容节点拒绝（HTTP $status）")
        }
        val reason = when {
            status > 0 && failures.network -> "节点返回 HTTP $status，也出现了连接失败"
            status > 0 -> "内容节点返回 HTTP $status"
            else -> "无法连接内容节点"
        }
        throw ContentNodeUnavailable("${stage.label}获取失败，$reason", failures.transient ||
            stage.isDepotBlock() && failures.invalid && (failures.network || retryableCdnStatus(status)))
    }
}
