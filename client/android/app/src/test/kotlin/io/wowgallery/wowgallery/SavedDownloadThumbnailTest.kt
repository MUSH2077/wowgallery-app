package io.wowgallery.wowgallery

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SavedDownloadThumbnailTest {
    @Test
    fun acceptsMatchingLegacyMediaOnlyInPublishedAppFolders() {
        assertTrue(matchesLegacySavedThumbnail("saved.png", "image/png", "Pictures/WowGallery/fixture/", "saved.png", "image/png"))
        assertTrue(matchesLegacySavedThumbnail("saved.mp4", "video/mp4", "Movies/WowGallery/", "saved.mp4", "video/mp4"))
        assertFalse(matchesLegacySavedThumbnail("saved.png", "image/png", "Pictures/WowGalleryCopy/", "saved.png", "image/png"))
        assertFalse(matchesLegacySavedThumbnail("saved.png", "image/png", "DCIM/Camera/", "saved.png", "image/png"))
        assertFalse(matchesLegacySavedThumbnail("saved.png", "image/png", "Pictures/WowGallery/", "other.png", "image/png"))
        assertFalse(matchesLegacySavedThumbnail("saved.png", "image/png", "Pictures/WowGallery/", "saved.png", "image/jpeg"))
        assertFalse(matchesLegacySavedThumbnail("saved.mp4", "video/mp4", "Movies/WowGallery/Pending/", "saved.mp4", "video/mp4"))
        assertFalse(matchesLegacySavedThumbnail("saved.zip", "application/zip", "Download/WowGallery/", "saved.zip", "application/zip"))
    }
}
