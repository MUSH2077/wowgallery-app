/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.web
import java.io.ByteArrayInputStream
import java.io.FilterInputStream
import java.io.InputStream
import java.io.IOException
import java.net.Proxy
import java.net.ProxySelector
import java.net.SocketAddress
import java.net.URI
import java.util.Collections
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import okhttp3.ConnectionPool
import okhttp3.CookieJar
import okhttp3.Call
import okhttp3.Dns
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response

internal data class WebNetworkResponse(
    val mime: String,
    val encoding: String?,
    val status: Int,
    val reason: String,
    val headers: Map<String, String>,
    val stream: InputStream,
    val failureReason: String = "",
)

internal class WebNetworkClient(
    private val policy: WebNetworkPolicy,
    dns: Dns = Dns.SYSTEM,
    allowFakeIp: () -> Boolean = { false },
    proxySelector: ProxySelector? = ProxySelector.getDefault(),
    private val transport: ((Request) -> Response)? = null,
) {
    private val lock = Any()
    private val closed = AtomicBoolean()
    private val calls = Collections.newSetFromMap(java.util.IdentityHashMap<Call, Boolean>())
    private val responses = Collections.newSetFromMap(java.util.IdentityHashMap<Response, Boolean>())
    private val client = OkHttpClient.Builder()
        .dns(PublicWebDns(dns, allowFakeIp))
        .proxySelector(WebNetworkProxySelector(policy, dns, proxySelector))
        .cookieJar(CookieJar.NO_COOKIES)
        .cache(null)
        .connectionPool(ConnectionPool(0, 1, TimeUnit.SECONDS))
        .followRedirects(false)
        .followSslRedirects(false)
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .build()

    fun open(url: String, method: String = "GET", headers: Map<String, String> = emptyMap()): WebNetworkResponse {
        if (method !in setOf("GET", "HEAD", "OPTIONS")) return denied("method-not-readonly", 405)
        var target = policy.allowedUrl(url) ?: return denied("network-not-permitted")
        val visited = mutableSetOf<String>()
        return try {
            repeat(6) { hop ->
                if (closed.get() || !visited.add(target.toString())) return denied("network-unavailable")
                val request = Request.Builder().url(target).method(method, null).apply {
                    headers.forEach { (name, value) ->
                        if (name.lowercase() in requestHeaders ||
                            method == "OPTIONS" && name.lowercase() in preflightHeaders ||
                            name.equals("Origin", true) && value == WebWallpaperAssets.ORIGIN) {
                            header(name, value)
                        }
                    }
                    header("Cache-Control", "no-store")
                }.build()
                val call = if (transport == null) client.newCall(request) else null
                if (call != null && !track(call)) return denied("network-unavailable")
                val result = try {
                    transport?.invoke(request) ?: call!!.execute()
                } finally {
                    if (call != null) untrack(call)
                }
                if (closed.get()) { result.close(); return denied("network-unavailable") }
                if (result.code in redirectCodes) {
                    val next = result.header("Location")?.let { target.resolve(it) }
                    result.close()
                    if (method == "OPTIONS") return denied("redirect-not-permitted")
                    target = next?.takeIf { hop < 5 && policy.allows(it.toString()) }
                        ?: return denied("redirect-not-permitted")
                } else {
                    if (result.code !in 200..299 && result.code !in 400..599) {
                        result.close()
                        return denied("invalid-network-response")
                    }
                    return response(result) ?: denied("network-unavailable")
                }
            }
            denied("redirect-not-permitted")
        } catch (_: Exception) {
            denied("network-unavailable")
        }
    }

    private fun response(response: Response): WebNetworkResponse? {
        if (!track(response)) return null
        val body = response.body
        val type = body?.contentType()
        val headers = response.headers.names().filter { it.lowercase() !in blockedResponseHeaders }
            .associateWith { response.headers.values(it).joinToString(", ") }.toMutableMap()
        headers["Cache-Control"] = "no-store"
        val source = body?.byteStream() ?: ByteArrayInputStream(ByteArray(0))
        val stream = object : FilterInputStream(source) {
            private val streamClosed = AtomicBoolean()
            override fun close() {
                if (!streamClosed.compareAndSet(false, true)) return
                try { super.close() } finally { untrack(response); response.close() }
            }
        }
        return WebNetworkResponse(
            if (type == null) "application/octet-stream" else "${type.type}/${type.subtype}",
            type?.charset()?.name(),
            response.code,
            responseReason(response.code),
            headers,
            stream,
        )
    }

    private fun track(call: Call): Boolean = synchronized(lock) {
        if (closed.get()) false else calls.add(call)
    }

    private fun untrack(call: Call) = synchronized(lock) { calls.remove(call) }

    private fun track(response: Response): Boolean = synchronized(lock) {
        if (closed.get()) {
            response.close()
            false
        } else {
            responses.add(response)
        }
    }

    private fun untrack(response: Response) = synchronized(lock) { responses.remove(response) }

    fun close() {
        val pendingCalls: List<Call>
        val pendingResponses: List<Response>
        synchronized(lock) {
            if (!closed.compareAndSet(false, true)) return
            pendingCalls = calls.toList()
            pendingResponses = responses.toList()
            calls.clear()
            responses.clear()
        }
        pendingCalls.forEach(Call::cancel)
        pendingResponses.forEach(Response::close)
        client.dispatcher.cancelAll()
        client.connectionPool.evictAll()
        client.dispatcher.executorService.shutdown()
    }

    companion object {
        private val redirectCodes = setOf(301, 302, 303, 307, 308)
        private val requestHeaders = setOf("accept", "accept-language", "range")
        private val preflightHeaders = setOf("access-control-request-method", "access-control-request-headers")
        private val blockedResponseHeaders = setOf(
            "set-cookie", "set-cookie2", "clear-site-data", "refresh", "location",
            "connection", "keep-alive", "transfer-encoding", "proxy-authenticate", "cache-control",
        )

        private fun responseReason(status: Int) = when (status) {
            200 -> "OK"
            201 -> "Created"
            202 -> "Accepted"
            204 -> "No Content"
            206 -> "Partial Content"
            301 -> "Moved Permanently"
            302 -> "Found"
            303 -> "See Other"
            304 -> "Not Modified"
            307 -> "Temporary Redirect"
            308 -> "Permanent Redirect"
            400 -> "Bad Request"
            401 -> "Unauthorized"
            403 -> "Forbidden"
            404 -> "Not Found"
            405 -> "Method Not Allowed"
            408 -> "Request Timeout"
            410 -> "Gone"
            429 -> "Too Many Requests"
            in 500..599 -> "Server Error"
            else -> "Response"
        }

        private fun denied(reason: String, status: Int = 403) = WebNetworkResponse(
            "text/plain", "UTF-8", status, if (status == 405) "Method Not Allowed" else "Forbidden",
            mapOf("Cache-Control" to "no-store", "Content-Length" to "0"),
            ByteArrayInputStream(ByteArray(0)), reason,
        )
    }
}

internal class WebNetworkProxySelector(
    private val policy: WebNetworkPolicy,
    dns: Dns,
    private val delegate: ProxySelector?,
) : ProxySelector() {
    private val dns = dns

    override fun select(uri: URI): List<Proxy> {
        require(policy.allows(uri.toString())) { "Web proxy target denied" }
        val proxies = delegate?.select(uri).orEmpty().filter {
            it.type() == Proxy.Type.HTTP || it.type() == Proxy.Type.SOCKS || it.type() == Proxy.Type.DIRECT
        }.ifEmpty { listOf(Proxy.NO_PROXY) }
        if (proxies.any { it.type() != Proxy.Type.DIRECT }) {
            // CONNECT bypasses OkHttp's destination DNS; validate it before using the system proxy.
            PublicWebDns(dns, allowFakeIp = { true }).lookup(uri.host.removeSurrounding("[", "]"))
        }
        return proxies
    }

    override fun connectFailed(uri: URI, address: SocketAddress, error: IOException) {
        delegate?.connectFailed(uri, address, error)
    }
}
