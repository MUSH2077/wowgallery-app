/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.web
import java.net.InetAddress
import java.net.UnknownHostException
import okhttp3.Dns
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

internal class WebNetworkPolicy(val mode: String) {
    fun allows(url: String): Boolean = allowedUrl(url) != null

    internal fun allowedUrl(value: String): HttpUrl? {
        if (mode !in setOf("trusted", "all") || value.any { it <= ' ' || it == '\\' }) return null
        val parsed = value.toHttpUrlOrNull() ?: return null
        if (!parsed.isHttps || parsed.port != 443 || parsed.username.isNotEmpty() || parsed.password.isNotEmpty()) return null
        val authority = value.substringAfter("://", "").substringBefore('/').substringBefore('?').substringBefore('#')
        if ('@' in authority) return null
        val host = parsed.host.lowercase()
        if (!publicHost(host)) return null
        if (mode == "trusted" && host !in trustedHosts &&
            trustedSubdomains.none { host == it || host.endsWith(".$it") }) return null
        return parsed
    }

    fun contentSecurityPolicy(): String {
        val external = when (mode) {
            "all" -> " https:"
            "trusted" -> " " + (trustedHosts.map { "https://$it" } +
                trustedSubdomains.flatMap { listOf("https://$it", "https://*.$it") }).joinToString(" ")
            else -> ""
        }
        return "default-src 'self' data: blob:; " +
            "script-src 'self' 'unsafe-inline' 'unsafe-eval' blob:$external; " +
            "style-src 'self' 'unsafe-inline' data: blob:$external; " +
            "img-src 'self' data: blob:$external; media-src 'self' data: blob:$external; " +
            "font-src 'self' data: blob:$external; connect-src 'self' data: blob:$external; " +
            "frame-src 'none'; worker-src 'self' blob:; object-src 'none'; base-uri 'self'; form-action 'none'"
    }

    private fun publicHost(host: String): Boolean {
        if (host.isEmpty() || host.endsWith('.') || host == WebWallpaperAssets.HOST) return false
        if (':' in host || host.all { it.isDigit() || it == '.' }) {
            return runCatching {
                val address = InetAddress.getByName(host)
                !isSyntheticAddress(address) && isPublicAddress(address)
            }.getOrDefault(false)
        }
        // Do not let alternate integer/hex IP spellings reach a platform resolver.
        if (host.split('.').all { it.matches(Regex("(?:0[xX][0-9a-fA-F]+|[0-9]+)")) }) return false
        if ('.' !in host || localSuffixes.any { host == it || host.endsWith(".$it") }) return false
        return true
    }

    companion object {
        private val trustedHosts = listOf(
            "lrclib.net", "itunes.apple.com", "api.deezer.com", "api.lyrics.ovh", "music.163.com",
            "api.open-meteo.com", "geocoding-api.open-meteo.com", "wttr.in", "api.openweathermap.org",
            "api.weatherapi.com", "worldtimeapi.org", "fonts.googleapis.com", "fonts.gstatic.com",
            "cdn.jsdelivr.net", "cdnjs.cloudflare.com", "unpkg.com",
        )
        private val trustedSubdomains = listOf("mzstatic.com", "dzcdn.net", "y.qq.com")
        private val localSuffixes = listOf("localhost", "local", "localdomain", "internal", "lan", "home", "invalid", "test")

        internal fun isPublicAddress(address: InetAddress): Boolean {
            val bytes = address.address.map { it.toInt() and 255 }
            if (isNat64Address(bytes)) {
                return isPublicAddress(InetAddress.getByAddress(address.address.copyOfRange(12, 16)))
            }
            if (bytes.size == 4) {
                val a = bytes[0]
                val b = bytes[1]
                val c = bytes[2]
                return a !in setOf(0, 10, 127) && a < 224 &&
                    !(a == 100 && b in 64..127) &&
                    !(a == 169 && b == 254) &&
                    !(a == 172 && b in 16..31) &&
                    !(a == 192 && (b == 168 || b == 0 && c in setOf(0, 2) || b == 88 && c == 99)) &&
                    !(a == 198 && (b in 18..19 || b == 51 && c == 100)) &&
                    !(a == 203 && b == 0 && c == 113)
            }
            if (bytes.size != 16 || (bytes[0] and 0xe0) != 0x20) return false
            // Exclude protocol/tunnel and documentation ranges from global-unicast space.
            if (bytes[0] == 0x20 && bytes[1] == 0x01 &&
                (bytes[2] < 2 || bytes[2] == 0x0d && bytes[3] == 0xb8)) return false
            if (bytes[0] == 0x20 && bytes[1] == 0x02) return false
            if (bytes[0] == 0x3f && bytes[1] == 0xff && (bytes[2] and 0xf0) == 0) return false
            return !address.isAnyLocalAddress && !address.isLoopbackAddress &&
                !address.isLinkLocalAddress && !address.isSiteLocalAddress && !address.isMulticastAddress
        }

        private fun isNat64Address(bytes: List<Int>) =
            bytes.size == 16 && bytes.take(4) == listOf(0x00, 0x64, 0xff, 0x9b) &&
                bytes.subList(4, 12).all { it == 0 }

        private fun isSyntheticAddress(address: InetAddress): Boolean {
            val bytes = address.address.map { it.toInt() and 255 }
            return isFakeIpAddress(address) || isNat64Address(bytes)
        }

        internal fun isFakeIpAddress(address: InetAddress): Boolean {
            val bytes = address.address.map { it.toInt() and 255 }
            return bytes.size == 4 && bytes[0] == 198 && bytes[1] in 18..19
        }
    }
}

internal class PublicWebDns(
    private val delegate: Dns = Dns.SYSTEM,
    private val allowFakeIp: () -> Boolean = { false },
) : Dns {
    override fun lookup(hostname: String): List<InetAddress> {
        val addresses = delegate.lookup(hostname)
        val literal = hostname.any { it == ':' } || hostname.all { it.isDigit() || it == '.' }
        if (addresses.isEmpty() || addresses.any {
                !WebNetworkPolicy.isPublicAddress(it) &&
                    !(WebNetworkPolicy.isFakeIpAddress(it) && !literal && allowFakeIp())
            }) {
            throw UnknownHostException("Non-public web address")
        }
        return addresses
    }
}
