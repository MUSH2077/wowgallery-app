package io.wowgallery.wowgallery

internal class BoundedVideoOutputException(val code: String) : Exception(code)

internal data class BoundedVideoOutputOwner(
    val executionId: String, val bindingSha256: String, val processStamp: String,
) {
    init { require(listOf(executionId, bindingSha256, processStamp).all { Regex("[0-9a-f]{64}").matches(it) }) }
}

internal data class BoundedVideoOutputRequest(
    val owner: BoundedVideoOutputOwner, val attemptId: String, val container: String,
    val limit: Long, val previousClosedHandle: String?,
) {
    init {
        require(Regex("[0-9a-f]{64}").matches(attemptId))
        require(previousClosedHandle == null || Regex("[0-9a-f]{64}").matches(previousClosedHandle))
        require(container in setOf("mp4", "mkv") && limit in 1..9007199254740991L)
    }
}

/** Control-executor-only tombstones: a lost reply never creates another FD.
 * No eviction in this process; exhaustion explicitly refuses new allocation. */
internal class BoundedVideoOutputLedger {
    private data class Record(val request: BoundedVideoOutputRequest, val handle: String, val output: BoundedVideoOutput)
    private val records = mutableListOf<Record>()
    fun existing(request: BoundedVideoOutputRequest): String? {
        val sameExecution = records.filter { it.request.owner.executionId == request.owner.executionId }
        if (sameExecution.any { it.request.owner != request.owner }) throw BoundedVideoOutputException("foreign_owner")
        val old = sameExecution.firstOrNull { it.request.attemptId == request.attemptId } ?: return null
        if (old.request != request) throw BoundedVideoOutputException("request_conflict")
        return old.handle
    }
    fun checkNew(request: BoundedVideoOutputRequest) {
        if (existing(request) != null) throw BoundedVideoOutputException("request_conflict")
        val previous = records.lastOrNull { it.request.owner == request.owner }
        if (previous == null) {
            if (request.previousClosedHandle != null) throw BoundedVideoOutputException("request_conflict")
        } else if (request.previousClosedHandle != previous.handle || previous.output.snapshot(request.owner).phase != "closed") {
            throw BoundedVideoOutputException("request_conflict")
        }
        if (records.size >= 4096 || records.count { it.output.snapshot(it.request.owner).phase != "closed" } >= 16) {
            throw BoundedVideoOutputException("busy")
        }
    }
    fun add(request: BoundedVideoOutputRequest, handle: String, output: BoundedVideoOutput) {
        checkNew(request)
        require(records.none { it.handle == handle })
        records.add(Record(request, handle, output))
    }
}

/** Position IO for one already-open host-owned inode. No path/reopen operation. */
internal interface BoundedVideoOutputIo {
    fun checkObject()
    fun size(): Long
    fun read(offset: Long, size: Int, data: ByteArray): Int
    fun write(offset: Long, size: Int, data: ByteArray): Int
    fun sync()
    fun close()
}

/** Implemented only by a retained actual native FFmpegSession in production. */
internal interface BoundedVideoNativeSession {
    val id: Long
    val isFfmpeg: Boolean
    fun created(): Boolean
    fun completedReturnCode(): Int?
    fun arguments(): List<String>
}

internal data class BoundedVideoOutputSnapshot(
    val phase: String, val revoked: Boolean, val proxyReleased: Boolean,
    val objectChanged: Boolean, val sizeBytes: Long?, val sessionId: Long?, val nativeReturnCode: Int?,
)

/** Child creation changes directory link counts; it must not change identity.
 * Regular owned files, in contrast, must stay single-link. */
internal data class BoundedVideoObjectIdentity(val device: Long, val inode: Long, val mode: Int, val links: Long) {
    fun sameObject(other: BoundedVideoObjectIdentity, regular: Boolean) =
        device == other.device && inode == other.inode && mode == other.mode &&
            (!regular || links == 1L && other.links == 1L)
}

/** One lock covers ownership, full extent quota check, and the backing write. */
internal class BoundedVideoOutput(
    private val owner: BoundedVideoOutputOwner,
    val limit: Long,
    private val io: BoundedVideoOutputIo,
    private val container: String = "mp4",
    private val processStamp: () -> String,
) {
    init { require(limit in 1..9007199254740991L && container in setOf("mp4", "mkv")) }
    private var phase = "allocated"
    private var revoked = false
    private var released = false
    private var changed = false
    private var lastSize: Long? = 0
    private var session: BoundedVideoNativeSession? = null
    private var arguments: List<String>? = null

    private fun own(request: BoundedVideoOutputOwner) {
        if (request != owner) throw BoundedVideoOutputException("foreign_owner")
        if (processStamp() != owner.processStamp) throw BoundedVideoOutputException("foreign_process")
    }

    private fun objectCheck() {
        if (changed) throw BoundedVideoOutputException("object_changed")
        try { io.checkObject() } catch (_: Exception) {
            changed = true
            revoked = true
            throw BoundedVideoOutputException("object_changed")
        }
    }

    private fun live(request: BoundedVideoOutputOwner) {
        own(request)
        if (changed) throw BoundedVideoOutputException("object_changed")
        if (phase == "closing" || phase == "closed") throw BoundedVideoOutputException("closed")
        if (revoked) throw BoundedVideoOutputException("revoked")
        if (released) throw BoundedVideoOutputException("proxy_released")
        objectCheck()
    }

    @Synchronized fun size(request: BoundedVideoOutputOwner): Long {
        live(request)
        return checkedSize()
    }

    private fun checkedSize(): Long = io.size().also {
        if (it < 0 || it > limit) {
            changed = true
            revoked = true
            throw BoundedVideoOutputException("object_changed")
        }
        lastSize = it
    }

    @Synchronized fun write(request: BoundedVideoOutputOwner, offset: Long, size: Int, data: ByteArray): Int {
        live(request)
        if (offset < 0 || size < 0 || size > data.size) throw BoundedVideoOutputException("invalid_io")
        // Subtraction is evaluated only inside [0,limit]; offset+size cannot
        // overflow or extend the file before the complete request is accepted.
        if (offset > limit || size.toLong() > limit - offset) throw BoundedVideoOutputException("quota")
        checkedSize()
        if (size == 0) return 0
        val written = io.write(offset, size, data)
        if (written != size) throw BoundedVideoOutputException("io")
        return written
    }

    @Synchronized fun read(request: BoundedVideoOutputOwner, offset: Long, size: Int, data: ByteArray): Int {
        live(request)
        if (offset < 0 || size < 0 || size > data.size || offset > limit) throw BoundedVideoOutputException("invalid_io")
        val remaining = maxOf(0L, checkedSize() - offset)
        val expected = minOf(size.toLong(), remaining).toInt()
        if (expected == 0) return 0
        val read = io.read(offset, expected, data)
        if (read != expected) throw BoundedVideoOutputException("io")
        return read
    }

    @Synchronized fun sync(request: BoundedVideoOutputOwner) {
        live(request)
        io.sync()
    }

    @Synchronized fun revoke(request: BoundedVideoOutputOwner) {
        own(request)
        revoked = true
    }

    @Synchronized fun proxyReleased() { released = true }

    @Synchronized fun snapshot(request: BoundedVideoOutputOwner): BoundedVideoOutputSnapshot {
        own(request)
        if (phase != "closed") {
            try { objectCheck(); checkedSize() } catch (_: Exception) { lastSize = null }
        }
        val native = session
        val code = if (native != null && native.arguments() == arguments) native.completedReturnCode() else null
        return BoundedVideoOutputSnapshot(phase, revoked, released, changed, lastSize, native?.id, code)
    }

    @Synchronized fun arm(request: BoundedVideoOutputOwner, descriptor: Int, native: BoundedVideoNativeSession) {
        live(request)
        if (phase != "allocated" || session != null || descriptor < 3 || native.id <= 0 || !native.isFfmpeg || !native.created()) {
            throw BoundedVideoOutputException("invalid_session")
        }
        val args = native.arguments().toList()
        val fd = args.indexOf("-fd")
        val input = args.indexOfLast { it == "-i" }
        val format = args.indexOfLast { it == "-f" }
        if (input < 0 || args.lastOrNull() != "fd:" || args.count { it == "fd:" } != 1 ||
            args.count { it == "-fd" } != 1 || fd <= input + 1 || fd + 1 >= args.lastIndex ||
            args[fd + 1] != descriptor.toString() || format <= input + 1 || format + 1 >= args.lastIndex ||
            args[format + 1] != (if (container == "mp4") "mp4" else "matroska") ||
            args.any { it.startsWith("-movflags") }) throw BoundedVideoOutputException("invalid_session")
        arguments = args
        session = native
        phase = "armed"
    }

    /** Caller next closes the proxy outside this monitor, then drains its
     * dedicated callback handler. Neither cancellation nor release calls here. */
    @Synchronized fun beginClose(request: BoundedVideoOutputOwner): Boolean {
        own(request)
        if (phase == "closed") return false
        // A replacement forbids adopting/writing its path, but cannot prevent
        // releasing our original open FD after actual execution has settled.
        try { objectCheck() } catch (_: BoundedVideoOutputException) { }
        if (session != null) {
            val native = session!!
            if (native.completedReturnCode() == null || native.arguments() != arguments) return false
        }
        phase = "closing"
        return true
    }

    @Synchronized fun finishClose(request: BoundedVideoOutputOwner) {
        own(request)
        if (phase != "closing") throw BoundedVideoOutputException("not_closing")
        try { objectCheck(); checkedSize(); io.sync() } catch (_: Exception) {
            changed = true
            revoked = true
            lastSize = null
        }
        io.close()
        phase = "closed"
    }
}
