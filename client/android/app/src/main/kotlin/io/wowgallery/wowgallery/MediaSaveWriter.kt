package io.wowgallery.wowgallery

import android.app.Activity
import android.content.ContentValues
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.system.Os
import android.system.OsConstants
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** Pending MediaStore entries are removed on cancellation or failed copying. */
class MediaSaveWriter(private val activity: Activity) {
    private class Save { val cancelled = AtomicBoolean(false); @Volatile var uri: Uri? = null }
    private val jobs = ConcurrentHashMap<String, Save>()
    private val writer = Executors.newSingleThreadExecutor()
    private val publications = ConcurrentHashMap<String, VideoPublicationCopyCancellation>()
    private val publicationRoot get() = File(activity.filesDir.canonicalFile, "video-save")
    private val publication by lazy {
        VideoPublication(VideoPublicationJournal(File(activity.filesDir.canonicalFile, "video-publication-receipts")) { directory ->
            val descriptor = Os.open(directory.path, OsConstants.O_RDONLY, 0)
            try { Os.fsync(descriptor) } finally { Os.close(descriptor) }
        }, VideoPublicationMediaStore(activity.applicationContext), publicationRoot, activity.packageName)
    }
    fun cancel(id: String) {
        jobs[id]?.let { it.cancelled.set(true); it.uri?.let { uri -> activity.contentResolver.delete(uri, null, null) } }
    }
    fun finish(id: String) { jobs.remove(id) }
    fun close() { jobs.keys.forEach(::cancel); publications.values.forEach { it.cancelled.set(true) }; writer.shutdownNow() }

    /** Host-only durable video protocol; legacy saveMedia/image limits are unchanged. */
    fun videoPublication(method: String, arguments: Map<*, *>?, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 29) { result.error("unsupported_android", "MediaStore requires Android 10", null); return }
        if (method == "videoPublicationRoot") {
            try {
                require(arguments == null)
                val root = publicationRoot
                check(root.mkdirs() || root.isDirectory)
                require(root.absoluteFile == root.canonicalFile)
                result.success(root.path)
            } catch (_: Exception) { result.error("publication_root", "Video staging unavailable", null) }
            return
        }
        try {
            val args = arguments ?: throw IllegalArgumentException()
            val id = VideoPublicationIdentity(args["executionId"] as String, args["bindingSha256"] as String)
            val request = if (method in setOf("prepareVideoPublication", "readExactVideoPublication", "cancelExactVideoPublication")) {
                require(args.keys == setOf("executionId", "bindingSha256", "path", "displayName", "mimeType", "sourceFolder", "expectedBytes", "sha256"))
                require(args["expectedBytes"] is Int || args["expectedBytes"] is Long)
                VideoPublicationRequest(id, args["path"] as String, args["displayName"] as String,
                    args["mimeType"] as String, args["sourceFolder"] as String?, (args["expectedBytes"] as Number).toLong(), args["sha256"] as String)
            } else {
                require(args.keys == (if (method == "ackVideoPublication") setOf("executionId", "bindingSha256", "uri") else setOf("executionId", "bindingSha256")))
                null
            }
            val ackUri = if (method == "ackVideoPublication") (args["uri"] as String).also { require(VideoPublicationJournal.validUri(it)) } else null
            if (method == "cancelVideoPublication") publications[id.executionId]?.takeIf { it.binding == id.bindingSha256 }?.cancelled?.set(true)
            if (method == "cancelExactVideoPublication") {
                val active = publications[id.executionId]
                if (active != null && !active.cancelExact(request ?: error("Missing request"))) {
                    result.success(VideoPublicationReceipt(id, "unknown", reason = "request_changed").toMap()); return
                }
            }
            val job = if (method == "prepareVideoPublication") VideoPublicationCopyCancellation(request ?: error("Missing request")) else null
            if (job != null && publications.putIfAbsent(id.executionId, job) != null) {
                result.success(VideoPublicationReceipt(id, "unknown", reason = "execution_busy").toMap()); return
            }
            writer.execute {
                val receipt = try {
                    when (method) {
                        "prepareVideoPublication" -> publication.prepare(request ?: error("Missing request")) {
                            check(job != null && !job.cancelled.get() && !Thread.currentThread().isInterrupted)
                        }
                        "readVideoPublication" -> publication.readback(id)
                        "readExactVideoPublication" -> publication.readbackExact(request ?: error("Missing request"))
                        "publishVideoPublication" -> publication.publish(id)
                        "ackVideoPublication" -> publication.acknowledge(id, ackUri ?: error("Missing URI"))
                        "cancelVideoPublication" -> publication.cancel(id)
                        "cancelExactVideoPublication" -> publication.cancelExact(request ?: error("Missing request"))
                        else -> VideoPublicationReceipt(id, "unknown", reason = "invalid_request")
                    }
                } catch (_: Exception) { VideoPublicationReceipt(id, "unknown", reason = "native_unresolved") }
                finally { if (job != null) publications.remove(id.executionId, job) }
                activity.runOnUiThread { result.success(receipt.toMap()) }
            }
        } catch (_: Exception) { result.error("invalid_publication", "Invalid video publication request", null) }
    }
    fun save(arguments: Map<*, *>?, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 29) { result.error("unsupported_android", "MediaStore requires Android 10", null); return }
        val path = arguments?.get("path") as? String
        val name = arguments?.get("displayName") as? String
        val mime = arguments?.get("mimeType") as? String ?: "application/octet-stream"
        val id = arguments?.get("id") as? String ?: UUID.randomUUID().toString()
        if (path.isNullOrBlank() || name.isNullOrBlank() || !File(path).isFile) { result.error("invalid_media", "Media file or name is missing", null); return }
        val save = Save()
        if (jobs.putIfAbsent(id, save) != null) { result.error("save_busy", "Media save already running", null); return }
        val source = (arguments?.get("sourceFolder") as? String)?.replace(Regex("[^A-Za-z0-9_-]"), "_")?.takeIf { it.isNotBlank() }
        writer.execute {
            val resolver = activity.contentResolver
            var uri: Uri? = null
            try {
                val collection = when {
                    mime.startsWith("image/") -> MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                    mime == "video/mp4" || mime == "video/webm" || mime == "video/x-matroska" -> MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                    else -> MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                }
                val root = when { mime.startsWith("image/") -> "Pictures/WowGallery"; mime.startsWith("video/") -> "Movies/WowGallery"; else -> "Download/WowGallery" }
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                    put(MediaStore.MediaColumns.MIME_TYPE, mime)
                    put(MediaStore.MediaColumns.RELATIVE_PATH, if (source == null) root else "$root/$source")
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
                check(!save.cancelled.get())
                uri = resolver.insert(collection, values) ?: error("Cannot create MediaStore entry")
                save.uri = uri
                val savedUri = uri
                resolver.openOutputStream(savedUri, "w")!!.use { output -> File(path).inputStream().use { input ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        check(!save.cancelled.get() && !Thread.currentThread().isInterrupted)
                        val count = input.read(buffer); if (count < 0) break
                        output.write(buffer, 0, count)
                    }
                } }
                check(!save.cancelled.get())
                values.clear(); values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                check(resolver.update(savedUri, values, null, null) == 1)
                activity.runOnUiThread {
                    if (save.cancelled.get()) { resolver.delete(savedUri, null, null); result.error("save_cancelled", "Media save cancelled", null) }
                    else { File(path).delete(); result.success(savedUri.toString()) }
                }
            } catch (error: Exception) {
                uri?.let { resolver.delete(it, null, null) }
                activity.runOnUiThread { result.error(if (save.cancelled.get()) "save_cancelled" else "media_store_failed", "Cannot save downloaded media", null) }
            }
        }
    }
}
