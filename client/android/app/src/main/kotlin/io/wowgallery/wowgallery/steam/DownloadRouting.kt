/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.steam

import io.wowgallery.wowgallery.wallpaper.scene.PkgArchive
import io.wowgallery.wowgallery.wallpaper.web.WebLibrary
import io.wowgallery.wowgallery.wallpaper.web.WebPaths
import `in`.dragonbra.javasteam.steam.cdn.Server
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient

// All encrypted content shares route discovery; metadata keeps its separate HTTPS-only nodes.
internal class DownloadRouting(
    scope: CoroutineScope,
    private val servers: List<Server>,
    http: OkHttpClient,
    private val network: () -> Long?,
    private val history: RouteHistory,
    private val monitor: SpeedMonitor,
    private val labels: NodeLabels,
    private val trace: (Diagnostic) -> Unit,
    private val details: TransferTrace?,
    private val preAuthorize: suspend (ContentNodes) -> Unit = {},
) {
    private val nearby = if (needsLocalDirectory(servers)) scope.async { nearbyCaches(http, trace) } else null

    suspend fun <T> transfer(preferred: Server?, block: suspend (ContentNodes) -> T): T = coroutineScope {
        val lateDirectory = nearby?.takeUnless { it.isCompleted }
        val routes = contentRoutes(servers, if (lateDirectory == null) nearby?.await() else emptyList())
        logRoutes(routes)
        val route = network()
        val recent = route?.let { history.recall(it, routes.local + routes.secure + routes.backup) }
        val nodes = routes.videoNodes(preferred, recent?.first)
        details?.log("清单成功节点=${preferred?.let { labels.forServer(it) }} " +
            "近期优选=${recent?.let { labels.forServer(it.first) }} 参考速度=${recent?.second ?: 0}B/s")
        if (recent != null) trace(Diagnostic(Event.PREFERRED, node = labels.forServer(recent.first)))
        monitor.baseline = recent?.second ?: 0L
        val preauthorization = launch { preAuthorize(nodes) }
        val supplement = lateDirectory?.let { lookup -> launch {
            val updated = contentRoutes(servers, lookup.await())
            if (updated.local.size + updated.secure.size > routes.local.size + routes.secure.size) {
                nodes.addPrimary(updated.local + updated.secure)
                if (updated.local.isNotEmpty()) preAuthorize(nodes)
                logRoutes(updated)
            }
        } }
        try {
            block(nodes)
        } finally {
            preauthorization.cancel()
            supplement?.cancel()
            nearby?.cancel()
            if (route != null && network() == route) {
                nodes.winner()?.let { history.remember(route, it, monitor.baseline) }
            }
        }
    }

    private fun logRoutes(routes: ContentRoutes) {
        trace(Diagnostic(Event.CDN_CANDIDATES, http = routes.local.size,
            https = routes.secure.size + routes.backup.size, backup = routes.backup.size))
        details?.log("候选 " + (routes.local + routes.secure + routes.backup).joinToString { server ->
            "${server.protocol} ${EndpointNames.host(server.vHost.orEmpty())}:${server.port} 备用=${server in routes.backup}"
        })
    }

    fun close() { nearby?.cancel() }
}
