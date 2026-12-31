package io.wowgallery.wowgallery.wallpaper

import android.content.Context
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import androidx.core.content.FileProvider
import io.wowgallery.wowgallery.DocumentAccess
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.util.UUID

class WallpaperFileProvider : FileProvider()

internal data class WallpaperInput(val kind: String, val uri: Uri, val root: Uri?) {
    fun check(context: Context, video: Boolean): String {
        if (kind == "workshop_video") {
            require(video && uri.scheme == "file" && uri.query == null && uri.fragment == null)
            val rootDir = File(context.filesDir, "wowpaper-workshop/video").canonicalFile
            val target = File(requireNotNull(uri.path)).canonicalFile
            require(target.toPath().startsWith(rootDir.toPath()) && target.isFile)
            require(!java.nio.file.Files.isSymbolicLink(target.toPath()))
            val ext = target.extension.lowercase()
            return when (ext) {
                "mp4" -> "video/mp4"
                "webm" -> "video/webm"
                "mkv" -> "video/x-matroska"
                else -> throw SecurityException("Unsupported workshop video extension")
            }
        }
        val resolver = context.contentResolver
        require(uri.scheme == "content" && uri.query == null && uri.fragment == null)
        when (kind) {
            "photo", "saved" -> {
                val table = if (video) "video/media" else "images/media"
                val collection = if (kind == "saved") "(?:${table}|downloads)" else table
                require(uri.authority == "media" &&
                    Regex("^/(?:external(?:_primary)?|[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4})/$collection/[0-9]+$").matches(uri.path.orEmpty()))
                if (kind == "saved") {
                    require(Build.VERSION.SDK_INT >= 29)
                    // The record identifies the asset; MediaStore independently
                    // proves this app published the file and it is committed.
                    resolver.query(uri, arrayOf(MediaStore.MediaColumns.OWNER_PACKAGE_NAME,
                        MediaStore.MediaColumns.IS_PENDING), null, null, null)?.use {
                        require(it.moveToFirst() && it.getString(0) == context.packageName && it.getInt(1) == 0)
                    } ?: throw SecurityException()
                }
            }
            "document" -> {
                require(uri.authority == "com.android.externalstorage.documents")
                DocumentAccess.check(context, requireNotNull(root), uri)
            }
            else -> throw SecurityException()
        }
        val mime = resolver.getType(uri).orEmpty()
        require(mime.startsWith(if (video) "video/" else "image/"))
        return mime
    }
}

internal object WallpaperFiles {
    private const val imageLimit = 160L * 1024 * 1024
    private const val maxImagePixels = 64_000_000L
    private const val orphanAgeMillis = 24L * 60 * 60 * 1000
    private val imageName = Regex("[0-9a-f-]{36}\\.(?:tmp|jpg|png|heic|avif|bmp|webp)")

    fun imageDirectory(context: Context): File = File(context.cacheDir, "wowpaper-handoff")

    fun prepareImage(context: Context, input: WallpaperInput): File {
        input.check(context, video = false)
        return stageImage(context, input.uri)
    }

    /** The caller must establish an exact, local read grant first. */
    fun stageImage(context: Context, uri: Uri): File {
        val directory = imageDirectory(context).apply { mkdirs() }
        val ownedFiles = directory.listFiles().orEmpty().filter { it.name.matches(imageName) }
        ownedFiles.forEach {
            if (System.currentTimeMillis() - it.lastModified() > orphanAgeMillis) {
                it.delete()
            }
        }
        val remaining = 2 * imageLimit - ownedFiles.sumOf { it.length() }
        require(remaining > 0)
        val id = UUID.randomUUID().toString()
        val staging = File(directory, "$id.tmp")
        try {
            copy(context, uri, staging, minOf(imageLimit, remaining))
            // Read only the encoded bounds. The system picker performs the
            // crop and decode, and never receives unbounded image dimensions.
            val info = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(staging.path, info)
            require(info.outWidth > 0 && info.outHeight > 0 &&
                info.outWidth.toLong() * info.outHeight <= maxImagePixels)
            val extension = when (info.outMimeType) {
                "image/jpeg" -> "jpg"
                "image/png" -> "png"
                "image/heif", "image/heic" -> "heic"
                "image/avif" -> "avif"
                "image/bmp" -> "bmp"
                "image/webp" -> {
                    // The WebP extended header marks animation in bit 1.
                    // Keep a static asset separate from the video flow.
                    RandomAccessFile(staging, "r").use {
                        if (it.length() >= 21) {
                            it.seek(12)
                            if (it.readInt() == 0x56503858) {
                                it.skipBytes(4)
                                require(it.readUnsignedByte() and 2 == 0)
                            }
                        }
                    }
                    "webp"
                }
                else -> throw IllegalArgumentException("Unsupported static format")
            }
            return File(directory, "$id.$extension").also {
                if (!staging.renameTo(it)) throw IOException("Wallpaper staging failed")
            }
        } finally {
            staging.delete()
        }
    }

    fun copy(context: Context, uri: Uri, target: File, limit: Long) {
        val resolver = context.contentResolver
        resolver.openInputStream(uri)?.use { input ->
            target.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                var bytes = 0L
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    bytes += count
                    if (bytes > limit || Thread.currentThread().isInterrupted) throw IOException("Wallpaper staging interrupted or too large")
                    output.write(buffer, 0, count)
                }
                if (bytes == 0L) throw IOException("Empty wallpaper")
                output.fd.sync()
            }
        } ?: throw IOException("Wallpaper source unavailable")
    }
}
