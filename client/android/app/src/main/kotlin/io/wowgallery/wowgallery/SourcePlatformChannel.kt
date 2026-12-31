package io.wowgallery.wowgallery

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Point
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.os.Build
import android.webkit.CookieManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.wowgallery.wowgallery.steam.SteamWorkshopChannel
import java.io.File
import java.util.concurrent.Executors

/** Only persisted, user-selected document trees are accessible to source plugins. */
class SourcePlatformChannel(private val activity: MainActivity) {
    private var pendingTree: MethodChannel.Result? = null
    private val io = Executors.newSingleThreadExecutor()
    internal val hostUpdates = HostUpdateChannel(activity, io)
    private val imageSearchPicker = ImageSearchPicker(activity, io)
    private val savedDownloads = SavedDownloadFiles(activity, io)
    private val compute = SourceComputeClient(activity)
    private val steamWorkshop by lazy { SteamWorkshopChannel(activity.applicationContext) }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "chooseImageSearchInput" -> imageSearchPicker.choose(call.argument<String>("requestId") ?: "", result)
            "cancelImageSearchInput" -> { imageSearchPicker.cancel(call.argument<String>("requestId") ?: ""); result.success(null) }
            "prepareSavedDownloadOpen", "openSavedDownload", "stageSavedDownload",
            "stageSavedDownloadForViewer", "releaseSavedDownload",
            "thumbnailSavedDownload", "deleteOwnedSavedMedia" -> savedDownloads.handle(call, result)
            "getApplicationId" -> result.success(activity.packageName)
            "computeWasm" -> compute.run(call, result)
            "cancelComputeWasm" -> { compute.cancel(call.argument<String>("id") ?: ""); result.success(null) }
            "steamWorkshop" -> steamWorkshop.handle(call, result)
            "setUiLocale" -> {
                val locale=call.argument<String>("locale")
                require(locale == "en" || locale == "zh-Hans")
                HostNativeStrings.uiLocale=locale
                DownloadForegroundService.refresh(activity)
                result.success(null)
            }
            "clearClipboardFile" -> {
                try { result.success(ImageClipboard.clearOwned(activity, call.argument<String>("path") ?: "")) }
                catch (error: Exception) { result.error("cache_clear", "Cannot clear clipboard cache", null) }
            }
            "accessibleSavedMedia" -> io.execute {
                val readable = mutableListOf<String>()
                for (value in (call.argument<List<String>>("uris") ?: emptyList()).distinct()) {
                    try {
                        val uri = Uri.parse(value)
                        require(uri.scheme == "content" && uri.authority == "media")
                        activity.contentResolver.openFileDescriptor(uri, "r")?.use { readable.add(value) }
                    } catch (_: Exception) { /* Missing files and revoked access carry no saved badge. */ }
                }
                activity.runOnUiThread { result.success(readable) }
            }
            "savedMediaStates" -> io.execute {
                val states = mutableMapOf<String, String>()
                for (value in (call.argument<List<String>>("uris") ?: emptyList()).distinct()) {
                    states[value] = try {
                        val uri = Uri.parse(value)
                        require(uri.scheme == "content" && uri.authority == "media")
                        activity.contentResolver.openFileDescriptor(uri, "r")?.use { "available" }
                            ?: "unavailable"
                    // MediaProvider also uses FileNotFoundException for
                    // unavailable volumes and access failures. It is not
                    // positive proof of deletion; require explicit resave.
                    } catch (_: Exception) { "unavailable" }
                }
                activity.runOnUiThread { result.success(states) }
            }
            "statReferencedMedia" -> io.execute {
                val stats = ReferencedMediaStats.measure(call.argument<List<String>>("uris") ?: emptyList()) { value ->
                    val uri = Uri.parse(value)
                    when (uri.scheme) {
                        "file" -> {
                            val file = java.io.File(uri.path ?: throw SecurityException())
                            if (!file.isFile) null else file.length()
                        }
                        "content" -> activity.contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                            if (!cursor.moveToFirst() || cursor.isNull(0)) null else cursor.getLong(0)
                        }
                        else -> throw SecurityException()
                    }
                }
                activity.runOnUiThread { result.success(stats) }
            }
            "statSavedMedia" -> io.execute {
                var bytes = 0L; var unknown = 0; var files = 0
                val knownIds = mutableSetOf<String>()
                val uris = call.argument<List<String>>("uris") ?: emptyList()
                // Ownership survives clearing download records and moving files.
                if (Build.VERSION.SDK_INT >= 29) try {
                    activity.contentResolver.query(MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY),
                        arrayOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.SIZE),
                        "${MediaStore.MediaColumns.OWNER_PACKAGE_NAME} = ? AND ${MediaStore.MediaColumns.IS_PENDING} = 0",
                        arrayOf(activity.packageName), null)?.use { cursor ->
                        while (cursor.moveToNext()) {
                            knownIds.add(cursor.getLong(0).toString()); files++
                            if (cursor.isNull(1) || cursor.getLong(1) < 0) unknown++ else bytes += cursor.getLong(1)
                        }
                    } ?: throw SecurityException()
                } catch (error: Exception) { unknown++ }
                for (value in uris.distinct()) {
                    try {
                        val uri = Uri.parse(value)
                        require(uri.scheme == "content" && uri.authority == "media")
                        if (knownIds.contains(uri.lastPathSegment)) continue
                        files++
                        activity.contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                            if (!cursor.moveToFirst() || cursor.isNull(0) || cursor.getLong(0) < 0) throw IllegalStateException()
                            bytes += cursor.getLong(0)
                        } ?: throw SecurityException()
                    } catch (error: Exception) { unknown++ }
                }
                activity.runOnUiThread { result.success(mapOf("bytes" to bytes, "unknown" to unknown, "files" to files)) }
            }
            "validateText" -> {
                try { result.success(SourceTextValidation.validate(call.argument<String>("text") ?: "")) }
                catch (error: IllegalArgumentException) { result.error("text_limit", "Text exceeds validation resource limit", null) }
            }
            "chooseDirectory" -> {
                if (pendingTree != null) { result.error("busy", "Directory picker is already open", null); return }
                pendingTree = result
                activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                }, REQUEST_TREE)
            }
            "copyImage" -> io.execute {
                try {
                    val file = ImageClipboard.prepare(activity, call.argument<String>("path") ?: "")
                    activity.runOnUiThread {
                        try { ImageClipboard.publish(activity, file); result.success(null) }
                        catch (error: Exception) { result.error("clipboard", "Cannot copy image", null) }
                    }
                } catch (error: Exception) {
                    activity.runOnUiThread { result.error("clipboard", "Unsupported image or image exceeds 32 MiB", null) }
                }
            }
            "readLoginCookies" -> {
                // Invoked by the host login screen; this operation is not bridged to scripts.
                val url = LoginCookieOrigin.parse(call.argument<String>("url"))
                if (url == null) { result.error("domain", "Unsupported login domain", null); return }
                result.success(CookieManager.getInstance().getCookie(url) ?: "")
            }
            "listDocuments", "cacheDocument", "documentInfo", "documentThumbnail" -> io.execute {
                try {
                    val root = Uri.parse(call.argument<String>("root") ?: throw SecurityException())
                    val target = Uri.parse(call.argument<String>("uri") ?: root.toString())
                    checkAccess(root, target)
                    val value = when (call.method) {
                        "listDocuments" -> list(root, target, call)
                        "documentInfo" -> info(root, target)
                        "documentThumbnail" -> thumbnail(root, target, call.argument<String>("cachePath"))
                        else -> cache(root, target, call.argument<String>("cachePath"))
                    }
                    activity.runOnUiThread { result.success(value) }
                } catch (error: Exception) {
                    activity.runOnUiThread { result.error("document_permission", "Document unavailable or authorization expired", null) }
                }
            }
            else -> result.notImplemented()
        }
    }

    fun onActivityResult(request: Int, status: Int, data: Intent?): Boolean {
        if (imageSearchPicker.onActivityResult(request, status, data)) return true
        if (request != REQUEST_TREE) return false
        val reply = pendingTree; pendingTree = null
        val uri = data?.data
        if (status != Activity.RESULT_OK || uri == null) { reply?.success(null); return true }
        try {
            activity.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            reply?.success(uri.toString())
        } catch (error: Exception) { reply?.error("document_permission", "Cannot retain directory authorization", null) }
        return true
    }

    private fun documentId(root: Uri, target: Uri): String =
        if (root == target) DocumentsContract.getTreeDocumentId(root) else DocumentsContract.getDocumentId(target)

    private fun checkAccess(root: Uri, target: Uri) {
        DocumentAccess.check(activity, root, target)
    }

    private fun list(root: Uri, target: Uri, call: MethodCall): Map<String, Any?> {
        val uri = DocumentsContract.buildChildDocumentsUriUsingTree(root, documentId(root,target))
        val collections = mutableListOf<Map<String, Any?>>()
        val images = mutableListOf<Map<String, Any?>>()
        val query = call.argument<String>("query")?.lowercase() ?: ""
        val columns = arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE)
        activity.contentResolver.query(uri, columns, null, null, null)?.use { cursor ->
            while (cursor.moveToNext()) {
                val id = DocumentsContract.buildDocumentUriUsingTree(root, cursor.getString(0)).toString()
                val name = cursor.getString(1) ?: HostNativeStrings.text("图片", "Image")
                val mime = cursor.getString(2) ?: "application/octet-stream"
                if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                    collections.add(mapOf("id" to id, "name" to name))
                } else if (readableDocument(name, mime) && name.lowercase().contains(query)) {
                    images.add(mapOf("id" to id, "title" to name, "assets" to listOf(mapOf(
                        "id" to id, "fileName" to name, "mimeType" to mime, "previewUrl" to id, "originalUrl" to id))))
                }
            }
        } ?: throw SecurityException()
        val offset = (call.argument<Number>("offset")?.toInt() ?: 0).coerceAtLeast(0)
        val sort = call.argument<String>("sort") ?: "name"
        val ordered = images.sortedWith { a, b -> DirectoryFileOrder.compare(
            a["title"].toString(), a["id"].toString(), b["title"].toString(), b["id"].toString(), sort) }
        return mapOf("collections" to collections, "items" to ordered.drop(offset).take(60),
            "cursor" to if (offset + 60 < ordered.size) mapOf("offset" to offset + 60) else null)
    }

    private fun cache(root: Uri, target: Uri, cachePath: String?): String {
        val doc = DocumentsContract.buildDocumentUriUsingTree(root, documentId(root,target))
        val file = if (cachePath == null) File.createTempFile("source-document-", ".image", activity.cacheDir)
            else File(cachePath).canonicalFile.also {
                require(it.parentFile == activity.cacheDir.canonicalFile && it.name.matches(Regex("source-[0-9]+")))
                require(!it.exists())
            }
        try {
            activity.contentResolver.openInputStream(doc)?.use { input ->
                file.outputStream().use { output ->
                    val buffer = ByteArray(65536); var total = 0L
                    while (true) {
                        val count = input.read(buffer); if (count < 0) break
                        total += count; if (total > 160L * 1024 * 1024) throw IllegalArgumentException("Image too large")
                        output.write(buffer,0,count)
                    }
                }
            } ?: throw SecurityException()
            return file.absolutePath
        } catch (error: Exception) { file.delete(); throw error }
    }
    private fun thumbnail(root: Uri, target: Uri, cachePath: String?): String {
        val doc = DocumentsContract.buildDocumentUriUsingTree(root, documentId(root, target))
        val file = if (cachePath == null) File.createTempFile("source-document-", ".jpg", activity.cacheDir)
            else File(cachePath).canonicalFile.also {
                require(it.parentFile == activity.cacheDir.canonicalFile && it.name.matches(Regex("source-[0-9]+")))
                require(!it.exists())
            }
        var bitmap: Bitmap? = null
        try {
            bitmap = try {
                DocumentsContract.getDocumentThumbnail(activity.contentResolver, doc, Point(600, 600), null)
            } catch (_: Exception) {
                null
            }
            if (bitmap == null) {
                val retriever = MediaMetadataRetriever()
                try {
                    retriever.setDataSource(activity, doc)
                    bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                        retriever.getScaledFrameAtTime(-1L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 600, 600)
                    } else {
                        retriever.getFrameAtTime(-1L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    }
                } finally {
                    try { retriever.release() } catch (_: Exception) {}
                }
            }
            val rendered = bitmap ?: throw IllegalStateException("Thumbnail unavailable")
            file.outputStream().use { output ->
                if (!rendered.compress(Bitmap.CompressFormat.JPEG, 82, output)) {
                    throw IllegalStateException("Thumbnail encode failed")
                }
            }
            return file.absolutePath
        } catch (error: Exception) {
            file.delete()
            throw error
        } finally {
            bitmap?.recycle()
        }
    }

    private fun info(root: Uri, target: Uri): Map<String, Any?> {
        val doc = DocumentsContract.buildDocumentUriUsingTree(root, documentId(root, target))
        val columns = arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE)
        activity.contentResolver.query(doc, columns, null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val name = cursor.getString(0) ?: HostNativeStrings.text("图片", "Image")
                val mime = cursor.getString(1) ?: "application/octet-stream"
                if (!readableDocument(name, mime)) throw SecurityException()
                return mapOf("id" to target.toString(), "title" to name, "assets" to listOf(mapOf(
                    "id" to target.toString(), "fileName" to name, "mimeType" to mime,
                    "previewUrl" to target.toString(), "originalUrl" to target.toString())))
            }
        }
        throw SecurityException()
    }
    fun close() { steamWorkshop.close(); imageSearchPicker.close(); io.shutdown(); pendingTree?.error("closed","Activity closed",null); pendingTree = null }
    private fun readableDocument(name: String, mime: String): Boolean = (mime.startsWith("image/") || mime == "video/mp4" || mime == "video/webm" || mime == "video/x-matroska") ||
        name.matches(Regex("(?i).*\\.(jpe?g|png|gif|webp|bmp|heic|heif|avif|mp4|webm|mkv)$"))
    companion object { const val REQUEST_TREE = 4103 }
}
