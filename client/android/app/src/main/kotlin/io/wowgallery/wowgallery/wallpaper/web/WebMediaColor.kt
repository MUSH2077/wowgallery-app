/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.web
import java.util.Locale

internal object WebMediaColor {
    fun palette(pixels: IntArray): Map<String, String> {
        if (pixels.isEmpty()) {
            return mapOf(
                "primaryColor" to "#000000",
                "secondaryColor" to "#000000",
                "tertiaryColor" to "#000000",
                "textColor" to "#000000",
                "highContrastColor" to "#000000",
            )
        }
        val buckets = mutableMapOf<Int, Int>()
        for (pixel in pixels) {
            if ((pixel ushr 24) < 128) continue
            val bucket = ((pixel shr 19 and 31) shl 10) or ((pixel shr 11 and 31) shl 5) or (pixel shr 3 and 31)
            buckets[bucket] = (buckets[bucket] ?: 0) + 1
        }
        fun rgb(bucket: Int): IntArray = intArrayOf(
            (bucket shr 10 and 31) * 255 / 31, (bucket shr 5 and 31) * 255 / 31, (bucket and 31) * 255 / 31,
        )
        val sorted = buckets.entries.sortedByDescending { it.value }
        val colors = mutableListOf<IntArray>()
        for (entry in sorted) {
            val color = rgb(entry.key)
            if (colors.all { other -> color.zip(other).sumOf { (a, b) -> kotlin.math.abs(a - b) } > 72 }) {
                colors.add(color)
                if (colors.size == 3) break
            }
        }
        val primary = colors.getOrNull(0) ?: intArrayOf(0, 0, 0)
        val secondary = colors.getOrNull(1) ?: primary
        val tertiary = colors.getOrNull(2) ?: secondary
        fun luminance(color: IntArray) = color.map { value ->
            val channel = value / 255.0
            if (channel <= 0.04045) channel / 12.92 else Math.pow((channel + 0.055) / 1.055, 2.4)
        }.let { it[0] * 0.2126 + it[1] * 0.7152 + it[2] * 0.0722 }
        fun contrast(a: Double, b: Double) = (maxOf(a, b) + 0.05) / (minOf(a, b) + 0.05)
        fun hex(color: IntArray) = String.format(Locale.ROOT, "#%02X%02X%02X", color[0], color[1], color[2])
        val primaryLuminance = luminance(primary)
        val highContrast = if (contrast(primaryLuminance, 0.0) >= contrast(primaryLuminance, 1.0)) {
            intArrayOf(0, 0, 0)
        } else intArrayOf(255, 255, 255)
        val text = listOf(secondary, tertiary).firstOrNull {
            contrast(primaryLuminance, luminance(it)) >= 4.5
        } ?: highContrast
        return mapOf(
            "primaryColor" to hex(primary),
            "secondaryColor" to hex(secondary),
            "tertiaryColor" to hex(tertiary),
            "textColor" to hex(text),
            "highContrastColor" to hex(highContrast),
        )
    }
}
