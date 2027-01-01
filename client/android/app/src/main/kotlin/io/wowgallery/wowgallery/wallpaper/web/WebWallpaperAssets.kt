/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.web
import java.io.ByteArrayInputStream
import java.io.File
import java.io.FilterInputStream
import java.io.InputStream
import java.net.URI
import java.nio.charset.Charset

internal data class WebAsset(
    val mime: String,
    val stream: InputStream,
    val status: Int = 200,
    val headers: Map<String, String> = emptyMap(),
    val failureReason: String = "",
    val encoding: String? = "UTF-8",
) {
    val reasonPhrase get() = when (status) {
        200 -> "OK"
        206 -> "Partial Content"
        405 -> "Method Not Allowed"
        416 -> "Range Not Satisfiable"
        else -> "Forbidden"
    }
}

internal enum class WebResourceKind { HTML, SCRIPT, STYLE, IMAGE, VIDEO, AUDIO, FONT, WASM, OTHER }

internal class WebWallpaperAssets(private val folder: File, private val id: String, private val entry: String) {
    val entryPath get() = entry
    val entryUrl get() = "$ORIGIN/$id/" + entry.split('/').joinToString("/") {
        java.net.URLEncoder.encode(it, "UTF-8").replace("+", "%20")
    }

    fun accepts(url: String): Boolean = runCatching {
        val uri = URI(url)
        uri.scheme == "https" && uri.rawAuthority == HOST && uri.path.startsWith("/$id/")
    }.getOrDefault(false)

    fun resourceKind(url: String): WebResourceKind {
        val extension = runCatching { URI(url).path.substringAfterLast('.', "").lowercase() }.getOrDefault("")
        return when (extension) {
            "html", "htm" -> WebResourceKind.HTML
            "js", "mjs", "cjs" -> WebResourceKind.SCRIPT
            "css" -> WebResourceKind.STYLE
            "png", "jpg", "jpeg", "gif", "webp", "avif", "bmp", "ico", "svg" -> WebResourceKind.IMAGE
            "mp4", "m4v", "webm", "ogv", "mov" -> WebResourceKind.VIDEO
            "mp3", "ogg", "oga", "wav", "opus", "flac", "aac", "m4a" -> WebResourceKind.AUDIO
            "woff", "woff2", "ttf", "otf" -> WebResourceKind.FONT
            "wasm" -> WebResourceKind.WASM
            else -> WebResourceKind.OTHER
        }
    }

    fun open(url: String, range: String? = null, head: Boolean = false, document: Boolean = true): WebAsset {
        if (!accepts(url)) return denied("outside-local-work")
        return try {
            val uri = URI(url)
            val path = uri.path.removePrefix("/$id/")
            if ('\\' in path || '\u0000' in path) return denied("invalid-path")
            val file = WebPaths.resolve(folder, path)
            if (!file.isFile || file.name == ".wallforge-title") return denied("missing-local-file")
            val mime = mime(file.extension)
            val isHtml = file.extension.equals("html", true) || file.extension.equals("htm", true)
            val html = if (document && isHtml) {
                if (file.length() > 8L shl 20) return denied("entry-too-large")
                inject(readHtml(file)).toByteArray(Charsets.UTF_8)
            } else null
            val size = html?.size?.toLong() ?: file.length()
            val selection = if (range == null) null else parseRange(range, size)
                ?: return denied("invalid-range", 416).copy(
                    headers = mapOf("Content-Range" to "bytes */$size", "Accept-Ranges" to "bytes", "Content-Length" to "0"),
                )
            val start = selection?.first ?: 0L
            val length = selection?.let { it.last - it.first + 1 } ?: size
            val stream = if (head) ByteArrayInputStream(ByteArray(0))
                else if (html != null) ByteArrayInputStream(html, start.toInt(), length.toInt())
                else file.inputStream().apply { channel.position(start) }
            val responseHeaders = mapOf("Content-Length" to "$length", "Accept-Ranges" to "bytes") +
                if (selection == null) emptyMap() else mapOf("Content-Range" to "bytes ${selection.first}-${selection.last}/$size")
            WebAsset(mime, LimitedAssetStream(stream, length), if (selection == null) 200 else 206, responseHeaders,
                encoding = if (isHtml && !document) null else "UTF-8")
        } catch (_: Exception) { denied("invalid-local-resource") }
    }

    companion object {
        const val HOST = "appassets.wallforge.local"
        const val ORIGIN = "https://$HOST"
        val headers = mapOf(
            "Cache-Control" to "no-store",
            "X-Content-Type-Options" to "nosniff",
            "Referrer-Policy" to "no-referrer",
            "Content-Security-Policy" to "default-src 'self' data: blob:; script-src 'self' 'unsafe-inline' 'unsafe-eval' blob:; " +
                "style-src 'self' 'unsafe-inline' data: blob:; img-src 'self' data: blob:; media-src 'self' data: blob:; " +
                "connect-src 'self' data: blob:; frame-src 'none'; worker-src 'self' blob:; " +
                "object-src 'none'; base-uri 'self'; form-action 'none'",
        )
        fun denied(reason: String = "outside-local-work", status: Int = 403) =
            WebAsset("text/plain", ByteArrayInputStream(ByteArray(0)), status, mapOf("Content-Length" to "0"), reason)
        fun mime(extension: String) = when (extension.lowercase()) {
            "html", "htm" -> "text/html"; "js", "mjs", "cjs" -> "application/javascript"
            "css" -> "text/css"; "json" -> "application/json"; "svg" -> "image/svg+xml"
            "png" -> "image/png"; "jpg", "jpeg" -> "image/jpeg"; "gif" -> "image/gif"
            "webp" -> "image/webp"; "avif" -> "image/avif"; "ico" -> "image/x-icon"; "bmp" -> "image/bmp"
            "woff" -> "font/woff"; "woff2" -> "font/woff2"; "ttf" -> "font/ttf"; "otf" -> "font/otf"
            "wasm" -> "application/wasm"; "mp4", "m4v" -> "video/mp4"; "webm" -> "video/webm"
            "ogv" -> "video/ogg"; "mov" -> "video/quicktime"; "m4a" -> "audio/mp4"
            "opus" -> "audio/ogg"; "flac" -> "audio/flac"; "aac" -> "audio/aac"
            "mp3" -> "audio/mpeg"; "ogg", "oga" -> "audio/ogg"; "wav" -> "audio/wav"
            "vtt" -> "text/vtt"; "xml" -> "application/xml"
            "txt", "glsl", "frag", "vert" -> "text/plain"
            else -> "application/octet-stream"
        }

        private val markup = Regex(
            """<!--[\s\S]*?(?:-->|$)|<(script|style|textarea|title)\b(?:[^>"']|"[^"]*"|'[^']*')*>[\s\S]*?(?:</\1\s*>|$)|<(?:[^>"']|"[^"]*"|'[^']*')*>""",
            RegexOption.IGNORE_CASE,
        )
        private val charsetDeclaration =
            Regex("""\bcharset\s*=\s*["']?\s*([A-Za-z0-9._-]+)""", RegexOption.IGNORE_CASE)

        private fun tags(html: String) = markup.findAll(html).filter {
            !it.value.startsWith("<!--") && it.groups[1] == null
        }

        private fun declaredCharset(html: String): String? = tags(html)
            .filter { it.value.matches(Regex("""<meta\b[\s\S]*""", RegexOption.IGNORE_CASE)) }
            .mapNotNull { charsetDeclaration.find(it.value)?.groupValues?.get(1) }.firstOrNull()

        private fun readHtml(file: File): String {
            val bytes = file.readBytes()
            fun startsWith(vararg prefix: Int) =
                bytes.size >= prefix.size && prefix.indices.all { index ->
                    (bytes[index].toInt() and 0xff) == prefix[index]
                }
            val charset = when {
                startsWith(0xef, 0xbb, 0xbf) -> Charsets.UTF_8
                startsWith(0xff, 0xfe) -> Charsets.UTF_16LE
                startsWith(0xfe, 0xff) -> Charsets.UTF_16BE
                else -> {
                    val opening = bytes.take(256).indexOf('<'.code.toByte())
                    val inferred = when {
                        opening >= 0 && opening % 2 == 0 &&
                            opening + 1 < bytes.size && bytes[opening + 1] == 0.toByte() ->
                            Charsets.UTF_16LE
                        opening > 0 && opening % 2 == 1 && bytes[opening - 1] == 0.toByte() -> Charsets.UTF_16BE
                        else -> null
                    }
                    if (inferred != null) return bytes.toString(inferred)
                    val probe = bytes.copyOfRange(0, minOf(bytes.size, 8192)).toString(Charsets.ISO_8859_1)
                    val name = declaredCharset(probe)
                    runCatching { Charset.forName(name ?: "UTF-8") }.getOrDefault(Charsets.UTF_8)
                }
            }
            return bytes.toString(charset).removePrefix("\uFEFF")
        }

        fun inject(html: String): String {
            val tags = tags(html).toList()
            val viewport = Regex(
                """<meta\b[^>]*\bname\s*=\s*(?:"viewport"|'viewport'|viewport(?=\s|/?>))""",
                RegexOption.IGNORE_CASE,
            ).let { viewportTag -> tags.any { viewportTag.containsMatchIn(it.value) } }
            val script = (if (viewport) "" else
                """<meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">""") +
                "<script>${""}</script>"
            var normalized = html
            for (tag in tags.asReversed()) {
                if (!tag.value.startsWith("<meta", ignoreCase = true)) continue
                val declaration = charsetDeclaration.find(tag.value) ?: continue
                val range = declaration.groups[1]!!.range
                val replacement = tag.value.replaceRange(range, "UTF-8")
                normalized = normalized.replaceRange(tag.range, replacement)
            }
            val normalizedTags = tags(normalized).toList()
            val head = normalizedTags.firstOrNull { it.value.matches(Regex("<head(?:\\s[^>]*)?>", RegexOption.IGNORE_CASE)) }
            val firstScript = markup.findAll(normalized).firstOrNull {
                it.groups[1]?.value.equals("script", ignoreCase = true)
            }
            if (head != null && (firstScript == null || head.range.first < firstScript.range.first)) {
                return normalized.substring(0, head.range.last + 1) + script +
                    normalized.substring(head.range.last + 1)
            }
            val htmlTag = normalizedTags.firstOrNull { it.value.matches(Regex("<html(?:\\s[^>]*)?>", RegexOption.IGNORE_CASE)) }
            if (htmlTag != null && (firstScript == null || htmlTag.range.first < firstScript.range.first)) {
                val insert = htmlTag.range.last + 1
                return normalized.substring(0, insert) + "<head>$script</head>" + normalized.substring(insert)
            }
            val doctype = normalizedTags.firstOrNull { it.value.startsWith("<!doctype", ignoreCase = true) }
            val insert = doctype?.takeIf { firstScript == null || it.range.first < firstScript.range.first }
                ?.range?.last?.plus(1) ?: 0
            return normalized.substring(0, insert) + "<head>$script</head>" + normalized.substring(insert)
        }

        private fun parseRange(value: String, size: Long): LongRange? {
            val match = Regex("""bytes=(\d*)-(\d*)""", RegexOption.IGNORE_CASE).matchEntire(value.trim()) ?: return null
            if (size <= 0) return null
            val (first, last) = match.destructured
            if (first.isEmpty()) {
                val suffix = last.toLongOrNull()?.takeIf { it > 0 } ?: return null
                return (size - minOf(suffix, size))..(size - 1)
            }
            val start = first.toLongOrNull()?.takeIf { it in 0 until size } ?: return null
            val end = if (last.isEmpty()) size - 1 else last.toLongOrNull() ?: return null
            if (end < start) return null
            return start..minOf(end, size - 1)
        }
    }
}

private class LimitedAssetStream(stream: InputStream, private var remaining: Long) : FilterInputStream(stream) {
    override fun read(): Int {
        if (remaining == 0L) return -1
        return super.read().also { if (it >= 0) remaining-- }
    }
    override fun read(bytes: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (remaining == 0L) return -1
        return `in`.read(bytes, offset, minOf(length.toLong(), remaining).toInt()).also { if (it > 0) remaining -= it }
    }
    override fun skip(count: Long) = `in`.skip(minOf(count.coerceAtLeast(0), remaining)).also { remaining -= it }
    override fun available() = minOf(super.available().toLong(), remaining).toInt()
}
