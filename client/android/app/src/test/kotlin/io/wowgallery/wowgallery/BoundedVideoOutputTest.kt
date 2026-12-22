package io.wowgallery.wowgallery

import org.junit.Assert.*
import org.junit.Test

class BoundedVideoOutputTest {
    private val owner = BoundedVideoOutputOwner("a".repeat(64), "b".repeat(64), "c".repeat(64))

    @Test fun quotaIsCheckedBeforeBackingWriteAndAllowsIndexRewrite() {
        val io = MemoryIo()
        val output = BoundedVideoOutput(owner, 8, io) { owner.processStamp }
        assertEquals(4, output.write(owner, 4, 4, byteArrayOf(1, 2, 3, 4)))
        assertEquals(8L, output.size(owner))
        assertEquals(1, output.write(owner, 0, 1, byteArrayOf(9)))
        assertEquals(8L, output.size(owner))
        assertEquals(2, io.writes)
        try {
            output.write(owner, 7, 2, byteArrayOf(1, 2))
            fail("over-limit write must fail before IO")
        } catch (error: BoundedVideoOutputException) { assertEquals("quota", error.code) }
        assertEquals(2, io.writes)
        assertEquals(8L, io.extent)
    }

    @Test fun invalidAndOverflowingRequestsNeverReachBackingIo() {
        for ((offset, size) in listOf(-1L to 1, Long.MAX_VALUE to 1, 8L to 1, 7L to Int.MAX_VALUE, 0L to -1)) {
            val io = MemoryIo()
            val output = BoundedVideoOutput(owner, 8, io) { owner.processStamp }
            try { output.write(owner, offset, size, byteArrayOf(1)); fail("invalid range") }
            catch (_: BoundedVideoOutputException) {}
            assertEquals(0, io.writes)
            assertEquals(0L, io.extent)
        }
    }

    @Test fun largeSeekUsesExtentInsteadOfIntOrCumulativeWriteAccounting() {
        val io = MemoryIo()
        val limit = (1L shl 33) + 1
        val output = BoundedVideoOutput(owner, limit, io) { owner.processStamp }
        output.write(owner, limit - 1, 1, byteArrayOf(7))
        assertEquals(limit, output.size(owner))
        output.write(owner, 0, 1, byteArrayOf(8))
        assertEquals(limit, output.size(owner))
        assertEquals(2, io.writes)
    }

    @Test fun revokeRejectsFutureIoButPreservesLocalOwnerQueryAndUnsubmittedClose() {
        val io = MemoryIo()
        val output = BoundedVideoOutput(owner, 8, io) { owner.processStamp }
        output.revoke(owner)
        assertTrue(output.snapshot(owner).revoked)
        assertFalse(io.closed)
        assertCode("revoked") { output.write(owner, 0, 1, byteArrayOf(1)) }
        assertCode("revoked") { output.read(owner, 0, 1, ByteArray(1)) }
        assertTrue(output.beginClose(owner))
        output.finishClose(owner)
        assertTrue(io.closed)
    }

    @Test fun armedCreatedFailedAndReleaseRemainUnknownUntilRealCompletion() {
        val io = MemoryIo()
        val output = BoundedVideoOutput(owner, 8, io) { owner.processStamp }
        val session = Session()
        output.arm(owner, 17, session)
        assertFalse(output.beginClose(owner))
        session.failed = true
        assertFalse(output.beginClose(owner))
        output.proxyReleased()
        assertFalse(output.beginClose(owner))
        assertFalse(io.closed)
        session.failed = false
        session.code = 1
        assertTrue(output.beginClose(owner))
        output.finishClose(owner)
        assertTrue(io.closed)
    }

    @Test fun foreignOwnerAndActualProcessChangesCannotQueryOrWrite() {
        val io = MemoryIo()
        var stamp = owner.processStamp
        val output = BoundedVideoOutput(owner, 8, io) { stamp }
        assertCode("foreign_owner") { output.snapshot(owner.copy(bindingSha256 = "d".repeat(64))) }
        assertCode("foreign_owner") { output.revoke(owner.copy(executionId = "d".repeat(64))) }
        stamp = "e".repeat(64)
        assertCode("foreign_process") { output.write(owner, 0, 1, byteArrayOf(1)) }
        assertEquals(0, io.writes)
    }

    @Test fun changedPathRevokesWritesButOriginalUnsubmittedDescriptorCanBeReleased() {
        val io = MemoryIo()
        val output = BoundedVideoOutput(owner, 8, io) { owner.processStamp }
        io.changed = true
        assertTrue(output.snapshot(owner).objectChanged)
        assertCode("object_changed") { output.write(owner, 0, 1, byteArrayOf(1)) }
        assertTrue(output.beginClose(owner))
        output.finishClose(owner)
        assertTrue(io.closed)
        assertTrue(output.snapshot(owner).objectChanged)
        assertEquals(0, io.writes)
    }

    @Test fun changedPathNeverReleasesUnknownNativeButReleasesCompletedOriginalFd() {
        val io = MemoryIo()
        val output = BoundedVideoOutput(owner, 8, io) { owner.processStamp }
        val session = Session()
        output.arm(owner, 17, session)
        io.changed = true
        assertFalse(output.beginClose(owner))
        assertFalse(io.closed)
        session.code = 0
        assertTrue(output.beginClose(owner))
        output.finishClose(owner)
        assertTrue(io.closed)
        assertTrue(output.snapshot(owner).objectChanged)
    }

    @Test fun requestLedgerRequiresExactAttemptAndNativeClosedPredecessor() {
        val ledger = BoundedVideoOutputLedger()
        val first = BoundedVideoOutputRequest(owner, "d".repeat(64), "mp4", 8, null)
        val io = MemoryIo()
        val output = BoundedVideoOutput(owner, 8, io) { owner.processStamp }
        ledger.checkNew(first)
        ledger.add(first, "e".repeat(64), output)
        assertEquals("e".repeat(64), ledger.existing(first))
        assertCode("request_conflict") { ledger.existing(first.copy(limit = 9)) }
        val next = first.copy(attemptId = "f".repeat(64), previousClosedHandle = "e".repeat(64))
        assertCode("request_conflict") { ledger.checkNew(next) }
        assertTrue(output.beginClose(owner)); output.finishClose(owner)
        assertEquals("e".repeat(64), ledger.existing(first)) // Closed tombstone remains idempotent.
        assertCode("request_conflict") { ledger.checkNew(next.copy(previousClosedHandle = null)) }
        ledger.checkNew(next)
        val successor = BoundedVideoOutput(owner, 8, MemoryIo()) { owner.processStamp }
        ledger.add(next, "1".repeat(64), successor)
        assertCode("request_conflict") { ledger.checkNew(next.copy(attemptId = "2".repeat(64))) }
        assertCode("foreign_owner") { ledger.existing(first.copy(owner = owner.copy(bindingSha256 = "3".repeat(64)))) }
    }

    @Test fun activeCapRefusesNewEndpointWithoutEvictingAnUnknownOwner() {
        val ledger = BoundedVideoOutputLedger()
        val held = mutableListOf<Pair<BoundedVideoOutputOwner, BoundedVideoOutput>>()
        repeat(16) { index ->
            val unique = index.toString(16).padStart(64, '0')
            val localOwner = owner.copy(executionId = unique)
            val request = BoundedVideoOutputRequest(localOwner, "d".repeat(64), "mkv", 8, null)
            val output = BoundedVideoOutput(localOwner, 8, MemoryIo(), "mkv") { owner.processStamp }
            ledger.add(request, unique, output)
            held.add(localOwner to output)
        }
        val next = BoundedVideoOutputRequest(owner, "f".repeat(64), "mp4", 8, null)
        assertCode("busy") { ledger.checkNew(next) }
        val first = held.first()
        assertTrue(first.second.beginClose(first.first)); first.second.finishClose(first.first)
        ledger.checkNew(next)
    }

    @Test fun emptyAndPartialBackingIoNeverPretendSuccessfulWholeRequests() {
        val io = MemoryIo()
        val output = BoundedVideoOutput(owner, 8, io) { owner.processStamp }
        io.partial = true
        assertCode("io") { output.write(owner, 0, 2, byteArrayOf(1, 2)) }
        assertCode("io") { output.read(owner, 0, 2, ByteArray(2)) }
    }

    @Test fun creatingAChildDoesNotInvalidateDirectoryButHardlinksInvalidateRegularFile() {
        val directory = BoundedVideoObjectIdentity(1, 2, 0x4000, 2)
        assertTrue(directory.sameObject(directory.copy(links = 3), false))
        assertFalse(directory.sameObject(directory.copy(inode = 3), false))
        val file = BoundedVideoObjectIdentity(1, 4, 0x8000, 1)
        assertTrue(file.sameObject(file, true))
        assertFalse(file.sameObject(file.copy(links = 2), true))
    }

    @Test fun zeroByteWriteAtQuotaDoesNotCreateAnExtentAndReadUsesActualEof() {
        val io = MemoryIo()
        val output = BoundedVideoOutput(owner, 8, io) { owner.processStamp }
        assertEquals(0, output.write(owner, 8, 0, byteArrayOf()))
        assertEquals(0L, output.size(owner))
        assertEquals(0, io.writes)
        output.write(owner, 0, 2, byteArrayOf(3, 5))
        val data = ByteArray(8)
        assertEquals(2, output.read(owner, 0, 8, data))
        assertArrayEquals(byteArrayOf(3, 5, 0, 0, 0, 0, 0, 0), data)
        assertEquals(0, output.read(owner, 8, 1, data))
    }

    @Test fun sessionProofCannotBeProbeForeignFdFaststartOrChangedArguments() {
        val base = Session().arguments()
        for (args in listOf(base.map { if (it == "17") "18" else it }, base + "fd:",
            base.dropLast(1) + listOf("-movflags", "+faststart", "fd:"), base.map { if (it == "mp4") "matroska" else it })) {
            val output = BoundedVideoOutput(owner, 8, MemoryIo()) { owner.processStamp }
            assertCode("invalid_session") { output.arm(owner, 17, Session(args)) }
        }
        val output = BoundedVideoOutput(owner, 8, MemoryIo()) { owner.processStamp }
        val session = Session()
        session.ffmpeg = false
        assertCode("invalid_session") { output.arm(owner, 17, session) }
        session.ffmpeg = true
        output.arm(owner, 17, session)
        session.code = 0
        session.args = base.map { if (it == "17") "18" else it }
        assertFalse(output.beginClose(owner))
    }

    private fun assertCode(code: String, action: () -> Any?) {
        try { action(); fail(code) } catch (error: BoundedVideoOutputException) { assertEquals(code, error.code) }
    }

    private class Session(var args: List<String> = listOf("-i", "file:/owned/video.part", "-c", "copy", "-f", "mp4", "-fd", "17", "fd:")) : BoundedVideoNativeSession {
        override val id = 1L
        var ffmpeg = true
        override val isFfmpeg get() = ffmpeg
        var code: Int? = null
        var failed = false
        override fun created() = code == null && !failed
        override fun completedReturnCode(): Int? = if (failed) null else code
        override fun arguments() = args
    }

    private class MemoryIo : BoundedVideoOutputIo {
        var extent = 0L
        var writes = 0
        var closed = false
        var changed = false
        var partial = false
        val bytes = mutableMapOf<Long, Byte>()
        override fun checkObject() { check(!changed) }
        override fun size() = extent
        override fun read(offset: Long, size: Int, data: ByteArray): Int {
            val count = minOf(size.toLong(), maxOf(0L, extent - offset)).toInt()
            repeat(count) { data[it] = bytes[offset + it] ?: 0 }
            return if (partial && count > 0) count - 1 else count
        }
        override fun write(offset: Long, size: Int, data: ByteArray): Int {
            writes++
            repeat(size) { bytes[offset + it] = data[it] }
            extent = maxOf(extent, offset + size)
            return if (partial && size > 0) size - 1 else size
        }
        override fun sync() {}
        override fun close() { closed = true }
    }
}
