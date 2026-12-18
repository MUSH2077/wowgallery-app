package io.wowgallery.wowgallery

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.CancellationSignal
import android.content.res.AssetFileDescriptor
import android.provider.DocumentsContract
import android.system.Os
import android.system.OsConstants
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.FutureTask
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

/** Read-only bounded ranges; application context survives an Activity going away. */
class VideoResourcePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var context: Context
    private lateinit var channel: MethodChannel
    private val io = ThreadPoolExecutor(2, 2, 30, TimeUnit.SECONDS, ArrayBlockingQueue(8))
    private val main = Handler(Looper.getMainLooper())
    private val sessions = ConcurrentHashMap<String, ReadSession>()
    private class ReadSession(val binding: List<String?>) {
        val closed = AtomicBoolean(false)
        val requests = ConcurrentHashMap<FutureTask<Unit>, ReadRequest>()
    }
    private class ReadRequest(val result: MethodChannel.Result) {
        val signal = CancellationSignal()
        val descriptor = AtomicReference<AssetFileDescriptor?>(null)
        val completed = AtomicBoolean(false)
        var timeout: Runnable? = null
    }
    private fun finish(request: ReadRequest, value: Any? = null, error: Boolean = false) {
        if (!request.completed.compareAndSet(false, true)) return
        main.post {
            if (error) request.result.error("video_resource", "Media unavailable or read permission expired", null)
            else request.result.success(value)
        }
    }
    private fun cancel(id: String) {
        val session = sessions.remove(id) ?: return
        session.closed.set(true)
        for ((task, request) in session.requests) {
            request.timeout?.let(main::removeCallbacks)
            request.signal.cancel()
            try { request.descriptor.getAndSet(null)?.close() } catch (_: Exception) { /* Already closed by provider. */ }
            task.cancel(true)
            io.remove(task)
            finish(request, error = true)
        }
        session.requests.clear()
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "io.wowgallery.wowgallery/video_resource")
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("sessionId")
        if (id == null || !Regex("[A-Za-z0-9-]{1,64}").matches(id)) { result.error("video_resource", "Invalid read session", null); return }
        if (call.method == "cancel") { cancel(id); result.success(null); return }
        if (call.method != "info" && call.method != "range") { result.notImplemented(); return }
        val binding = listOf(call.argument<String>("kind"), call.argument<String>("root"), call.argument<String>("uri"))
        if (call.method == "info" && !sessions.containsKey(id)) {
            if (sessions.size >= 8) { result.error("video_resource", "Too many read sessions", null); return }
            sessions[id] = ReadSession(binding)
        }
        val session = sessions[id]
        if (session == null || session.closed.get() || session.binding != binding) { result.error("video_resource", "Read session closed", null); return }
        val request = ReadRequest(result)
        lateinit var task: FutureTask<Unit>
        val timeout = Runnable { cancel(id) }
        request.timeout = timeout
        task = FutureTask({
            try {
                check(!session.closed.get())
                var uri = Uri.parse(call.argument<String>("uri") ?: throw SecurityException())
                when (call.argument<String>("kind")) {
                    "document" -> {
                        val root = Uri.parse(call.argument<String>("root") ?: throw SecurityException())
                        DocumentAccess.check(context, root, uri)
                        uri = DocumentsContract.buildDocumentUriUsingTree(root, DocumentAccess.documentId(root, uri))
                    }
                    "photo" -> if (uri.scheme != "content" || uri.authority != "media") throw SecurityException()
                    else -> throw SecurityException()
                }
                val descriptor = context.contentResolver.openAssetFileDescriptor(uri, "r", request.signal) ?: throw SecurityException()
                request.descriptor.set(descriptor)
                val value = try {
                    check(!session.closed.get())
                    val size = if (descriptor.declaredLength >= 0) descriptor.declaredLength else descriptor.parcelFileDescriptor.statSize
                    require(size >= 0)
                    Os.lseek(descriptor.fileDescriptor, descriptor.startOffset, OsConstants.SEEK_SET)
                    if (call.method == "info") mapOf("size" to size)
                    else {
                        val offset = call.argument<Number>("offset")?.toLong() ?: throw IllegalArgumentException()
                        val length = call.argument<Number>("length")?.toInt() ?: throw IllegalArgumentException()
                        require(offset >= 0 && offset <= size && length in 1..262144)
                        val count = minOf(length.toLong(), size - offset).toInt()
                        val bytes = ByteArray(count)
                        Os.lseek(descriptor.fileDescriptor, descriptor.startOffset + offset, OsConstants.SEEK_SET)
                        var received = 0
                        while (received < count) {
                            request.signal.throwIfCanceled()
                            check(!session.closed.get())
                            val read = Os.read(descriptor.fileDescriptor, bytes, received, count - received)
                            if (read <= 0) break
                            received += read
                        }
                        if (received == count) bytes else bytes.copyOf(received)
                    }
                } finally { request.descriptor.getAndSet(null)?.close() }
                if (session.closed.get()) finish(request, error = true)
                else finish(request, value)
            } catch (_: Exception) {
                finish(request, error = true)
            } finally {
                main.removeCallbacks(timeout)
                session.requests.remove(task)
            }
            Unit
        })
        session.requests[task] = request
        main.postDelayed(timeout, 20_000)
        try { io.execute(task) }
        catch (_: java.util.concurrent.RejectedExecutionException) {
            main.removeCallbacks(timeout)
            session.requests.remove(task)
            finish(request, error = true)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        for (id in sessions.keys.toList()) cancel(id)
        io.shutdownNow()
    }
}
