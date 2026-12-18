package io.wowgallery.wowgallery.wallpaper

import kotlin.random.Random

/** Selection adapted from the MIT-licensed Wowpaper Engine rotation queue. */
internal fun nextQueuedWallpaper(
    entries: List<String>,
    last: String?,
    recent: List<String>,
    shuffle: Boolean,
    avoidRecent: Boolean,
    random: Random = Random.Default,
): String? {
    if (entries.isEmpty()) return null
    if (!shuffle) return entries[(entries.indexOf(last) + 1) % entries.size]
    if (!avoidRecent) return entries.random(random)
    val fresh = entries.filterNot(recent::contains)
    return fresh.ifEmpty { entries.filter { it != last } }.ifEmpty { entries }.random(random)
}

/**
 * Shifts all items whose key is in [selectedKeys] one slot earlier ([direction] = -1)
 * or later ([direction] = 1) while preserving relative order and refusing to overflow
 * past list bounds.
 */
internal fun <T> moveSelectedItems(
    items: List<T>,
    selectedKeys: Set<String>,
    direction: Int,
    keyOf: (T) -> String,
): List<T> {
    if (items.size < 2 || selectedKeys.isEmpty() || direction !in setOf(-1, 1)) return items
    val result = items.toMutableList()
    if (direction < 0) {
        for (i in 1 until result.size) {
            if (keyOf(result[i]) in selectedKeys && keyOf(result[i - 1]) !in selectedKeys) {
                val moved = result.removeAt(i)
                result.add(i - 1, moved)
            }
        }
    } else {
        for (i in result.size - 2 downTo 0) {
            if (keyOf(result[i]) in selectedKeys && keyOf(result[i + 1]) !in selectedKeys) {
                val moved = result.removeAt(i)
                result.add(i + 1, moved)
            }
        }
    }
    return result
}
