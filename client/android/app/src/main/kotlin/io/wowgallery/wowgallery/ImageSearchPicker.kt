package io.wowgallery.wowgallery

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.InputStream
import java.util.UUID
import java.util.concurrent.ExecutorService

/** Host-only one-image choice. Original URIs and grants never reach scripts. */
class ImageSearchPicker(private val activity: MainActivity, private val io: ExecutorService) {
    private var pending: MethodChannel.Result? = null
    @Volatile private var activeId: String? = null
    @Volatile private var closed = false
    private var choosing = false
    private var copying = false
    private val copyLock = Any()
    private var input: InputStream? = null
    private var ownedFile: File? = null

    fun choose(id: String, reply: MethodChannel.Result) {
        if (closed || choosing || copying) { reply.error("busy", "An image picker is already open", null); return }
        if (!id.matches(Regex("[a-f0-9]{32}"))) { reply.error("image_input", "Invalid image choice", null); return }
        pending = reply; activeId = id; choosing = true
        try {
            activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "image/*"
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, false)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }, REQUEST)
        } catch (_: Exception) {
            choosing = false; activeId = null; pending = null
            reply.error("image_input", "Cannot open the image picker", null)
        }
    }

    fun cancel(id: String) {
        if (activeId != id) return
        activeId = null
        val reply = pending
        synchronized(copyLock) {
            try { input?.close() } catch (_: Exception) { }
            ownedFile?.delete()
        }
        // A copy still reading the URI owns the pending reply until its stream
        // and file have settled. Registry cleanup awaits that same reply.
        if (!copying) {
            pending = null
            reply?.error("cancelled", "Image choice cancelled", null)
        }
    }

    fun close() {
        closed = true
        activeId?.let { cancel(it) }
    }

    fun onActivityResult(request: Int, status: Int, data: Intent?): Boolean {
        if (request != REQUEST) return false
        choosing = false
        val reply = pending ?: return true
        val id = activeId ?: return true
        val uri = data?.data
        if (status != Activity.RESULT_OK || uri == null) {
            pending = null; activeId = null; reply.success(null); return true
        }
        if (uri.scheme != "content" || data.clipData != null && data.clipData!!.itemCount > 1) {
            pending = null; activeId = null
            reply.error("image_input", "Choose one readable image", null); return true
        }
        copying = true
        io.execute { copy(uri, id, reply) }
        return true
    }

    private fun copy(uri: Uri, id: String, reply: MethodChannel.Result) {
        var file: File? = null
        var delivered = false
        try {
            val mime = activity.contentResolver.getType(uri)
            require(mime != null && mime.startsWith("image/"))
            synchronized(copyLock) {
                check(!closed && activeId == id)
                val created = File(activity.cacheDir, "wowgallery-work-" + UUID.randomUUID().toString().replace("-", "") + ".image")
                check(created.createNewFile())
                file = created; ownedFile = created
            }
            val target = file!!
            val stream = activity.contentResolver.openInputStream(uri) ?: throw SecurityException()
            synchronized(copyLock) {
                if (closed || activeId != id) { stream.close(); throw SecurityException() }
                input = stream
            }
            var total = 0L
            stream.use { source ->
                target.outputStream().use { output ->
                    val buffer = ByteArray(65536)
                    while (true) {
                        check(!closed && activeId == id)
                        val read = source.read(buffer)
                        if (read < 0) break
                        total += read
                        require(total <= 32L * 1024 * 1024)
                        output.write(buffer, 0, read)
                    }
                }
            }
            require(total > 0)
            val bytes = total
            // Transfer the closed copy to the UI callback before publishing
            // availability. A later request must not cancel this file.
            synchronized(copyLock) { input = null; ownedFile = null }
            activity.runOnUiThread {
                copying = false
                if (closed || activeId != id || pending !== reply) {
                    target.delete()
                    if (pending === reply) {
                        pending = null
                        reply.error("cancelled", "Image choice cancelled", null)
                    }
                } else {
                    activeId = null; pending = null
                    reply.success(mapOf("path" to target.path, "mimeType" to mime, "bytes" to bytes))
                }
            }
            delivered = true // UI callback owns delivery or deletion from here.
        } catch (_: Exception) {
            file?.delete()
            synchronized(copyLock) { input = null; ownedFile = null }
            activity.runOnUiThread {
                copying = false
                if (pending === reply) {
                    val cancelled = closed || activeId != id
                    activeId = null; pending = null
                    reply.error(if (cancelled) "cancelled" else "image_input",
                        if (cancelled) "Image choice cancelled" else "The image is unreadable or exceeds 32 MiB", null)
                }
            }
        } finally {
            synchronized(copyLock) { input = null; ownedFile = null }
            if (!delivered) file?.delete()
        }
    }

    companion object { private const val REQUEST = 5349 }
}
