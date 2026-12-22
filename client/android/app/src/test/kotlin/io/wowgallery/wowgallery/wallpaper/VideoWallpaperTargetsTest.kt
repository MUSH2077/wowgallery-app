package io.wowgallery.wowgallery.wallpaper

import org.junit.Assert.assertEquals
import org.junit.Test

class VideoWallpaperTargetsTest {
    @Test fun cancelledPreviewCannotReplaceActiveVideo() {
        assertEquals(0, videoWallpaperTargets(false, 0, 0, 1))
    }

    @Test fun restoredCallerRequiresEvidenceOfAnAppliedTarget() {
        assertEquals(0, videoWallpaperTargets(null, 1, 0, 1))
        assertEquals(1, videoWallpaperTargets(null, 1, 1, 1))
    }

    @Test fun confirmedLockScreenDoesNotReplaceHome() {
        assertEquals(2, videoWallpaperTargets(true, 2, 0, 3))
    }

    @Test fun olderPickerCanConfirmWithoutAnApplyCallback() {
        assertEquals(1, videoWallpaperTargets(true, 0, 1, 1))
        assertEquals(1, videoWallpaperTargets(true, 0, 0, 1))
        assertEquals(0, videoWallpaperTargets(true, 0, 0, 3))
    }
}
