/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.steam

import io.wowgallery.wowgallery.wallpaper.scene.PkgArchive
import io.wowgallery.wowgallery.wallpaper.web.WebLibrary
import io.wowgallery.wowgallery.wallpaper.web.WebPaths
import `in`.dragonbra.javasteam.types.ChunkData
import `in`.dragonbra.javasteam.types.FileData
import `in`.dragonbra.javasteam.util.Adler32
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

internal const val MAX_VIDEO_READS = 10

// One owner per worker. A buffer can only be reused after its previous write has returned.
internal class BlockBuffers {
    private var compressed = ByteArray(0)
    private var plain = ByteArray(0)

    fun compressed(size: Int): ByteArray {
        if (compressed.size != size) compressed = ByteArray(size)
        return compressed
    }

    // A cancelled OkHttp callback can still be unwinding on its I/O thread.
    fun discardCompressed() { compressed = ByteArray(0) }

    fun plain(size: Int): ByteArray {
        if (plain.size != size) plain = ByteArray(size)
        return plain
    }
}

internal class TransferRate(start: Long, written: Long, initialReceived: Long = 0L) {
    private val samples = ArrayDeque<Pair<Long, Long>>().apply { add(start to initialReceived) }
    private var lastData = start
    private var lastWritten = written
    var stalled = false
        private set

    fun sample(now: Long, received: Long, written: Long): Long {
        if (received != samples.last().second || written != lastWritten) lastData = now
        lastWritten = written
        stalled = now - lastData >= 5_000
        while (samples.size > 1 && now - samples[1].first >= 3_000) samples.removeFirst()
        val (time, bytes) = samples.first()
        samples.addLast(now to received)
        return (received - bytes) * 1000 / (now - time).coerceAtLeast(1)
    }
}

// A file can have holes when earlier requests stalled. Recheck each range against the fresh manifest.
private suspend fun RandomAccessFile.missingChunks(chunks: List<ChunkData>): List<ChunkData> {
    val available = length()
    if (available == 0L) return chunks
    var buffer = ByteArray(0)
    return chunks.filter { chunk ->
        currentCoroutineContext().ensureActive()
        if (chunk.offset + chunk.uncompressedLength > available) return@filter true
        if (buffer.size != chunk.uncompressedLength) buffer = ByteArray(chunk.uncompressedLength)
        if (filePointer != chunk.offset) seek(chunk.offset)
        readFully(buffer)
        Adler32.calculate(buffer) != chunk.checksum
    }
}

internal fun transferWorkers(count: Int, largest: Int, heap: Long = Runtime.getRuntime().maxMemory()): Int {
    // JavaSteam also needs ciphertext, decompression and verification buffers per request.
    val budget = (heap / 20).coerceIn(4L shl 20, 12L shl 20)
    return minOf(MAX_VIDEO_READS, count, (budget / largest).toInt().coerceAtLeast(1))
}

internal suspend fun transferFile(
    file: FileData,
    target: File,
    report: suspend (Long, Long) -> Unit,
    start: (suspend (reused: Long, workers: Int) -> Unit)? = null,
    stage: ContentStage = ContentStage.VIDEO,
    trace: ((Diagnostic) -> Unit)? = null,
    stats: ConnectionStats? = null,
    details: TransferTrace? = null,
    waitForRepair: suspend (Long) -> Unit = { delay(it) },
    read: suspend BlockBuffers.(ChunkData) -> ByteArray,
) {
    val chunks = file.chunks.sortedBy { it.offset }
    var end = 0L
    var largest = 1
    for (chunk in chunks) {
        if (chunk.uncompressedLength !in 1..16777216 || chunk.compressedLength !in 1..16777216) {
            throw UserFailure("作品数据块大小异常")
        }
        if (chunk.offset != end) throw UserFailure("作品数据块不连续")
        end += chunk.uncompressedLength
        largest = maxOf(largest, chunk.compressedLength, chunk.uncompressedLength)
    }
    if (end != file.totalSize || end == 0L) throw UserFailure("作品数据块长度不符")
    val writer = Mutex()
    RandomAccessFile(target, "rw").use { out ->
        if (out.length() > end) out.setLength(end)
        val missing = out.missingChunks(chunks)
        val remaining = missing.sumOf { it.uncompressedLength.toLong() }
        var written = end - remaining
        val workers = transferWorkers(missing.size, largest)
        details?.log("${stage.label} 块数=${chunks.size} 缺块=${missing.size} 复用=${written}B 并发=$workers")
        start?.invoke(written, workers)
        // Replacing outdated blocks in place does not require a second copy of the file.
        val growth = end - out.length()
        if (growth > 0 && growth > target.parentFile!!.usableSpace - 16 * 1024 * 1024) {
            throw UserFailure("可用空间不足")
        }
        val updates = Mutex()
        var reported = written
        var parts = missing
        var round = 0
        val outages = mutableMapOf<Long, ContentNodeUnavailable>()
        while (parts.isNotEmpty()) {
            val deferred = mutableListOf<ChunkData>()
            var lastError: Exception? = null
            val before = written
            var consecutiveErrors = 0
            var next = 0
            if (round > 0) {
                waitForRepair(600L * round * round)
                trace?.invoke(Diagnostic(Event.BLOCK_REPAIR, count = parts.size))
            }
            suspend fun worker() {
                val buffers = BlockBuffers()
                while (true) {
                    currentCoroutineContext().ensureActive()
                    // Stop issuing new work during an outage. Let in-flight writes finish first.
                    val chunk = writer.withLock {
                        if (consecutiveErrors >= maxOf(2, workers) || deferred.size >= 32) null
                        else parts.getOrNull(next++)
                    } ?: return
                    val bytes = try {
                        steamRequest { buffers.read(chunk) }
                    } catch (error: Exception) {
                        details?.log("${stage.label}@${chunk.offset} 读取失败 ${TransferTrace.failure(error)} 补传轮次=$round")
                        currentCoroutineContext().ensureActive()
                        if (stage !in setOf(ContentStage.VIDEO, ContentStage.SCENE, ContentStage.WEB) ||
                            !(error is ContentNodeUnavailable && error.transient ||
                                error is CorruptContentBlock)) throw error
                        writer.withLock {
                            consecutiveErrors++
                            if (error is ContentNodeUnavailable) outages[chunk.offset] = error
                            lastError = error
                            deferred.add(chunk)
                            if (round < 2) trace?.invoke(Diagnostic(Event.BLOCK_DEFERRED, count = deferred.size))
                        }
                        continue
                    }
                    if (bytes.size != chunk.uncompressedLength) throw UserFailure("作品数据块长度不符")
                    val writeStarted = System.nanoTime()
                    val completed = writer.withLock {
                        currentCoroutineContext().ensureActive()
                        out.seek(chunk.offset)
                        try {
                            out.write(bytes)
                        } catch (e: IOException) {
                            // Holes in a sparse file may still need real disk space.
                            if (target.parentFile!!.usableSpace < bytes.size + 16 * 1024 * 1024 ||
                                e.message?.contains("ENOSPC") == true) throw UserFailure("可用空间不足")
                            throw e
                        }
                        consecutiveErrors = 0
                        outages.remove(chunk.offset)
                        written += bytes.size
                        written
                    }
                    stats?.written(System.nanoTime() - writeStarted)
                    details?.log("${stage.label}@${chunk.offset} 已写=${bytes.size}B 含排队写盘=${elapsedMs(writeStarted)}ms 累计=${completed}B")
                    updates.withLock {
                        if (completed > reported) {
                            reported = completed
                            report(completed, file.totalSize)
                        }
                    }
                }
            }
            coroutineScope {
                repeat(minOf(workers, parts.size)) { launch { worker() } }
            }
            if (deferred.isEmpty()) break
            if (next < parts.size || round == 2 || written == before && parts.size > 1) {
                // Only unresolved holes should contribute to the final error.
                throw outages.values.lastOrNull() ?: checkNotNull(lastError)
            }
            parts = deferred
            round++
        }
    }

    // Out-of-order writes keep fast nodes busy even when the first block stalls.
    val verify = FileIntegrity(file.totalSize, file.fileHash)
    target.inputStream().use { input ->
        val buffer = ByteArray(128 * 1024)
        while (true) {
            currentCoroutineContext().ensureActive()
            val count = input.read(buffer)
            if (count < 0) break
            verify.accept(verify.written, buffer, count)
        }
    }
    try {
        verify.finish()
    } catch (e: UserFailure) {
        // Never get stuck reusing a set of blocks that passed Adler32 but failed the file hash.
        if (!target.delete()) RandomAccessFile(target, "rw").use { it.setLength(0) }
        report(0L, file.totalSize)
        throw e
    }
}
