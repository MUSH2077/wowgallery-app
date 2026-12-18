package io.wowgallery.wowgallery

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.BitmapFactory
import androidx.core.content.FileProvider
import java.io.File
import java.io.IOException
import java.util.UUID

/** Only the host viewer may copy an already resolved image; scripts get no clipboard API. */
object ImageClipboard {
    private val ownedName = Regex("[a-fA-F0-9-]{36}\\.(jpg|png|gif|webp|bmp|heic|avif)")
    private val preparing = mutableSetOf<String>()
    private var published: String? = null
    @Synchronized
    fun prepare(context: Context, path: String): File {
        val source = File(path).canonicalFile
        val cache = context.cacheDir.canonicalFile
        require(source.path.startsWith(cache.path + File.separator) && source.name.startsWith("source-"))
        require(source.isFile && source.length() in 1..(32L * 1024 * 1024))
        val info = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(source.path, info)
        require(info.outWidth > 0 && info.outHeight > 0)
        val extension = when (info.outMimeType) {
            "image/jpeg" -> "jpg"
            "image/png" -> "png"
            "image/gif" -> "gif"
            "image/webp" -> "webp"
            "image/bmp" -> "bmp"
            "image/heif", "image/heic" -> "heic"
            "image/avif" -> "avif"
            else -> throw IllegalArgumentException("Unsupported image")
        }
        val directory = File(cache, "clipboard").apply { mkdirs() }
        directory.listFiles()?.filter { it.isFile && it.name.matches(ownedName) }
            ?.sortedByDescending { it.lastModified() }?.drop(3)
            ?.forEach { clearOwned(context, it.path) }
        val target = File(directory, "${UUID.randomUUID()}.$extension")
        preparing.add(target.path)
        try { return source.copyTo(target) }
        catch (error: Exception) { preparing.remove(target.path); target.delete(); throw error }
    }

    @Synchronized
    fun publish(context: Context, file: File) {
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.clipboard", file)
        val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        try { clipboard.setPrimaryClip(ClipData.newUri(context.contentResolver, "WowGallery image", uri)); published = file.path }
        finally { preparing.remove(file.path) }
    }
    /** Preserve the current clipboard across process restarts and pending copies. */
    @Synchronized
    fun clearOwned(context: Context, path: String): Boolean {
        val file = File(path).canonicalFile
        require(file.parentFile == File(context.cacheDir, "clipboard").canonicalFile)
        require(file.name.matches(ownedName))
        val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = clipboard.primaryClip
        val current = if (clip != null && clip.itemCount > 0) clip.getItemAt(0).uri else null
        if (preparing.contains(file.path) || file.path == published ||
            current?.authority == "${context.packageName}.clipboard" && current.lastPathSegment == file.name) return false
        if (file.exists() && !file.delete()) throw IOException("Clipboard cache deletion failed")
        return true
    }
}
