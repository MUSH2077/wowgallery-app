package io.wowgallery.wowgallery

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.UUID
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SavedDownloadStagingIoTest {
    @Rule @JvmField val temporary = TemporaryFolder()

    private val qaPackage = "io.wowgallery.wowgallery.qa"
    private val normalPackage = "io.wowgallery.wowgallery"
    private val bytes = byteArrayOf(71, 82, 69, 69, 78)

    @Before fun recordOwnedFixtureRoot() {
        println("SAVED_DOWNLOAD_STAGING_FIXTURE ${temporary.root.toURI()}")
    }

    // A null parent passed to File(parent, child) would use the working directory.
    private fun File.requiredParent(): File =
        checkNotNull(parentFile) { "Expected a staging directory for $name" }

    private fun sentinel(path: File): File {
        val parent = path.requiredParent()
        check(parent.mkdirs() || parent.isDirectory)
        path.writeBytes(bytes)
        return path
    }

    private fun copy(
        owner: SavedDownloadStagingIo,
        live: Collection<File> = emptyList(),
    ): File = owner.copy(UUID.randomUUID().toString(), live) { bytes.inputStream() }

    @Test fun qaCopyLeavesLegacySentinelUnchanged() {
        val legacy = File(temporary.root, "saved-download-share")
        val retained = sentinel(File(legacy, "old-copy"))
        val owner = SavedDownloadStagingIo(temporary.root, qaPackage)

        val actual = copy(owner)

        assertArrayEquals(bytes, actual.readBytes())
        assertNotEquals(
            "QA_STAGE_COPY_MUST_USE_PRIVATE_SCOPE",
            legacy.canonicalFile,
            actual.requiredParent().canonicalFile,
        )
        assertTrue("QA_STAGE_LEGACY_COPY_MUST_REMAIN", retained.isFile)
        assertArrayEquals(bytes, retained.readBytes())
        assertEquals(listOf("old-copy"), legacy.listFiles()!!.map { it.name }.sorted())
    }

    @Test fun qaNewOwnerLeavesPreviousOwnerFilesUntouched() {
        val firstOwner = SavedDownloadStagingIo(temporary.root, qaPackage)
        val first = copy(firstOwner)
        val secondOwner = SavedDownloadStagingIo(temporary.root, qaPackage)

        val second = copy(secondOwner)

        assertArrayEquals(bytes, second.readBytes())
        assertTrue("QA_STAGE_NEW_OWNER_MUST_RETAIN_PREVIOUS_COPY", first.isFile)
        assertArrayEquals(bytes, first.readBytes())
        assertNotEquals(first.requiredParent().canonicalFile, second.requiredParent().canonicalFile)
    }

    @Test fun sameOwnerPrunesOnlyItsOwnOrphans() {
        val owner = SavedDownloadStagingIo(temporary.root, qaPackage)
        val active = copy(owner)
        val orphan = sentinel(File(active.requiredParent(), "own-orphan"))
        val legacy = sentinel(File(temporary.root, "saved-download-share/legacy-copy"))
        val previousOwner = sentinel(File(temporary.root, "saved-download-share-qa/previous-owner/old-copy"))

        val next = copy(owner, listOf(active))

        assertArrayEquals(bytes, next.readBytes())
        assertEquals(active.requiredParent().canonicalFile, next.requiredParent().canonicalFile)
        assertArrayEquals(bytes, active.readBytes())
        assertFalse(orphan.exists())
        assertTrue("QA_STAGE_PRUNE_MUST_RETAIN_LEGACY_COPY", legacy.isFile)
        assertArrayEquals(bytes, legacy.readBytes())
        assertArrayEquals(bytes, previousOwner.readBytes())
    }

    @Test fun releaseDeletesOnlyExactCopiedFile() {
        val owner = SavedDownloadStagingIo(temporary.root, qaPackage)
        val first = copy(owner)
        val second = copy(owner, listOf(first))
        val legacy = sentinel(File(temporary.root, "saved-download-share/legacy-copy"))
        val previousOwner = sentinel(File(temporary.root, "saved-download-share-qa/previous-owner/old-copy"))

        owner.discard(first)

        assertFalse(first.exists())
        assertArrayEquals(bytes, second.readBytes())
        assertArrayEquals(bytes, legacy.readBytes())
        assertArrayEquals(bytes, previousOwner.readBytes())
    }

    @Test fun normalIdentityPreservesLegacyBehavior() {
        val legacy = File(temporary.root, "saved-download-share")
        val active = sentinel(File(legacy, "live-copy"))
        val orphan = sentinel(File(legacy, "orphan"))
        val owner = SavedDownloadStagingIo(temporary.root, normalPackage)

        val actual = copy(owner, listOf(active))

        assertEquals(legacy.canonicalFile, actual.requiredParent().canonicalFile)
        assertArrayEquals(bytes, actual.readBytes())
        assertArrayEquals(bytes, active.readBytes())
        assertFalse(orphan.exists())
    }

    @Test fun qaIdentityMustMatchExactly() {
        val variants = listOf(normalPackage, "$qaPackage.extra", "prefix.$qaPackage",
            "$qaPackage-prefix", "$normalPackage.benchmark")
        for ((index, identity) in variants.withIndex()) {
            val root = temporary.newFolder("identity-$index")
            val actual = copy(SavedDownloadStagingIo(root, identity))
            assertEquals(
                identity,
                File(root, "saved-download-share").canonicalFile,
                actual.requiredParent().canonicalFile,
            )
            assertArrayEquals(bytes, actual.readBytes())
        }
        val root = temporary.newFolder("exact-qa")
        val actual = copy(SavedDownloadStagingIo(root, qaPackage))
        assertArrayEquals(bytes, actual.readBytes())
        assertNotEquals(
            "QA_STAGE_EXACT_IDENTITY_MUST_BE_ISOLATED",
            File(root, "saved-download-share").canonicalFile,
            actual.requiredParent().canonicalFile,
        )
    }

    @Test fun copyFailureRemovesOnlyItsPartialOutput() {
        val owner = SavedDownloadStagingIo(temporary.root, qaPackage)
        val active = copy(owner)
        val legacy = sentinel(File(temporary.root, "saved-download-share/legacy-copy"))
        val previousOwner = sentinel(File(temporary.root, "saved-download-share-qa/previous-owner/old-copy"))
        val failure = IOException("controlled input failure after bytes")
        val token = UUID.randomUUID().toString()
        var closed = false
        val input = object : InputStream() {
            private var offset = 0
            override fun read(): Int {
                if (offset == bytes.size) throw failure
                return bytes[offset++].toInt() and 0xff
            }
            override fun close() { closed = true }
        }

        try {
            owner.copy(token, listOf(active)) { input }
            fail("Copy must propagate its original input error")
        } catch (error: IOException) {
            assertSame(failure, error)
        }

        assertTrue(closed)
        assertFalse(File(active.requiredParent(), token).exists())
        assertArrayEquals(bytes, active.readBytes())
        assertTrue("QA_STAGE_FAILED_COPY_MUST_RETAIN_LEGACY_COPY", legacy.isFile)
        assertArrayEquals(bytes, legacy.readBytes())
        assertArrayEquals(bytes, previousOwner.readBytes())
    }

    @Test fun constructorDoesNotTouchLegacyDirectory() {
        val legacy = sentinel(File(temporary.root, "saved-download-share/legacy-copy"))
        val before = temporary.root.walkTopDown().map { it.relativeTo(temporary.root).path }.toList()

        SavedDownloadStagingIo(temporary.root, qaPackage)

        assertEquals(before, temporary.root.walkTopDown().map { it.relativeTo(temporary.root).path }.toList())
        assertArrayEquals(bytes, legacy.readBytes())
    }

    // BEGIN APPROVED STAGING FAILURE GUARDS
    @Test fun nullSourceKeepsLiveAndLegacyCopies() {
        val owner = SavedDownloadStagingIo(temporary.root, qaPackage)
        val active = copy(owner)
        val legacy = sentinel(File(temporary.root, "saved-download-share/legacy-copy"))
        val token = UUID.randomUUID().toString()

        try {
            owner.copy(token, listOf(active)) { null }
            fail("A missing source must not create a staged copy")
        } catch (_: SecurityException) { }

        assertFalse(File(active.requiredParent(), token).exists())
        assertArrayEquals(bytes, active.readBytes())
        assertArrayEquals(bytes, legacy.readBytes())
    }

    @Test fun unusableQaParentFailsBeforeOpeningSource() {
        val legacy = sentinel(File(temporary.root, "saved-download-share/legacy-copy"))
        val blockedParent = sentinel(File(temporary.root, "saved-download-share-qa"))
        val owner = SavedDownloadStagingIo(temporary.root, qaPackage)
        var opened = false

        try {
            owner.copy(UUID.randomUUID().toString(), emptyList()) {
                opened = true
                bytes.inputStream()
            }
            fail("An unusable private parent must not fall back to the legacy directory")
        } catch (error: IOException) {
            assertEquals("QA staging directory unavailable", error.message)
        }

        assertFalse(opened)
        assertArrayEquals(bytes, legacy.readBytes())
        assertArrayEquals(bytes, blockedParent.readBytes())
        assertEquals(listOf("saved-download-share", "saved-download-share-qa"),
            temporary.root.listFiles()!!.map { it.name }.sorted())
    }

    @Test fun sourceOpenFailureKeepsItsIdentityAndOtherCopies() {
        val owner = SavedDownloadStagingIo(temporary.root, qaPackage)
        val active = copy(owner)
        val legacy = sentinel(File(temporary.root, "saved-download-share/legacy-copy"))
        val previousOwner = sentinel(File(temporary.root, "saved-download-share-qa/previous-owner/old-copy"))
        val failure = SecurityException("controlled access revocation")
        val token = UUID.randomUUID().toString()
        var opened = 0

        try {
            owner.copy(token, listOf(active)) {
                opened++
                throw failure
            }
            fail("Source access failure must be propagated")
        } catch (error: SecurityException) {
            assertSame(failure, error)
        }

        assertEquals(1, opened)
        assertTrue(active.canonicalPath.startsWith(temporary.root.canonicalPath + File.separator))
        assertFalse(File(active.requiredParent(), token).exists())
        assertArrayEquals(bytes, active.readBytes())
        assertArrayEquals(bytes, legacy.readBytes())
        assertArrayEquals(bytes, previousOwner.readBytes())
    }
    @Test fun normalOutputFailureClosesSourceAndPreservesBlockedDirectory() {
        val blocked = sentinel(File(temporary.root, "saved-download-share"))
        val owner = SavedDownloadStagingIo(temporary.root, normalPackage)
        var closed = false
        val input = object : InputStream() {
            override fun read(): Int = throw AssertionError("Unavailable output must fail before reading")
            override fun close() { closed = true }
        }

        try {
            owner.copy(UUID.randomUUID().toString(), emptyList()) { input }
            fail("An unavailable legacy output must fail without replacing it")
        } catch (_: IOException) { }

        assertTrue(closed)
        assertArrayEquals(bytes, blocked.readBytes())
        assertEquals(listOf("saved-download-share"), temporary.root.listFiles()!!.map { it.name })
    }
    // END APPROVED STAGING FAILURE GUARDS
}
