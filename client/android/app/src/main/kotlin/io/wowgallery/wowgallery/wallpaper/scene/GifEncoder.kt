/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.scene
import java.io.ByteArrayOutputStream

internal object GifEncoder {
    private const val MAX_EDGE = 160
    private const val CLEAR = 256
    private const val END = 257

    fun encode(width: Int, height: Int, argb: IntArray): ByteArray {
        require(width > 0 && height > 0 && width.toLong() * height == argb.size.toLong())
        val scale = minOf(1.0, MAX_EDGE.toDouble() / maxOf(width, height))
        val outputWidth = (width * scale).toInt().coerceAtLeast(1)
        val outputHeight = (height * scale).toInt().coerceAtLeast(1)
        val pixels = ByteArray(outputWidth * outputHeight) { index ->
            val x = index % outputWidth
            val y = index / outputWidth
            val sourceX = (x * width / outputWidth).coerceAtMost(width - 1)
            val sourceY = (y * height / outputHeight).coerceAtMost(height - 1)
            paletteIndex(argb[sourceY * width + sourceX])
        }
        val out = ByteArrayOutputStream(pixels.size + 1024)
        out.write("GIF89a".toByteArray(Charsets.US_ASCII))
        out.write(short(outputWidth))
        out.write(short(outputHeight))
        out.write(0xf7)
        out.write(0)
        out.write(0)
        writePalette(out)
        out.write(byteArrayOf(0x21, 0xf9.toByte(), 4, 0, 0, 0, 0, 0))
        out.write(0x2c)
        out.write(short(0))
        out.write(short(0))
        out.write(short(outputWidth))
        out.write(short(outputHeight))
        out.write(0)
        out.write(8)
        writeSubBlocks(out, lzw(pixels))
        out.write(0x3b)
        return out.toByteArray()
    }

    private fun paletteIndex(color: Int): Byte {
        val alpha = color ushr 24
        val red = ((color ushr 16 and 255) * alpha + 32 * (255 - alpha)) / 255
        val green = ((color ushr 8 and 255) * alpha + 32 * (255 - alpha)) / 255
        val blue = ((color and 255) * alpha + 32 * (255 - alpha)) / 255
        return (((red ushr 5) shl 5) or ((green ushr 5) shl 2) or (blue ushr 6)).toByte()
    }

    private fun writePalette(out: ByteArrayOutputStream) {
        for (index in 0..255) {
            val red = (index ushr 5) * 255 / 7
            val green = (index ushr 2 and 7) * 255 / 7
            val blue = (index and 3) * 255 / 3
            out.write(red)
            out.write(green)
            out.write(blue)
        }
    }

    private fun lzw(pixels: ByteArray): ByteArray {
        val output = ByteArrayOutputStream()
        var buffer = 0
        var bufferedBits = 0
        var codeSize = 9
        var nextCode = 258
        var dictionary = HashMap<Int, Int>()

        fun emit(code: Int) {
            buffer = buffer or (code shl bufferedBits)
            bufferedBits += codeSize
            while (bufferedBits >= 8) {
                output.write(buffer and 255)
                buffer = buffer ushr 8
                bufferedBits -= 8
            }
        }

        fun reset() {
            dictionary = HashMap()
            codeSize = 9
            nextCode = 258
        }

        emit(CLEAR)
        var prefix = pixels[0].toInt() and 255
        for (position in 1 until pixels.size) {
            val value = pixels[position].toInt() and 255
            val key = (prefix shl 8) or value
            val found = dictionary[key]
            if (found != null) {
                prefix = found
                continue
            }
            emit(prefix)
            if (nextCode < 4096) {
                dictionary[key] = nextCode++
                // The decoder creates this entry after reading the next code,
                // so it grows its code width one emitted code later.
                if (nextCode > 1 shl codeSize && codeSize < 12) codeSize++
            } else {
                emit(CLEAR)
                reset()
            }
            prefix = value
        }
        emit(prefix)
        emit(END)
        if (bufferedBits > 0) output.write(buffer and 255)
        return output.toByteArray()
    }

    private fun writeSubBlocks(out: ByteArrayOutputStream, bytes: ByteArray) {
        var offset = 0
        while (offset < bytes.size) {
            val size = minOf(255, bytes.size - offset)
            out.write(size)
            out.write(bytes, offset, size)
            offset += size
        }
        out.write(0)
    }

    private fun short(value: Int) = byteArrayOf(value.toByte(), (value ushr 8).toByte())
}
