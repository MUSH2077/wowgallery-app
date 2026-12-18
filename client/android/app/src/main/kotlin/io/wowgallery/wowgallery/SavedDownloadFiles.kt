package io.wowgallery.wowgallery

import android.Manifest
import android.content.pm.PackageManager
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.provider.MediaStore
import android.util.Size
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.ByteArrayOutputStream
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.ConcurrentHashMap

/** Legacy public files can lose their owner across device or MediaStore restores. */
internal fun matchesLegacySavedThumbnail(
    displayName: String?,
    mime: String?,
    relativePath: String?,
    expectedName: String?,
    expectedMime: String?,
): Boolean {
    val root = when {
        mime?.startsWith("image/") == true -> "Pictures/WowGallery"
        mime?.startsWith("video/") == true -> "Movies/WowGallery"
        else -> return false
    }
    if (displayName == null || expectedName == null || displayName != expectedName ||
        displayName.indexOfAny(charArrayOf('/', '\\')) >= 0 || mime != expectedMime) return false
    val path = relativePath?.trimEnd('/') ?: return false
    return path == root || (path.startsWith("$root/") &&
        Regex("[A-Za-z0-9_-]+").matches(path.substring(root.length + 1)) &&
        !path.equals("$root/Pending", ignoreCase = true))
}

/** Host file actions only; never registered in the source-script bridge. */
class SavedDownloadFiles(private val activity: MainActivity, private val io: ExecutorService) {
    private val staged = mutableMapOf<String, File>()
    private data class Prepared(val uri: Uri, val mime: String, val expires: Long)
    private val prepared = ConcurrentHashMap<String, Prepared>()
    private val stagingIo by lazy { SavedDownloadStagingIo(activity.cacheDir, activity.packageName) }

    private fun mediaUri(value: String?): Uri {
        val uri = Uri.parse(value ?: throw SecurityException())
        require(Build.VERSION.SDK_INT >= 29 && uri.scheme == "content" && uri.authority == "media" &&
            uri.query == null && uri.fragment == null &&
            Regex("^/(external|external_primary)/(images/media|video/media|downloads)/[0-9]+$").matches(uri.path ?: ""))
        return uri
    }

    private fun checked(value: String?): Pair<Uri, String> {
        val uri = mediaUri(value)
        val resolver = activity.contentResolver
        resolver.query(uri, arrayOf(MediaStore.MediaColumns.OWNER_PACKAGE_NAME, MediaStore.MediaColumns.IS_PENDING), null, null, null)?.use { cursor ->
            if (!cursor.moveToFirst() || cursor.getString(0) != activity.packageName || cursor.getInt(1) != 0) throw SecurityException()
        } ?: throw SecurityException()
        resolver.openFileDescriptor(uri, "r")?.use { } ?: throw SecurityException()
        return uri to (resolver.getType(uri) ?: "application/octet-stream")
    }

    private class ThumbnailAccessRequired : Exception()

    private fun fullMediaReadPermission(mime: String?): Boolean {
        val permission = if (Build.VERSION.SDK_INT >= 33) {
            if (mime?.startsWith("video/") == true) Manifest.permission.READ_MEDIA_VIDEO
            else Manifest.permission.READ_MEDIA_IMAGES
        } else Manifest.permission.READ_EXTERNAL_STORAGE
        return activity.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
    }

    private fun thumbnail(call: MethodCall): ByteArray {
        val uri = mediaUri(call.argument<String>("uri"))
        val expectedName = call.argument<String>("displayName")
        val expectedMime = call.argument<String>("mimeType")
        val resolver = activity.contentResolver
        val row = try {
            resolver.query(uri, arrayOf(
                MediaStore.MediaColumns.OWNER_PACKAGE_NAME, MediaStore.MediaColumns.IS_PENDING,
                MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.MIME_TYPE,
                MediaStore.MediaColumns.RELATIVE_PATH,
            ), null, null, null)?.use { cursor ->
                if (!cursor.moveToFirst()) null else {
                    val owner = cursor.getString(0)
                    val mime = cursor.getString(3)
                    require(cursor.getInt(1) == 0 && mime != null &&
                        (mime.startsWith("image/") || mime.startsWith("video/")))
                    require(owner == activity.packageName || (owner == null &&
                        matchesLegacySavedThumbnail(cursor.getString(2), mime, cursor.getString(4),
                            expectedName, expectedMime)))
                    mime
                }
            }
        } catch (_: SecurityException) {
            if (expectedMime != null && !fullMediaReadPermission(expectedMime)) throw ThumbnailAccessRequired()
            throw SecurityException()
        }
        if (row == null) {
            if (expectedMime != null && !fullMediaReadPermission(expectedMime)) throw ThumbnailAccessRequired()
            throw SecurityException()
        }
        // Ownerless rows must still be readable through the current system grant.
        resolver.openFileDescriptor(uri, "r")?.use { } ?: throw SecurityException()
        val bitmap = resolver.loadThumbnail(uri, Size(256, 256), null)
        return try {
            ByteArrayOutputStream().use {
                check(bitmap.compress(Bitmap.CompressFormat.JPEG, 78, it))
                it.toByteArray()
            }
        } finally {
            bitmap.recycle()
        }
    }

    private fun deleteOwned(call: MethodCall): Map<String, List<String>> {
        val uris = call.argument<List<String>>("uris") ?: emptyList()
        val deleted = mutableListOf<String>()
        val skipped = mutableListOf<String>()
        val failed = mutableListOf<String>()
        val resolver = activity.contentResolver
        for (raw in uris.distinct()) {
            try {
                val uri = mediaUri(raw)
                val owned = resolver.query(
                    uri,
                    arrayOf(MediaStore.MediaColumns.OWNER_PACKAGE_NAME, MediaStore.MediaColumns.IS_PENDING),
                    null,
                    null,
                    null,
                )?.use { cursor ->
                    cursor.moveToFirst() &&
                        cursor.getString(0) == activity.packageName &&
                        cursor.getInt(1) == 0
                } ?: false
                if (!owned) {
                    skipped.add(raw)
                    continue
                }
                val count = resolver.delete(uri, null, null)
                if (count > 0) deleted.add(raw) else failed.add(raw)
            } catch (_: Exception) {
                failed.add(raw)
            }
        }
        return mapOf("deleted" to deleted, "skipped" to skipped, "failed" to failed)
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "openSavedDownload") {
            // Flutter rechecks the route/record after asynchronous preparation.
            // Commit immediately on the platform thread, with no queued I/O.
            val target = prepared.remove(call.argument<String>("token"))
            if (target == null || target.expires < SystemClock.elapsedRealtime() || activity.isFinishing ||
                activity.isDestroyed || !activity.hasWindowFocus()) {
                result.error("saved_file_inactive", "File action is no longer active", null); return
            }
            try {
                activity.startActivity(Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(target.uri, target.mime)
                    clipData = ClipData.newRawUri("Saved download", target.uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                })
                result.success(null)
            } catch (_: ActivityNotFoundException) { result.error("saved_file_no_receiver", "No file receiver", null) }
            catch (_: Exception) { result.error("saved_file_unavailable", "Saved file unavailable", null) }
            return
        }
        io.execute {
            try {
                if (call.method == "releaseSavedDownload") {
                    prepared.remove(call.argument<String>("token"))
                    staged.remove(call.argument<String>("token"))?.let { stagingIo.discard(it) }
                    activity.runOnUiThread { result.success(null) }; return@execute
                }
                if (call.method == "thumbnailSavedDownload") {
                    val bytes = thumbnail(call)
                    activity.runOnUiThread { result.success(bytes) }
                    return@execute
                }
                if (call.method == "deleteOwnedSavedMedia") {
                    val report = deleteOwned(call)
                    activity.runOnUiThread { result.success(report) }
                    return@execute
                }
                if (call.method == "stageSavedDownloadForViewer") {
                    val uri = mediaUri(call.argument<String>("uri"))
                    val resolver = activity.contentResolver
                    val mime = resolver.getType(uri) ?: "application/octet-stream"
                    val token = UUID.randomUUID().toString()
                    val file = stagingIo.copy(token, staged.values) {
                        resolver.openInputStream(uri)
                    }
                    try {
                        val name = resolver.query(uri, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                            if (cursor.moveToFirst()) cursor.getString(0) else null
                        }?.substringAfterLast('/')?.substringAfterLast('\\')?.replace(Regex("[\\p{Cntrl}]"), "_")?.take(180)?.takeIf { it.isNotBlank() && it != "." && it != ".." } ?: "media"
                        staged[token] = file
                        activity.runOnUiThread { result.success(mapOf("token" to token, "path" to file.path, "mime" to mime, "name" to name)) }
                    } catch (error: Exception) { stagingIo.discard(file); throw error }
                    return@execute
                }
                val (uri, mime) = checked(call.argument<String>("uri"))
                if (call.method == "prepareSavedDownloadOpen") {
                    prepared.entries.removeIf { it.value.expires < SystemClock.elapsedRealtime() }
                    val token = UUID.randomUUID().toString()
                    prepared[token] = Prepared(uri, mime, SystemClock.elapsedRealtime() + 30_000)
                    activity.runOnUiThread { result.success(token) }
                } else {
                    val send = Intent(Intent.ACTION_SEND).apply { type = mime }
                    if (activity.packageManager.queryIntentActivities(send, 0).isEmpty()) {
                        activity.runOnUiThread { result.error("saved_file_no_receiver", "No file receiver", null) }; return@execute
                    }
                    val token = UUID.randomUUID().toString()
                    val file = stagingIo.copy(token, staged.values) {
                        activity.contentResolver.openInputStream(uri)
                    }
                    try {
                        val name = activity.contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                            if (cursor.moveToFirst()) cursor.getString(0) else null
                        }?.substringAfterLast('/')?.substringAfterLast('\\')?.replace(Regex("[\\p{Cntrl}]"), "_")?.take(180)?.takeIf { it.isNotBlank() && it != "." && it != ".." } ?: "download"
                        staged[token] = file
                        activity.runOnUiThread { result.success(mapOf("token" to token, "path" to file.path, "mime" to mime, "name" to name)) }
                    } catch (error: Exception) { stagingIo.discard(file); throw error }
                }
            } catch (_: ThumbnailAccessRequired) {
                activity.runOnUiThread { result.error("saved_thumbnail_access", "Media access required", null) }
            } catch (_: Exception) {
                activity.runOnUiThread { result.error("saved_file_unavailable", "Saved file unavailable or access revoked", null) }
            }
        }
    }
}
