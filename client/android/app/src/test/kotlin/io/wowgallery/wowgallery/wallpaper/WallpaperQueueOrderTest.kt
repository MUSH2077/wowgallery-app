package io.wowgallery.wowgallery.wallpaper

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import kotlin.random.Random

class WallpaperQueueOrderTest {
    @Test fun sequenceWrapsAndFollowsTheReorderedList() {
        val entries = listOf("a", "c", "b")
        assertEquals("c", nextQueuedWallpaper(entries, "a", emptyList(), false, true))
        assertEquals("a", nextQueuedWallpaper(entries, "b", emptyList(), false, true))
        assertEquals("a", nextQueuedWallpaper(entries, "deleted", emptyList(), false, true))
        assertNull(nextQueuedWallpaper(emptyList(), null, emptyList(), false, true))
    }

    @Test fun shuffleAvoidsRecentAndDoesNotRepeatTheOnlyOtherChoice() {
        assertEquals("c", nextQueuedWallpaper(listOf("a", "b", "c"), "a", listOf("a", "b"), true, true, Random(0)))
        assertEquals("b", nextQueuedWallpaper(listOf("a", "b"), "a", listOf("a", "b"), true, true, Random(0)))
        assertEquals("a", nextQueuedWallpaper(listOf("a"), "a", listOf("a"), true, true, Random(0)))
    }

    @Test fun moveSelectedItemsPreservesOrderAndClampsBounds() {
        val items = listOf("a", "b", "c", "d", "e")
        assertEquals(
            listOf("a", "c", "b", "e", "d"),
            moveSelectedItems(items, setOf("c", "e"), -1) { it },
        )
        assertEquals(
            listOf("a", "b", "c", "d", "e"),
            moveSelectedItems(items, setOf("a", "b"), -1) { it },
        )
        assertEquals(
            listOf("b", "a", "d", "c", "e"),
            moveSelectedItems(items, setOf("a", "c"), 1) { it },
        )
        assertEquals(
            listOf("a", "b", "c", "d", "e"),
            moveSelectedItems(items, setOf("d", "e"), 1) { it },
        )
    }
}
