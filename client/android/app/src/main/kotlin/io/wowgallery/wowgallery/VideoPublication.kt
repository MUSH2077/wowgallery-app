package io.wowgallery.wowgallery

import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.security.MessageDigest
import java.util.concurrent.atomic.AtomicBoolean

data class VideoPublicationIdentity(val executionId: String, val bindingSha256: String) {
    init { require(digest.matches(executionId) && digest.matches(bindingSha256)) }
    companion object { val digest = Regex("^[0-9a-f]{64}$") }
}

data class VideoPublicationRequest(
    val identity: VideoPublicationIdentity,
    val path: String,
    val displayName: String,
    val mimeType: String,
    val sourceFolder: String?,
    val expectedBytes: Long,
    val sha256: String,
) {
    init {
        require(path.isNotEmpty() && path.length <= 4096 && '\u0000' !in path)
        require(displayName.isNotEmpty() && displayName != "." && displayName != ".." &&
            displayName.toByteArray(Charsets.UTF_8).size <= 180 &&
            displayName.none { it == '/' || it == '\\' || it.code < 32 || it.code == 127 })
        require(mimeType in setOf("video/mp4", "video/webm", "video/x-matroska"))
        require(sourceFolder == null || Regex("^[A-Za-z0-9_-]{1,80}$").matches(sourceFolder))
        require(expectedBytes in 1..9007199254740991L && VideoPublicationIdentity.digest.matches(sha256))
    }
    val pendingPath get() = "Movies/WowGallery/Pending/${identity.executionId}/"
    val finalPath get() = "Movies/WowGallery/" + (sourceFolder?.let { "$it/" } ?: "")
}

/** The handler may interrupt a live copy only after all original fields match. */
internal class VideoPublicationCopyCancellation(val request: VideoPublicationRequest) {
    val binding get() = request.identity.bindingSha256
    val cancelled = AtomicBoolean(false)
    fun cancelExact(candidate: VideoPublicationRequest): Boolean {
        if (candidate != request) return false
        cancelled.set(true)
        return true
    }
}

enum class VideoPublicationPhase { preparing, copying, prepared, publishing, published, acknowledged, cancelling, cancelled }
data class VideoPublicationRecord(
    val request: VideoPublicationRequest,
    val phase: VideoPublicationPhase,
    val uri: String? = null,
)
data class VideoPublicationReceipt(
    val identity: VideoPublicationIdentity,
    val phase: String,
    val uri: String? = null,
    val reason: String? = null,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "schema" to 1, "executionId" to identity.executionId, "bindingSha256" to identity.bindingSha256,
        "phase" to phase, "uri" to uri, "reason" to reason,
    )
}

/** Private nonce tombstones are retained: absence must never trigger automatic resubmission. */
class VideoPublicationJournal(private val directory: File, private val syncDirectory: (File) -> Unit) {
    private fun root() {
        require(directory.absoluteFile == directory.canonicalFile)
        if (!directory.exists()) {
            check(directory.mkdirs())
            syncDirectory(directory.parentFile ?: error("Missing parent"))
        }
        require(Files.isDirectory(directory.toPath(), NOFOLLOW_LINKS))
    }
    private fun file(id: String): File {
        require(VideoPublicationIdentity.digest.matches(id))
        root()
        return File(directory, "$id.receipt")
    }
    fun read(identity: VideoPublicationIdentity): VideoPublicationRecord? {
        val source = file(identity.executionId)
        if (!Files.exists(source.toPath(), NOFOLLOW_LINKS)) return null
        require(Files.isRegularFile(source.toPath(), NOFOLLOW_LINKS) && source.length() in 1..16384)
        return DataInputStream(source.inputStream().buffered()).use { input ->
            require(input.readUTF() == "WG_VIDEO_PUBLICATION_1")
            val saved = VideoPublicationIdentity(input.readUTF(), input.readUTF())
            require(saved == identity)
            val request = VideoPublicationRequest(saved, input.readUTF(), input.readUTF(), input.readUTF(),
                input.readUTF().ifEmpty { null }, input.readLong(), input.readUTF())
            val phase = VideoPublicationPhase.valueOf(input.readUTF())
            val uri = input.readUTF().ifEmpty { null }
            require(input.read() == -1 && (uri == null || validUri(uri)))
            VideoPublicationRecord(request, phase, uri)
        }
    }
    fun write(record: VideoPublicationRecord) {
        val target = file(record.request.identity.executionId)
        val temporary = File(directory, "${record.request.identity.executionId}.tmp")
        require(!Files.exists(temporary.toPath(), NOFOLLOW_LINKS) || Files.isRegularFile(temporary.toPath(), NOFOLLOW_LINKS))
        require(!Files.exists(target.toPath(), NOFOLLOW_LINKS) || Files.isRegularFile(target.toPath(), NOFOLLOW_LINKS))
        FileOutputStream(temporary).use { stream ->
            val output = DataOutputStream(stream)
            val request = record.request
            output.writeUTF("WG_VIDEO_PUBLICATION_1")
            output.writeUTF(request.identity.executionId); output.writeUTF(request.identity.bindingSha256)
            output.writeUTF(request.path); output.writeUTF(request.displayName); output.writeUTF(request.mimeType)
            output.writeUTF(request.sourceFolder ?: ""); output.writeLong(request.expectedBytes); output.writeUTF(request.sha256)
            output.writeUTF(record.phase.name); output.writeUTF(record.uri ?: "")
            output.flush(); stream.fd.sync()
        }
        Files.move(temporary.toPath(), target.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
        syncDirectory(directory)
    }
    companion object {
        fun validUri(value: String): Boolean =
            Regex("^content://media/external_primary/video/media/[1-9][0-9]*$").matches(value)
    }
}

data class VideoPublicationRow(
    val uri: String, val owner: String, val pending: Boolean, val relativePath: String,
    val mimeType: String, val size: Long?,
)

/** MediaStore boundary. The real adapter uses only the app-owned video collection. */
interface VideoPublicationMedia {
    fun findPending(request: VideoPublicationRequest): List<VideoPublicationRow>
    fun insert(request: VideoPublicationRequest): String
    fun query(uri: String): VideoPublicationRow?
    fun openOutput(uri: String): OutputStream
    fun openInput(uri: String): InputStream
    fun publish(uri: String, request: VideoPublicationRequest)
    fun delete(row: VideoPublicationRow)
}

/** Called on MediaSaveWriter's existing writer, never from the source-script bridge.
 * All instances serialize against the same private journal. It never removes inputs.
 */
class VideoPublication(
    private val journal: VideoPublicationJournal,
    private val media: VideoPublicationMedia,
    private val stagingRoot: File,
    private val packageName: String,
) {
    companion object { private val lock = Any() }
    private fun unknown(id: VideoPublicationIdentity, reason: String) = VideoPublicationReceipt(id, "unknown", reason = reason)
    private fun receipt(record: VideoPublicationRecord) = VideoPublicationReceipt(record.request.identity,
        record.phase.name, if (record.phase == VideoPublicationPhase.cancelled) null else record.uri)
    private fun local(request: VideoPublicationRequest): File {
        val root = stagingRoot.canonicalFile
        require(stagingRoot.absoluteFile == root && Files.isDirectory(root.toPath(), NOFOLLOW_LINKS))
        val file = File(request.path)
        require(file.isAbsolute && file.absoluteFile == file.canonicalFile &&
            file.canonicalPath.startsWith(root.path + File.separator) &&
            Files.isRegularFile(file.toPath(), NOFOLLOW_LINKS) && file.length() == request.expectedBytes)
        return file
    }
    private fun contentMatches(record: VideoPublicationRecord, row: VideoPublicationRow): Boolean {
        // A pending row's size index can lag the copy. The bounded stream
        // proves the exact length and digest before publication.
        if (!row.pending && row.size != record.request.expectedBytes) return false
        return media.openInput(row.uri).use { hash(it, record.request.expectedBytes, {}) } == record.request.sha256
    }
    private fun owned(record: VideoPublicationRecord, row: VideoPublicationRow): Boolean =
        row.uri == record.uri && VideoPublicationJournal.validUri(row.uri) && row.owner == packageName &&
            row.mimeType == record.request.mimeType && row.relativePath ==
            (if (row.pending) record.request.pendingPath else record.request.finalPath)

    private fun recover(record: VideoPublicationRecord): VideoPublicationRecord {
        if (record.uri != null || record.phase != VideoPublicationPhase.preparing) return record
        // Exact nonce path AND owner, not a filename match or a general orphan scan.
        val candidates = media.findPending(record.request)
        require(candidates.size == 1)
        val row = candidates.single()
        val recovered = record.copy(phase = VideoPublicationPhase.copying, uri = row.uri)
        require(row.pending && owned(recovered, row))
        journal.write(recovered)
        return recovered
    }

    private fun readInternal(id: VideoPublicationIdentity): VideoPublicationReceipt {
        var record = journal.read(id) ?: return VideoPublicationReceipt(id, "absent")
        if (record.phase == VideoPublicationPhase.cancelled) return receipt(record)
        record = recover(record)
        val row = media.query(record.uri ?: error("Missing URI"))
        if (row == null && record.phase == VideoPublicationPhase.cancelling) {
            record = record.copy(phase = VideoPublicationPhase.cancelled); journal.write(record)
            return receipt(record)
        }
        if (row == null || !owned(record, row)) return unknown(id, "row_unresolved")
        if (record.phase == VideoPublicationPhase.cancelling) return receipt(record)
        if (!contentMatches(record, row)) return unknown(id, "content_unresolved")
        if (!row.pending) {
            if (record.phase !in setOf(VideoPublicationPhase.publishing, VideoPublicationPhase.published, VideoPublicationPhase.acknowledged)) {
                return unknown(id, "phase_unresolved")
            }
            if (record.phase == VideoPublicationPhase.publishing) {
                record = record.copy(phase = VideoPublicationPhase.published); journal.write(record)
            }
        } else {
            if (record.phase == VideoPublicationPhase.publishing) return unknown(id, "publication_unresolved")
            if (record.phase !in setOf(VideoPublicationPhase.copying, VideoPublicationPhase.prepared)) return unknown(id, "phase_unresolved")
            if (record.phase == VideoPublicationPhase.copying) {
                record = record.copy(phase = VideoPublicationPhase.prepared); journal.write(record)
            }
        }
        return receipt(record)
    }

    fun readback(id: VideoPublicationIdentity): VideoPublicationReceipt = synchronized(lock) {
        try { readInternal(id) } catch (_: Exception) { unknown(id, "readback_unresolved") }
    }

    /** Exact request check before observing rows; only private journal reconciliation may write. */
    fun readbackExact(request: VideoPublicationRequest): VideoPublicationReceipt = synchronized(lock) {
        try {
            val record = journal.read(request.identity)
                ?: return@synchronized VideoPublicationReceipt(request.identity, "absent")
            if (record.request != request) return@synchronized unknown(request.identity, "request_changed")
            readInternal(request.identity)
        } catch (_: Exception) { unknown(request.identity, "readback_unresolved") }
    }

    fun prepare(request: VideoPublicationRequest, checkCurrent: () -> Unit): VideoPublicationReceipt = synchronized(lock) {
        val id = request.identity
        try {
            val existing = journal.read(id)
            if (existing != null) {
                if (existing.request != request) return@synchronized unknown(id, "request_changed")
                return@synchronized readInternal(id)
            }
            checkCurrent()
            val source = local(request)
            var record = VideoPublicationRecord(request, VideoPublicationPhase.preparing)
            journal.write(record) // Must precede insert; the pending path recovers an insert/receipt crash.
            if (media.findPending(request).isNotEmpty()) return@synchronized unknown(id, "pending_unresolved")
            checkCurrent()
            val uri = media.insert(request)
            require(VideoPublicationJournal.validUri(uri))
            record = record.copy(phase = VideoPublicationPhase.copying, uri = uri); journal.write(record)
            val pending = media.query(uri) ?: error("Missing pending video")
            require(pending.pending && owned(record, pending))
            media.openOutput(uri).use { output ->
                source.inputStream().use { input ->
                    val actual = hash(input, request.expectedBytes, checkCurrent) { bytes, count -> output.write(bytes, 0, count) }
                    require(actual == request.sha256)
                }
                output.flush()
            }
            checkCurrent(); local(request)
            // Independent readback verifies bytes actually retained by MediaStore.
            val prepared = readInternal(id)
            require(prepared.phase == "prepared")
            prepared
        } catch (_: Exception) { unknown(id, "prepare_unresolved") }
    }

    fun publish(id: VideoPublicationIdentity): VideoPublicationReceipt = synchronized(lock) {
        try {
            val current = readInternal(id)
            if (current.phase != "prepared") return@synchronized current
            val record = (journal.read(id) ?: error("Missing receipt")).copy(phase = VideoPublicationPhase.publishing)
            journal.write(record)
            media.publish(record.uri ?: error("Missing URI"), record.request)
            readInternal(id)
        } catch (_: Exception) { unknown(id, "publish_unresolved") }
    }

    fun acknowledge(id: VideoPublicationIdentity, uri: String): VideoPublicationReceipt = synchronized(lock) {
        try {
            val current = readInternal(id)
            if (current.phase !in setOf("published", "acknowledged") || current.uri != uri) {
                return@synchronized unknown(id, "ack_unresolved")
            }
            val record = (journal.read(id) ?: error("Missing receipt")).copy(phase = VideoPublicationPhase.acknowledged)
            journal.write(record); receipt(record)
        } catch (_: Exception) { unknown(id, "ack_unresolved") }
    }

    fun cancelExact(request: VideoPublicationRequest): VideoPublicationReceipt = synchronized(lock) {
        val id = request.identity
        try {
            var record = journal.read(id) ?: return@synchronized VideoPublicationReceipt(id, "absent")
            if (record.request != request) return@synchronized unknown(id, "request_changed")
            if (record.phase == VideoPublicationPhase.cancelled) return@synchronized receipt(record)
            if (record.phase in setOf(VideoPublicationPhase.published, VideoPublicationPhase.acknowledged)) return@synchronized readInternal(id)
            if (record.uri == null && record.phase == VideoPublicationPhase.preparing && media.findPending(request).isEmpty()) {
                record = record.copy(phase = VideoPublicationPhase.cancelled)
                journal.write(record)
                return@synchronized receipt(record)
            }
            cancel(id, pendingOnly = true)
        } catch (_: Exception) { unknown(id, "cancel_unresolved") }
    }

    fun cancel(id: VideoPublicationIdentity): VideoPublicationReceipt = cancel(id, pendingOnly = false)

    private fun cancel(id: VideoPublicationIdentity, pendingOnly: Boolean): VideoPublicationReceipt = synchronized(lock) {
        try {
            var record = journal.read(id) ?: return@synchronized VideoPublicationReceipt(id, "absent")
            if (record.phase in setOf(VideoPublicationPhase.cancelled, VideoPublicationPhase.acknowledged)) return@synchronized readInternal(id)
            record = recover(record)
            val row = media.query(record.uri ?: error("Missing URI"))
            if (row == null && record.phase == VideoPublicationPhase.cancelling) {
                record = record.copy(phase = VideoPublicationPhase.cancelled); journal.write(record)
                return@synchronized receipt(record)
            }
            if (pendingOnly && row != null && !row.pending) return@synchronized readInternal(id)
            require(row != null && owned(record, row) && (row.pending || contentMatches(record, row)))
            record = record.copy(phase = VideoPublicationPhase.cancelling); journal.write(record)
            media.delete(row)
            require(media.query(row.uri) == null)
            record = record.copy(phase = VideoPublicationPhase.cancelled); journal.write(record)
            receipt(record)
        } catch (_: Exception) { unknown(id, "cancel_unresolved") }
    }

    private fun hash(input: InputStream, expected: Long, checkCurrent: () -> Unit,
        copy: ((ByteArray, Int) -> Unit)? = null): String {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(64 * 1024)
        var total = 0L
        while (true) {
            checkCurrent()
            check(!Thread.currentThread().isInterrupted)
            val count = input.read(buffer)
            if (count < 0) break
            require(count > 0 && count <= expected - total)
            total += count; digest.update(buffer, 0, count); copy?.invoke(buffer, count)
        }
        require(total == expected)
        return digest.digest().joinToString("") { "%02x".format(it.toInt() and 255) }
    }
}
