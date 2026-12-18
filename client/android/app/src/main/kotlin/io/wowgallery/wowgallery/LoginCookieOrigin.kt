package io.wowgallery.wowgallery

import java.net.URI
import java.net.URISyntaxException

/** Origin validation for the host-only login channel, never exposed to scripts. */
object LoginCookieOrigin {
    fun parse(value: String?): String? {
        if (value == null) return null
        val uri = try { URI(value) } catch (_: URISyntaxException) { return null }
        return value.takeIf {
            uri.scheme == "https" && !uri.host.isNullOrBlank() &&
                uri.rawUserInfo == null && (uri.port == -1 || uri.port == 443) &&
                (uri.rawPath.isNullOrEmpty() || uri.rawPath == "/") &&
                uri.rawQuery == null && uri.rawFragment == null
        }
    }
}
