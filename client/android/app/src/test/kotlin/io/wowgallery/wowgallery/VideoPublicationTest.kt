package io.wowgallery.wowgallery

import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.security.MessageDigest
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class VideoPublicationTest {
    @Test fun exactCancellationSettlesTheOriginalIncompletePendingCopy() {
        val original = request()
        var checks = 0
        assertEquals("unknown", service().prepare(original) { if (++checks > 2) throw IOException("interruption") }.phase)
        assertEquals("unknown", service().readbackExact(original).phase)
        assertEquals("cancelled", service().cancelExact(original).phase)
        assertEquals("cancelled", service().readbackExact(original).phase)
        assertTrue(media.rows.isEmpty())
        assertTrue(source.isFile)
    }

    @Test fun exactCancellationMismatchCannotDeleteOrRevealAnOwnedRow() {
        val original = request()
        service().prepare(original) {}
        val rows = media.rows.toMap()
        val result = service().cancelExact(original.copy(sha256 = "d".repeat(64)))
        assertEquals("unknown", result.phase)
        assertNull(result.uri)
        assertEquals(rows, media.rows)
        assertEquals("prepared", service().readbackExact(original).phase)
    }

    @Test fun exactCancellationNeverDeletesAlreadyPublicMedia() {
        val original = request()
        service().prepare(original) {}
        val published = service().publish(id)
        val rows = media.rows.toMap()
        assertEquals("published", service().cancelExact(original).phase)
        assertEquals(published.uri, service().readbackExact(original).uri)
        assertEquals(rows, media.rows)
    }

    @Test fun exactCancellationSettlesAReceiptBeforeInsertWithoutCreatingRows() {
        val original = request()
        var checks = 0
        assertEquals("unknown", service().prepare(original) { if (++checks == 2) throw IOException("interruption") }.phase)
        assertEquals(0, media.inserts)
        assertEquals("cancelled", service().cancelExact(original).phase)
        assertEquals(0, media.inserts)
        assertTrue(source.isFile)
    }

    @Test fun activeCopyCancellationRequiresEveryOriginalRequestField() {
        val original = request()
        val active = VideoPublicationCopyCancellation(original)
        for (wrong in listOf(original.copy(path = original.path + ".other"), original.copy(displayName = "other.mp4"),
            original.copy(mimeType = "video/webm"), original.copy(sourceFolder = "other"),
            original.copy(expectedBytes = original.expectedBytes + 1), original.copy(sha256 = "e".repeat(64)),
            original.copy(identity = id.copy(bindingSha256 = "f".repeat(64))), original.copy(identity = id.copy(executionId = "d".repeat(64))))) {
            assertFalse(active.cancelExact(wrong))
            assertFalse(active.cancelled.get())
        }
        assertTrue(active.cancelExact(original))
        assertTrue(active.cancelled.get())
    }
    @Test fun exactReadObservesOnlyTheOriginalRequest() {
        val original = request()
        assertEquals("absent", service().readbackExact(original).phase)
        assertEquals(0, media.inserts)
        assertEquals("prepared", service().prepare(original) {}.phase)
        assertEquals("prepared", service().readbackExact(original).phase)
        assertEquals(1, media.inserts)
    }

    @Test fun exactReadMismatchCannotRevealOrModifyThePublishedRow() {
        val original = request()
        service().prepare(original) {}
        service().publish(id)
        val rows = media.rows.toMap()
        for (changed in listOf(
            original.copy(path = original.path + ".changed"),
            original.copy(displayName = "Other.mp4"),
            original.copy(mimeType = "video/webm"),
            original.copy(sourceFolder = "other"),
            original.copy(expectedBytes = original.expectedBytes + 1),
            original.copy(sha256 = "d".repeat(64)),
            original.copy(identity = id.copy(bindingSha256 = "e".repeat(64)))
        )) {
            val result = service().readbackExact(changed)
            assertEquals("unknown", result.phase)
            assertNull(result.uri)
            assertEquals(rows, media.rows)
            assertEquals(1, media.inserts)
            assertEquals(1, media.publishCalls)
        }
    }

    @Test fun exactAcknowledgedReadDoesNotRequireOrReopenTheLocalInput() {
        val original = request()
        service().prepare(original) {}
        val published = service().publish(id)
        service().acknowledge(id, published.uri!!)
        assertTrue(source.delete())
        assertEquals("acknowledged", service().readbackExact(original).phase)
        assertEquals(1, media.inserts)
        assertEquals(1, media.publishCalls)
    }
    @Rule @JvmField val temporary = TemporaryFolder()
    private val owner = "io.wowgallery.wowgallery.qa"
    private val id = VideoPublicationIdentity("a".repeat(64), "b".repeat(64))
    private val bytes = byteArrayOf(1, 3, 5, 7, 9)
    private fun sha(value: ByteArray) = MessageDigest.getInstance("SHA-256").digest(value).joinToString("") { "%02x".format(it.toInt() and 255) }
    private val staging by lazy { temporary.newFolder("video-save") }
    private val source by lazy { File(staging, "complete.mp4").apply { writeBytes(bytes) } }
    private val journalRoot by lazy { temporary.newFolder("receipts") }
    private fun request() = VideoPublicationRequest(id, source.canonicalPath, "Chosen.mp4", "video/mp4", "source", bytes.size.toLong(), sha(bytes))
    private val media = FakeMedia()
    private fun service() = VideoPublication(VideoPublicationJournal(journalRoot) {}, media, staging, owner)

    private inner class FakeMedia : VideoPublicationMedia {
        val rows = linkedMapOf<String, VideoPublicationRow>()
        val content = mutableMapOf<String, ByteArray>()
        var inserts = 0
        var insertReplyLost = false
        var publishReplyLost = false
        var publishNeverApplied = false
        var publishCalls = 0
        var deleteReplyLost = false
        var refreshPendingSize = true
        var initialPendingSize: Long? = 0
        var publishAfterPendingQuery: VideoPublicationRequest? = null
        override fun findPending(request: VideoPublicationRequest) = rows.values.filter { it.pending && it.owner == owner && it.relativePath == request.pendingPath }
        override fun insert(request: VideoPublicationRequest): String {
            val uri = "content://media/external_primary/video/media/${++inserts}"
            rows[uri] = VideoPublicationRow(uri, owner, true, request.pendingPath, request.mimeType, initialPendingSize)
            content[uri] = byteArrayOf()
            if (insertReplyLost) throw IOException("insert reply lost")
            return uri
        }
        override fun query(uri: String) = rows[uri]?.also { row ->
            val request = publishAfterPendingQuery
            if (request != null && row.pending) {
                publishAfterPendingQuery = null
                rows[uri] = row.copy(pending = false, relativePath = request.finalPath)
            }
        }
        override fun openOutput(uri: String): OutputStream = object : ByteArrayOutputStream() {
            override fun close() {
                content[uri] = toByteArray()
                if (refreshPendingSize) rows[uri] = rows.getValue(uri).copy(size = size().toLong())
                super.close()
            }
        }
        override fun openInput(uri: String) = content.getValue(uri).inputStream()
        override fun publish(uri: String, request: VideoPublicationRequest) {
            publishCalls++
            if (publishNeverApplied) throw IOException("publication outcome unknown")
            rows[uri] = rows.getValue(uri).copy(pending = false, relativePath = request.finalPath,
                size = content.getValue(uri).size.toLong())
            if (publishReplyLost) throw IOException("publication reply lost")
        }
        override fun delete(row: VideoPublicationRow) {
            val current = rows.getValue(row.uri)
            check(current.pending == row.pending && current.owner == row.owner &&
                current.relativePath == row.relativePath && current.mimeType == row.mimeType)
            rows.remove(row.uri); content.remove(row.uri)
            if (deleteReplyLost) throw IOException("deletion reply lost")
        }
    }

    @Test fun prepareKeepsCompleteInputAndDoesNotPublish() {
        val receipt = service().prepare(request()) {}
        assertEquals("prepared", receipt.phase)
        assertTrue(media.rows.getValue(receipt.uri!!).pending)
        assertArrayEquals(bytes, source.readBytes())
        assertEquals("prepared", service().readback(id).phase)
    }

    @Test fun stalePendingSizeStillRequiresExactStreamBeforePublication() {
        media.refreshPendingSize = false
        val request = request()
        val prepared = service().prepare(request) {}
        assertEquals("prepared", prepared.phase)
        val uri = prepared.uri!!
        assertEquals(0L, media.rows.getValue(uri).size)
        for (invalid in listOf(bytes.copyOf(bytes.size - 1), bytes + 0, bytes.reversedArray())) {
            media.content[uri] = invalid
            assertEquals("unknown", service().readbackExact(request).phase)
            assertEquals("unknown", service().publish(id).phase)
        }
        assertEquals(0, media.publishCalls)
        media.content[uri] = bytes
        assertEquals("published", service().publish(id).phase)
        media.rows[uri] = media.rows.getValue(uri).copy(size = 0)
        assertEquals("unknown", service().readbackExact(request).phase)
    }

    @Test fun pendingWithoutSizeCanBeReadBackAndCancelledExactly() {
        media.initialPendingSize = null
        media.refreshPendingSize = false
        val request = request()
        val prepared = service().prepare(request) {}
        assertEquals("prepared", prepared.phase)
        val uri = prepared.uri!!
        assertNull(media.rows.getValue(uri).size)
        assertEquals("prepared", service().readbackExact(request).phase)
        assertEquals("cancelled", service().cancelExact(request).phase)
        assertTrue(media.rows.isEmpty())
        assertTrue(source.isFile)
    }

    @Test fun exactCancellationCannotDeleteARowPublishedDuringLookup() {
        val request = request()
        val uri = service().prepare(request) {}.uri!!
        media.publishAfterPendingQuery = request
        assertEquals("unknown", service().cancelExact(request).phase)
        assertFalse(media.rows.getValue(uri).pending)
        assertArrayEquals(bytes, media.content.getValue(uri))
    }

    @Test fun lostPublishReplyReconcilesExactUriAcrossRestartWithoutAnotherInsert() {
        val prepared = service().prepare(request()) {}
        media.publishReplyLost = true
        assertEquals("unknown", service().publish(id).phase)
        val recovered = service().readback(id)
        assertEquals("published", recovered.phase)
        assertEquals(prepared.uri, recovered.uri)
        assertEquals("published", service().prepare(request()) {}.phase)
        assertEquals(1, media.inserts)
        assertArrayEquals(bytes, source.readBytes())
    }

    @Test fun insertCrashRecoversOnlyNonceBoundPendingRowAndCanCancelIt() {
        media.insertReplyLost = true
        assertEquals("unknown", service().prepare(request()) {}.phase)
        assertEquals("unknown", service().prepare(request()) {}.phase)
        assertEquals(1, media.inserts)
        assertEquals("cancelled", service().cancel(id).phase)
        assertTrue(media.rows.isEmpty())
        assertArrayEquals(bytes, source.readBytes())
        assertEquals("cancelled", service().prepare(request()) {}.phase)
        assertEquals(1, media.inserts)
    }

    @Test fun queueAcknowledgementProtectsPublishedFileFromLateCancellation() {
        service().prepare(request()) {}
        val published = service().publish(id)
        assertEquals("acknowledged", service().acknowledge(id, published.uri!!).phase)
        assertEquals("acknowledged", service().cancel(id).phase)
        assertEquals(1, media.rows.size)
        assertArrayEquals(bytes, source.readBytes())
    }

    @Test fun acknowledgementMustUseExactPublishedUri() {
        service().prepare(request()) {}
        service().publish(id)
        assertEquals("unknown", service().acknowledge(id, "content://media/external_primary/video/media/999").phase)
        assertEquals("published", service().readback(id).phase)
    }

    @Test fun differentBindingCannotReadOrCancelOriginalExecution() {
        service().prepare(request()) {}
        val other = VideoPublicationIdentity(id.executionId, "c".repeat(64))
        assertEquals("unknown", service().readback(other).phase)
        assertEquals("unknown", service().cancel(other).phase)
        assertEquals("prepared", service().readback(id).phase)
    }

    @Test fun differentRequestCannotReplaceExistingReceipt() {
        service().prepare(request()) {}
        assertEquals("unknown", service().prepare(request().copy(displayName = "Other.mp4")) {}.phase)
        assertEquals("prepared", service().readback(id).phase)
        assertEquals(1, media.inserts)
    }

    @Test fun ownerOrNoncePathChangePreventsCancellation() {
        val prepared = service().prepare(request()) {}
        val uri = prepared.uri!!
        val original = media.rows.getValue(uri)
        media.rows[uri] = original.copy(owner = "io.other.app")
        assertEquals("unknown", service().cancel(id).phase)
        assertEquals(1, media.rows.size)
        media.rows[uri] = original.copy(relativePath = "Movies/Other/")
        assertEquals("unknown", service().cancel(id).phase)
        assertEquals(1, media.rows.size)
    }

    @Test fun changedPublishedContentCannotBeAcknowledgedOrDeleted() {
        service().prepare(request()) {}
        val published = service().publish(id)
        media.content[published.uri!!] = byteArrayOf(9, 9, 9, 9, 9)
        assertEquals("unknown", service().acknowledge(id, published.uri).phase)
        assertEquals("unknown", service().cancel(id).phase)
        assertEquals(1, media.rows.size)
    }

    @Test fun lostCancelReplyReconcilesDeletionAndKeepsInput() {
        service().prepare(request()) {}
        media.deleteReplyLost = true
        assertEquals("unknown", service().cancel(id).phase)
        assertEquals("cancelled", service().readback(id).phase)
        assertArrayEquals(bytes, source.readBytes())
    }

    @Test fun hashMismatchNeverBecomesPreparedOrPublished() {
        val wrong = request().copy(sha256 = "0".repeat(64))
        assertEquals("unknown", service().prepare(wrong) {}.phase)
        assertEquals("unknown", service().publish(id).phase)
        assertTrue(media.rows.values.single().pending)
        assertEquals("cancelled", service().cancel(id).phase)
    }

    @Test fun externalInputIsNotOpenedOrInserted() {
        val outside = temporary.newFile("outside.mp4").apply { writeBytes(bytes) }
        assertEquals("unknown", service().prepare(request().copy(path = outside.canonicalPath)) {}.phase)
        assertEquals(0, media.inserts)
        assertEquals("absent", service().readback(id).phase)
    }

    @Test fun cancellationDuringCopyNeverDeletesInputAndSettlesBeforeCleanup() {
        var checks = 0
        assertEquals("unknown", service().prepare(request()) { if (++checks > 2) throw IOException("cancel") }.phase)
        assertEquals("cancelled", service().cancel(id).phase)
        assertTrue(source.isFile)
        assertTrue(media.rows.isEmpty())
    }

    @Test fun corruptedJournalDoesNotStartASecondPublication() {
        service().prepare(request()) {}
        File(journalRoot, "${id.executionId}.receipt").writeText("broken")
        assertEquals("unknown", service().prepare(request()) {}.phase)
        assertEquals("unknown", service().cancel(id).phase)
        assertEquals(1, media.inserts)
        assertEquals(1, media.rows.size)
    }

    @Test fun missingPublishedRowIsUnresolvedAndNeverRepublished() {
        service().prepare(request()) {}
        val published = service().publish(id)
        media.rows.remove(published.uri)
        assertEquals("unknown", service().prepare(request()) {}.phase)
        assertEquals(1, media.inserts)
    }

    @Test fun unresolvedPublishWithPendingRowIsNeverAutomaticallyRetried() {
        service().prepare(request()) {}
        media.publishNeverApplied = true
        assertEquals("unknown", service().publish(id).phase)
        media.publishNeverApplied = false
        assertEquals("unknown", service().readback(id).phase)
        assertEquals("unknown", service().publish(id).phase)
        assertEquals(1, media.publishCalls)
        assertEquals("cancelled", service().cancel(id).phase)
    }

    @Test fun fullyCopiedPendingRowCanBeVerifiedAfterProcessInterruption() {
        var checks = 0
        assertEquals("unknown", service().prepare(request()) { if (++checks == 5) throw IOException("process interruption") }.phase)
        assertEquals("prepared", service().readback(id).phase)
        assertEquals(1, media.inserts)
        assertArrayEquals(bytes, source.readBytes())
    }

    @Test fun duplicateNonceRowsAreUnresolvedAndNeverBulkDeleted() {
        media.insertReplyLost = true
        service().prepare(request()) {}
        val row = media.rows.values.single()
        val duplicate = row.copy(uri = "content://media/external_primary/video/media/999")
        media.rows[duplicate.uri] = duplicate
        assertEquals("unknown", service().readback(id).phase)
        assertEquals("unknown", service().cancel(id).phase)
        assertEquals(2, media.rows.size)
        assertEquals(1, media.inserts)
    }

    @Test fun originalPendingPathOrphanCannotClaimAnotherOwnersRow() {
        media.insertReplyLost = true
        service().prepare(request()) {}
        val row = media.rows.values.single()
        media.rows[row.uri] = row.copy(owner = "another.package")
        assertEquals("unknown", service().cancel(id).phase)
        assertEquals(1, media.rows.size)
        assertEquals("another.package", media.rows.values.single().owner)
    }
}
