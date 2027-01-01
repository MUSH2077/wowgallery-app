/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.steam

import io.wowgallery.wowgallery.wallpaper.scene.PkgArchive
import io.wowgallery.wowgallery.wallpaper.web.WebLibrary
import io.wowgallery.wowgallery.wallpaper.web.WebPaths
import `in`.dragonbra.javasteam.steam.cdn.Server

private fun Server.address() = (protocol == Server.ConnectionProtocol.HTTPS) to vHost

internal class NodeLabels {
    private val aliases = mutableMapOf<Pair<Boolean, String?>, NodeLabel>()
    @Synchronized fun forServer(server: Server): NodeLabel {
        val address = server.address()
        return aliases.getOrPut(address) { NodeLabel(address.first, aliases.size + 1) }
    }
}

// Keep only a recent winner, never a grant, a connection or an old directory entry.
internal class RouteHistory(private val now: () -> Long = { System.nanoTime() / 1_000_000 }) {
    private data class Winner(val address: Pair<Boolean, String?>, val time: Long, val baseline: Long)
    private val routes = linkedMapOf<Long, Winner>()

    @Synchronized fun remember(route: Long, server: Server, baseline: Long) {
        routes.remove(route)
        if (routes.size >= 4) routes.remove(routes.keys.first())
        routes[route] = Winner(server.address(), now(), baseline)
    }

    @Synchronized fun recall(route: Long, allowed: List<Server>): Pair<Server, Long>? {
        val entry = routes[route] ?: return null
        if (now() - entry.time !in 0..300_000L) return null
        return allowed.firstOrNull { it.address() == entry.address }?.let { it to entry.baseline }
    }
}

internal class ContentNodes(vararg tiers: List<Server>, private val now: () -> Long = { System.nanoTime() / 1_000_000 }) {
    private class Node(val server: Server, val tier: Int) {
        var active = 0
        var nanosPerByte: Double? = null
        var failed = false
        var retryAfter = 0L
        var retired = false
        var edgeCooldown = false
        var edgeProbe = false
        var samples = 0
        var lastUsed = 0L
        val cost get() = nanosPerByte?.let { it * (active + 1) }
            ?: if (active == 0) 0.0 else Double.MAX_VALUE
    }

    private val nodes = tiers.flatMapIndexed { index, servers -> servers.map { Node(it, index) } }
        .distinctBy { it.server.address() }
        .toMutableList()
    val size get() = nodes.size
    private var lastSuccess: Server? = null
    private var samplesSinceProbe = 0
    private var explore = false
    private var order = 0L

    @Synchronized fun provenServer(): Server? = lastSuccess

    @Synchronized fun assignments(labels: NodeLabels) = nodes.filter { it.active > 0 }
        .associate { labels.forServer(it.server) to it.active }

    @Synchronized fun addPrimary(servers: List<Server>) {
        for (server in servers) {
            if (nodes.none { it.server.address() == server.address() }) {
                nodes.add(Node(server, 0))
            }
        }
    }

    @Synchronized fun localServers() = nodes.map { it.server }.filter { it.localCache() }

    @Synchronized fun winner(): Server? = nodes.filter {
        !it.retired && !it.failed && it.samples >= 2
    }.minByOrNull { it.nanosPerByte!! }?.server

    @Synchronized fun remainingAttempts(tried: Set<Server>): Int {
        val remaining = nodes.filter { !it.retired && it.server !in tried }
        return remaining.count { !it.failed }.takeIf { it > 0 } ?: remaining.size
    }

    @Synchronized fun rebalance(): Boolean {
        explore = nodes.count { it.tier == 0 && !it.retired && !it.failed } > 1
        return explore
    }

    @Synchronized fun acquire(tried: Set<Server>, measure: Boolean): Server? {
        val time = now()
        val available = nodes.filter { !it.retired && it.server !in tried &&
            (!it.edgeCooldown || measure && time >= it.retryAfter && it.active == 0) }
        if (available.isEmpty()) return null
        val viable = available.filter { !it.failed || measure && time >= it.retryAfter }.ifEmpty { available }
        val node = if (!measure) viable.minWith(compareBy<Node> { it.tier }
            .thenBy { it.active }.thenBy { it.lastUsed }) else {
            // A busy cache remains eligible while peers complete their first probes.
            val primary = viable.filter { it.tier < 2 || it.samples > 0 }.ifEmpty { viable }
            val ready = primary
            val first = ready.minOf { it.tier }
            val candidates = ready.filter { it.tier == first }
            val probe = ready.firstOrNull { it.edgeCooldown } ?: when {
                explore -> ready.filter { it.tier == first && it.active == 0 }.minByOrNull { it.lastUsed }
                samplesSinceProbe >= 12 -> ready.firstOrNull { it.samples == 0 && it.active == 0 && it.tier == first }
                else -> null
            }
            val sampleProbe = candidates.filter { it.samples < 2 && it.active == 0 }
                .minWithOrNull(compareBy<Node> { it.samples }.thenBy { it.lastUsed })
            val selected = probe ?: sampleProbe ?: candidates.minWith(
                compareBy<Node> { it.cost }.thenBy { it.active }.thenBy { it.lastUsed },
            )
            if (probe != null) samplesSinceProbe = 0
            explore = false
            selected
        }
        node.active++
        node.edgeProbe = node.edgeCooldown
        node.lastUsed = ++order
        return node.server
    }

    @Synchronized fun release(server: Server, bytes: Int, elapsedNanos: Long, failed: Boolean?,
        retire: Boolean = false, edgeRefused: Boolean = false) {
        val node = nodes.first { it.server === server }
        node.active--
        if (failed == null) return
        node.retired = node.retired || retire || edgeRefused && node.edgeProbe
        // Responses already in flight at the first refusal cannot undo the cooldown or count as a probe.
        if (node.edgeCooldown && !node.edgeProbe) return
        node.edgeCooldown = edgeRefused
        node.edgeProbe = false
        node.failed = failed
        if (failed) node.retryAfter = now() + 30_000
        if (!failed) lastSuccess = server
        if (!failed && bytes > 0) {
            val sample = elapsedNanos.coerceAtLeast(1).toDouble() / bytes
            node.nanosPerByte = node.nanosPerByte?.let { (it + sample) / 2 } ?: sample
            node.samples++
            samplesSinceProbe++
        }
    }
}
