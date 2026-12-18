package io.wowgallery.wowgallery

import android.annotation.TargetApi
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.ProxyFileDescriptorCallback
import android.os.storage.StorageManager
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.system.StructStat
import android.util.JsonReader
import android.util.JsonToken
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileDescriptor
import java.io.StringReader
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** LocalStorage bridge only. Process manager/FDs deliberately survive Activity
 * and engine teardown. It neither starts FFmpeg nor deletes any file. */
internal class BoundedVideoOutputChannel(private val context: Context) {
    fun handle(method: String, arguments: Map<*, *>?, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 26) {
            result.error("bounded_output_unsupported", "Bounded output requires Android 8", null)
            return
        }
        val manager = BoundedVideoOutputManager.instance(context.applicationContext)
        manager.dispatch(method, arguments) { value, code ->
            Handler(Looper.getMainLooper()).post {
                if (code == null) result.success(value)
                else result.error("bounded_output_$code", "Bounded output operation failed", null)
            }
        }
    }
}

@TargetApi(26)
private class BoundedVideoOutputManager private constructor(private val context: Context) {
    private val control = Executors.newSingleThreadExecutor()
    private val callbackThread = HandlerThread("WowGalleryBoundedOutput").apply { start() }
    private val callbacks = Handler(callbackThread.looper)
    private val entries = linkedMapOf<String, Entry>()
    private val ledger = BoundedVideoOutputLedger()
    private val random = SecureRandom()
    private fun stamp() = HostNativeProcessIdentity.read(null)["stamp"] as String
    private class Entry(
        val request: BoundedVideoOutputRequest, val handle: String,
        val file: BoundedVideoFile, val output: BoundedVideoOutput,
    ) {
        val owner get() = request.owner
        val container get() = request.container
        val limit get() = request.limit
        var proxy: ParcelFileDescriptor? = null
        var proxyAttempted = false
        var allocationFailed = false
        val released = CountDownLatch(1)
    }

    fun dispatch(method: String, arguments: Map<*, *>?, reply: (Any?, String?) -> Unit) {
        control.execute {
            try {
                val args = arguments ?: throw BoundedVideoOutputException("invalid_request")
                val owner = BoundedVideoOutputOwner(args["executionId"] as String,
                    args["bindingSha256"] as String, args["processStamp"] as String)
                if (owner.processStamp != stamp()) throw BoundedVideoOutputException("foreign_process")
                require(args["schema"] is Int && args["schema"] == 1)
                val base = setOf("schema", "executionId", "bindingSha256", "processStamp")
                val value = when (method) {
                    "allocateBoundedVideoOutput", "discoverBoundedVideoOutput" -> {
                        require(args.keys == base + setOf("attemptId", "container", "limitBytes", "previousClosedHandle"))
                        val request = BoundedVideoOutputRequest(owner, args["attemptId"] as String,
                            args["container"] as String, exactLong(args["limitBytes"]), args["previousClosedHandle"] as String?)
                        val existing = ledger.existing(request)
                        if (existing != null) {
                            receipt(entries[existing]!!)
                        } else if (method == "discoverBoundedVideoOutput") null
                        else allocate(request)
                    }
                    "queryBoundedVideoOutput", "revokeBoundedVideoOutput", "closeBoundedVideoOutput", "armBoundedVideoOutput" -> {
                        require(args.keys == base + setOf("attemptId", "handle") + if (method == "armBoundedVideoOutput") setOf("sessionId") else emptySet())
                        val handle = args["handle"] as String
                        require(Regex("[0-9a-f]{64}").matches(handle))
                        val entry = entries[handle] ?: throw BoundedVideoOutputException("unknown_handle")
                        if (entry.owner != owner) throw BoundedVideoOutputException("foreign_owner")
                        if (entry.request.attemptId != args["attemptId"]) throw BoundedVideoOutputException("foreign_attempt")
                        when (method) {
                            "revokeBoundedVideoOutput" -> entry.output.revoke(owner)
                            "armBoundedVideoOutput" -> {
                                if (entry.allocationFailed) throw BoundedVideoOutputException("allocation_failed")
                                val fd = entry.proxy?.fd ?: throw BoundedVideoOutputException("allocation_failed")
                                entry.output.arm(owner, fd, ActualBoundedVideoSession.find(exactLong(args["sessionId"])))
                            }
                            "closeBoundedVideoOutput" -> close(entry)
                        }
                        receipt(entry)
                    }
                    else -> throw BoundedVideoOutputException("invalid_request")
                }
                reply(value, null)
            } catch (error: BoundedVideoOutputException) { reply(null, error.code) }
            catch (_: Exception) { reply(null, "invalid_request") }
        }
    }

    private fun exactLong(value: Any?): Long {
        require(value is Int || value is Long)
        return (value as Number).toLong()
    }

    private fun allocate(request: BoundedVideoOutputRequest): Map<String, Any?> {
        ledger.checkNew(request)
        val owner = request.owner
        val container = request.container
        val limit = request.limit
        val handle = ByteArray(32).also(random::nextBytes).joinToString("") { "%02x".format(it.toInt() and 255) }
        if (entries.containsKey(handle)) throw BoundedVideoOutputException("busy")
        val file = BoundedVideoFile(context.filesDir.canonicalFile, owner, handle, container)
        val output = BoundedVideoOutput(owner, limit, file, container, ::stamp)
        val entry = Entry(request, handle, file, output)
        ledger.add(request, handle, output)
        entries[handle] = entry // Retained even when creation or the reply is unknown.
        try {
            file.prepare()
            entry.proxyAttempted = true
            val storage = context.getSystemService(Context.STORAGE_SERVICE) as StorageManager
            entry.proxy = storage.openProxyFileDescriptor(ParcelFileDescriptor.MODE_READ_WRITE,
                object : ProxyFileDescriptorCallback() {
                    override fun onGetSize() = callback { output.size(owner) }
                    override fun onRead(offset: Long, size: Int, data: ByteArray) = callback { output.read(owner, offset, size, data) }
                    override fun onWrite(offset: Long, size: Int, data: ByteArray) = callback { output.write(owner, offset, size, data) }
                    override fun onFsync() { callback { output.sync(owner) } }
                    override fun onRelease() { output.proxyReleased(); entry.released.countDown() }
                }, callbacks)
            if (entry.proxy!!.fd < 3) throw BoundedVideoOutputException("unsupported_descriptor")
        } catch (_: Exception) {
            entry.allocationFailed = true
            output.revoke(owner)
            // No implicit close/delete: discover returns the original retained entry.
        }
        return receipt(entry)
    }

    private fun <T> callback(action: () -> T): T = try { action() }
    catch (error: BoundedVideoOutputException) {
        val errno = when (error.code) {
            "quota" -> OsConstants.ENOSPC
            "invalid_io" -> OsConstants.EINVAL
            "revoked" -> OsConstants.ECANCELED
            "closed", "proxy_released" -> OsConstants.EBADF
            "foreign_owner", "foreign_process" -> OsConstants.EACCES
            else -> OsConstants.EIO
        }
        throw ErrnoException("bounded_output", errno)
    } catch (_: Exception) { throw ErrnoException("bounded_output", OsConstants.EIO) }

    private fun receipt(entry: Entry): Map<String, Any?> {
        val state = entry.output.snapshot(entry.owner)
        val fd = if (state.phase == "closed" || entry.allocationFailed) null else try { entry.proxy?.fd } catch (_: Exception) { null }
        return mapOf("schema" to 1, "executionId" to entry.owner.executionId,
            "bindingSha256" to entry.owner.bindingSha256, "processStamp" to entry.owner.processStamp,
            "attemptId" to entry.request.attemptId, "previousClosedHandle" to entry.request.previousClosedHandle,
            "handle" to entry.handle, "container" to entry.container, "path" to entry.file.path,
            "limitBytes" to entry.limit, "sizeBytes" to state.sizeBytes,
            "phase" to if (entry.allocationFailed && state.phase != "closed") "allocationFailed" else state.phase,
            "revoked" to state.revoked, "objectChanged" to state.objectChanged,
            "proxyReleased" to state.proxyReleased, "fd" to fd, "sessionId" to state.sessionId,
            "nativeReturnCode" to state.nativeReturnCode)
    }

    private fun close(entry: Entry) {
        if (!entry.output.beginClose(entry.owner)) return
        // Close occurs on control, never the callback handler or under the core monitor.
        val proxy = entry.proxy
        if (proxy == null && entry.proxyAttempted && entry.released.count != 0L) return
        proxy?.close()
        if (proxy != null && !entry.released.await(30, TimeUnit.SECONDS)) return
        val drained = CountDownLatch(1)
        if (!callbacks.post { drained.countDown() } || !drained.await(30, TimeUnit.SECONDS)) return
        entry.output.finishClose(entry.owner)
    }

    companion object {
        private var singleton: BoundedVideoOutputManager? = null
        @Synchronized fun instance(context: Context): BoundedVideoOutputManager =
            singleton ?: BoundedVideoOutputManager(context).also { singleton = it }
    }
}

/** Atomic EXCL|NOFOLLOW open followed by positional IO on the same backing FD.
 * No media input or caller path is opened. Checkpoint is read-only owner proof. */
@TargetApi(26)
private class BoundedVideoFile(
    private val files: File, private val owner: BoundedVideoOutputOwner,
    handle: String, container: String,
) : BoundedVideoOutputIo {
    private val root = File(files, "video-save")
    private val workspace = File(root, hex(MessageDigest.getInstance("SHA-256").digest(owner.executionId.toByteArray(StandardCharsets.UTF_8))))
    private val directory = File(workspace, "mux-$handle")
    private val target = File(directory, "partial.$container")
    private val checkpoint = File(workspace, "checkpoint.json")
    val path: String get() = target.path
    private val directoryPins = mutableListOf<Pair<File, StructStat>>()
    private var checkpointFd: FileDescriptor? = null
    private var outputFd: FileDescriptor? = null
    private var checkpointPin: StructStat? = null
    private var outputPin: StructStat? = null
    private var checkpointHash: ByteArray? = null
    private var closeAttempted = false
    private var closeFailed = false

    fun prepare() {
        for (directory in listOf(files, root, workspace)) directoryPins.add(directory to directoryStat(directory))
        val before = regular(checkpoint)
        require(before.st_size in 1..65536)
        checkpointFd = Os.open(checkpoint.path, OsConstants.O_RDONLY or OsConstants.O_NOFOLLOW or OsConstants.O_CLOEXEC, 0)
        checkpointPin = Os.fstat(checkpointFd!!)
        require(same(before, checkpointPin!!, true))
        val encoded = checkpointBytes()
        checkCheckpoint(encoded)
        checkpointHash = MessageDigest.getInstance("SHA-256").digest(encoded)
        directoryPins.forEach { require(same(it.second, directoryStat(it.first))) }
        Os.mkdir(directory.path, 448) // 0700, new random child only.
        directoryPins.add(directory to directoryStat(directory))
        outputFd = Os.open(target.path, OsConstants.O_CREAT or OsConstants.O_EXCL or OsConstants.O_RDWR or
            OsConstants.O_NOFOLLOW or OsConstants.O_CLOEXEC, 384) // 0600.
        outputPin = Os.fstat(outputFd!!)
        require(OsConstants.S_ISREG(outputPin!!.st_mode) && outputPin!!.st_nlink == 1L && outputPin!!.st_size == 0L)
        checkObject()
    }

    override fun checkObject() {
        directoryPins.forEach { require(same(it.second, directoryStat(it.first))) }
        val cp = checkpointPin ?: throw BoundedVideoOutputException("object_changed")
        val op = outputPin ?: throw BoundedVideoOutputException("object_changed")
        require(same(cp, regular(checkpoint), true) && same(cp, Os.fstat(checkpointFd!!), true))
        require(same(op, regular(target), true) && same(op, Os.fstat(outputFd!!), true))
        val encoded = checkpointBytes()
        require(MessageDigest.isEqual(checkpointHash, MessageDigest.getInstance("SHA-256").digest(encoded)))
        checkCheckpoint(encoded)
    }
    override fun size() = Os.fstat(outputFd!!).st_size
    override fun read(offset: Long, size: Int, data: ByteArray): Int {
        var done = 0
        while (done < size) {
            val count = Os.pread(outputFd!!, data, done, size - done, offset + done)
            if (count <= 0) break
            done += count
        }
        return done
    }
    override fun write(offset: Long, size: Int, data: ByteArray): Int {
        var done = 0
        while (done < size) {
            val count = Os.pwrite(outputFd!!, data, done, size - done, offset + done)
            if (count <= 0) break
            done += count
        }
        return done
    }
    override fun sync() { Os.fsync(outputFd!!) }
    override fun close() {
        if (closeAttempted) {
            if (closeFailed) throw BoundedVideoOutputException("close_unknown")
            return
        }
        closeAttempted = true
        val output = outputFd
        val check = checkpointFd
        outputFd = null
        checkpointFd = null
        // Never retry a close that could have released/reused the numeric FD.
        for (fd in listOfNotNull(output, check)) {
            try { Os.close(fd) } catch (_: Exception) { closeFailed = true }
        }
        if (closeFailed) throw BoundedVideoOutputException("close_unknown")
    }

    private fun checkpointBytes(): ByteArray {
        val fd = checkpointFd ?: throw BoundedVideoOutputException("object_changed")
        val count = Os.fstat(fd).st_size
        require(count in 1..65536)
        val result = ByteArray(count.toInt())
        var done = 0
        while (done < result.size) {
            val read = Os.pread(fd, result, done, result.size - done, done.toLong())
            require(read > 0)
            done += read
        }
        require(Os.fstat(fd).st_size == count)
        return result
    }

    private fun directoryStat(file: File): StructStat {
        require(file.absoluteFile == file.canonicalFile)
        return Os.lstat(file.path).also { require(OsConstants.S_ISDIR(it.st_mode)) }
    }
    private fun regular(file: File): StructStat {
        require(file.absoluteFile == file.canonicalFile)
        return Os.lstat(file.path).also { require(OsConstants.S_ISREG(it.st_mode) && it.st_nlink == 1L) }
    }
    private fun same(a: StructStat, b: StructStat, regular: Boolean = false) =
        BoundedVideoObjectIdentity(a.st_dev, a.st_ino, a.st_mode, a.st_nlink).sameObject(
            BoundedVideoObjectIdentity(b.st_dev, b.st_ino, b.st_mode, b.st_nlink), regular)
    private fun checkCheckpoint(bytes: ByteArray) {
        val decoder = StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT)
        val text = decoder.decode(ByteBuffer.wrap(bytes)).toString()
        JsonReader(StringReader(text)).use { reader ->
            reader.isLenient = false
            val fields = mutableSetOf<String>()
            var nodes = 0
            fun skip(depth: Int) {
                require(depth <= 8 && ++nodes <= 256)
                when (reader.peek()) {
                    JsonToken.BEGIN_OBJECT -> {
                        val names = mutableSetOf<String>()
                        reader.beginObject()
                        while (reader.hasNext()) { val name = reader.nextName(); require(name.length <= 128 && names.add(name)); skip(depth + 1) }
                        reader.endObject()
                    }
                    JsonToken.STRING -> require(reader.nextString().length <= 4096)
                    JsonToken.NUMBER -> require(Regex("[0-9]{1,16}").matches(reader.nextString()))
                    JsonToken.NULL -> reader.nextNull()
                    else -> throw BoundedVideoOutputException("invalid_checkpoint")
                }
            }
            reader.beginObject()
            while (reader.hasNext()) {
                val name = reader.nextName()
                require(fields.add(name))
                when (name) {
                    "schema" -> require(reader.peek() == JsonToken.NUMBER && reader.nextString() == "1")
                    "owner" -> require(reader.peek() == JsonToken.STRING && reader.nextString() == owner.bindingSha256)
                    "tracks" -> {
                        val tracks = mutableSetOf<String>()
                        reader.beginObject()
                        while (reader.hasNext()) {
                            val track = reader.nextName()
                            require(track in setOf("video", "audio") && tracks.add(track) && reader.peek() == JsonToken.BEGIN_OBJECT)
                            skip(1)
                        }
                        reader.endObject()
                    }
                    else -> throw BoundedVideoOutputException("invalid_checkpoint")
                }
            }
            reader.endObject()
            require(fields == setOf("schema", "owner", "tracks") && reader.peek() == JsonToken.END_DOCUMENT)
        }
    }
    companion object { private fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it.toInt() and 255) } }
}
