/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.scene
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

internal object TexConverter {
    private const val HEADER_MAGIC_SIZE = 9
    private const val MAX_PIXELS = 8_500_000L
    private const val MAX_MIP_BYTES = 64 shl 20
    internal const val MAX_INPUT_BYTES = 64 shl 20
    private val supportedImageFormats = setOf(2, 13, 25, 35)
    private data class Mip(
        val width: Int,
        val height: Int,
        val compression: Int,
        val unpackedSize: Int,
        val bytes: ByteArray,
    )

    private data class Texture(
        val format: Int,
        val freeImageFormat: Int,
        val flags: Int,
        val width: Int,
        val height: Int,
        val originalWidth: Int,
        val originalHeight: Int,
        val averageColor: Int,
        val imageCount: Int,
        val frameIndex: Int,
        val video: Int,
        val mips: List<Mip>,
    )

    fun convert(bytes: ByteArray, reduction: Int = 2): ByteArray {
        require(reduction in setOf(1, 2, 4, 8)) { "Invalid texture reduction" }
        require(bytes.size <= MAX_INPUT_BYTES) { "Texture is too large" }
        val texture = parse(bytes)
        if (texture.freeImageFormat >= 0 &&
            texture.freeImageFormat !in supportedImageFormats &&
            !looksLikeBitmap(texture.mips.first().bytes)
        ) {
            throw IllegalArgumentException("Unsupported FreeImage format")
        }
        if (texture.freeImageFormat < 0 &&
            texture.format in setOf(5, 8, 9)) {
            return write(texture, texture.format, texture.width, texture.height, texture.mips.first())
        }
        require(texture.format in setOf(0, 1, 4, 6, 7) ||
            texture.freeImageFormat >= 0) { "Unsupported texture format" }
        val source = texture.mips.first()
        val decoded = requireNotNull(decodePixels(texture.format, texture.freeImageFormat, source)) {
            "Invalid or unsupported color texture payload"
        }
        val width = (source.width / reduction).coerceAtLeast(1)
        val height = (source.height / reduction).coerceAtLeast(1)
        val scaled = downsample(decoded, source.width, source.height, width, height)
        val output = Mip(width, height, 1, scaled.size, scaled)
        return write(texture, 0, texture.width, texture.height, output)
    }

    private fun parse(bytes: ByteArray): Texture {
        return DataInputStream(ByteArrayInputStream(bytes)).use { input ->
            require(input.readMagic() == "TEXV0005\u0000")
            require(input.readMagic() == "TEXI0001\u0000")
            val format = input.readIntLE()
            val flags = input.readIntLE()
            val width = input.readIntLE()
            val height = input.readIntLE()
            val originalWidth = input.readIntLE()
            val originalHeight = input.readIntLE()
            val average = input.readIntLE()
            require(width in 1..16384 && height in 1..16384)
            require(originalWidth in 1..16384 && originalHeight in 1..16384)
            val containerMagic = input.readMagic()
            require(containerMagic.matches(Regex("TEXB000[1-4]\u0000"))) {
                "Unsupported texture container"
            }
            val version = containerMagic.substring(7, 8).toInt()
            val imageCount = input.readIntLE()
            require(imageCount in 1..32) { "Invalid texture image count" }
            val freeImageFormat = if (version >= 3) input.readIntLE() else -1
            val video = if (version == 4) input.readIntLE() else 0
            require(video == 0) { "Video textures are unsupported" }
            var selectedMip: Mip? = null
            repeat(imageCount) { image ->
                val mipCount = input.readIntLE()
                require(mipCount in 1..32)
                repeat(mipCount) { index ->
                    val mipWidth = input.readIntLE()
                    val mipHeight = input.readIntLE()
                    require(mipWidth in 1..16384 && mipHeight in 1..16384)
                    val compression = if (version == 1) 0 else input.readIntLE()
                    val unpackedSize = input.readIntLE()
                    val compressedSize = if (version == 1) unpackedSize else input.readIntLE()
                    require(compression in 0..1) { "Unsupported texture compression" }
                    require(compressedSize in 1..MAX_MIP_BYTES)
                    val effectiveUnpackedSize = if (compression == 0 && unpackedSize == 0) {
                        compressedSize
                    } else {
                        unpackedSize
                    }
                    require(effectiveUnpackedSize in 1..MAX_MIP_BYTES)
                    require(compressedSize <= input.available())
                    require(compression != 0 || unpackedSize == 0 || compressedSize == unpackedSize) {
                        "Invalid uncompressed texture size"
                    }
                    expectedPayloadSize(format, freeImageFormat, mipWidth, mipHeight)?.let {
                        require(effectiveUnpackedSize == it) { "Invalid texture payload size" }
                    }
                    val keep = image == 0 && selectedMip == null &&
                        mipWidth.toLong() * mipHeight <= MAX_PIXELS
                    val packed = if (keep) {
                        ByteArray(compressedSize).also(input::readFully)
                    } else {
                        require(input.skipBytes(compressedSize) == compressedSize)
                        byteArrayOf()
                    }
                    if (keep) {
                        val raw = if (compression == 0) packed else Lz4Block.decompress(packed, effectiveUnpackedSize)
                        require(raw.size == effectiveUnpackedSize)
                        selectedMip = Mip(mipWidth, mipHeight, 1, raw.size, raw)
                    }
                }
            }
            require(input.available() == 0)
            Texture(
                format, freeImageFormat, flags, width, height, originalWidth, originalHeight, average,
                imageCount, -1, video, listOf(requireNotNull(selectedMip) {
                    "Texture has no mip within pixel limit"
                }),
            )
        }
    }

    private fun expectedPayloadSize(format: Int, freeImageFormat: Int, width: Int, height: Int): Int? {
        if (freeImageFormat >= 0) return null
        val size = when (format) {
            0 -> width.toLong() * height * 4
            1 -> width.toLong() * height * 3
            4, 5, 6 -> ((width + 3L) / 4) * ((height + 3L) / 4) * 16
            7 -> ((width + 3L) / 4) * ((height + 3L) / 4) * 8
            8 -> width.toLong() * height * 2
            9 -> width.toLong() * height
            else -> throw IllegalArgumentException("Unsupported texture format")
        }
        require(size <= MAX_MIP_BYTES) { "Texture mip is too large" }
        return size.toInt()
    }

    private fun decodePixels(format: Int, freeImageFormat: Int, mip: Mip): ByteArray? {
        val expected = mip.width.toLong() * mip.height * 4
        if (expected > Int.MAX_VALUE) return null
        val raw = mip.bytes
        if (freeImageFormat >= 0) {
            return decodeImage(raw, mip.width, mip.height)
        }
        return when (format) {
            0 -> raw.takeIf { it.size == expected.toInt() }
            1 -> decodeRgb888(raw, mip.width, mip.height)
            4 -> decodeDxt(raw, mip.width, mip.height, Dxt.DXT5)
            6 -> decodeDxt(raw, mip.width, mip.height, Dxt.DXT3)
            7 -> decodeDxt(raw, mip.width, mip.height, Dxt.DXT1)
            else -> null
        }
    }

    private fun decodeImage(bytes: ByteArray, expectedWidth: Int, expectedHeight: Int): ByteArray? {
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return null
        return bitmap.usePixels { source, width, height ->
            if (width != expectedWidth || height != expectedHeight) return@usePixels null
            val pixels = IntArray(width * height)
            source.getPixels(pixels, 0, width, 0, 0, width, height)
            ByteArray(pixels.size * 4).also { out ->
                pixels.forEachIndexed { index, argb ->
                    val offset = index * 4
                    out[offset] = (argb ushr 16).toByte()
                    out[offset + 1] = (argb ushr 8).toByte()
                    out[offset + 2] = argb.toByte()
                    out[offset + 3] = (argb ushr 24).toByte()
                }
            }
        }
    }

    private fun looksLikeBitmap(bytes: ByteArray): Boolean =
        bytes.startsWith(byteArrayOf(0x89.toByte(), 0x50, 0x4e, 0x47)) ||
            bytes.startsWith(byteArrayOf(0xff.toByte(), 0xd8.toByte(), 0xff.toByte())) ||
            bytes.startsWith("GIF".toByteArray()) ||
            bytes.startsWith("RIFF".toByteArray()) && bytes.size >= 12 &&
            bytes.copyOfRange(8, 12).contentEquals("WEBP".toByteArray()) ||
            bytes.startsWith("BM".toByteArray())

    private fun ByteArray.startsWith(prefix: ByteArray): Boolean =
        size >= prefix.size && prefix.indices.all { this[it] == prefix[it] }

    private fun Bitmap.usePixels(block: (Bitmap, Int, Int) -> ByteArray?): ByteArray? =
        try {
            block(this, width, height)
        } finally {
            recycle()
        }

    private enum class Dxt { DXT1, DXT3, DXT5 }

    private fun decodeRgb888(input: ByteArray, width: Int, height: Int): ByteArray? {
        if (input.size != width * height * 3) return null
        return ByteArray(width * height * 4).also { output ->
            for (index in 0 until width * height) {
                val source = index * 3
                val target = index * 4
                output[target] = input[source]
                output[target + 1] = input[source + 1]
                output[target + 2] = input[source + 2]
                output[target + 3] = 0xff.toByte()
            }
        }
    }

    private fun decodeDxt(input: ByteArray, width: Int, height: Int, type: Dxt): ByteArray? {
        val blockBytes = if (type == Dxt.DXT1) 8 else 16
        val blocksX = (width + 3) / 4
        val blocksY = (height + 3) / 4
        if (input.size != blocksX * blocksY * blockBytes) return null
        val output = ByteArray(width * height * 4)
        var cursor = 0
        for (blockY in 0 until blocksY) for (blockX in 0 until blocksX) {
            val alpha = when (type) {
                Dxt.DXT1 -> null
                Dxt.DXT3 -> decodeDxt3Alpha(input, cursor).also { cursor += 8 }
                Dxt.DXT5 -> decodeDxt5Alpha(input, cursor).also { cursor += 8 }
            }
            val colorOffset = cursor
            val color0 = u16(input, cursor)
            val color1 = u16(input, cursor + 2)
            val colors = colors(color0, color1, type == Dxt.DXT1)
            val indices = u32(input, cursor + 4)
            cursor += 8
            for (pixel in 0 until 16) {
                val x = blockX * 4 + pixel % 4
                val y = blockY * 4 + pixel / 4
                if (x >= width || y >= height) continue
                val color = colors[((indices ushr (pixel * 2)) and 3).toInt()]
                val a = alpha?.get(pixel) ?: color[3]
                val target = (y * width + x) * 4
                output[target] = color[0].toByte()
                output[target + 1] = color[1].toByte()
                output[target + 2] = color[2].toByte()
                output[target + 3] = a.toByte()
            }
            check(cursor == colorOffset + 8)
        }
        return output
    }

    private fun decodeDxt3Alpha(input: ByteArray, offset: Int): IntArray {
        val bits = u64(input, offset)
        return IntArray(16) { pixel -> (((bits ushr (pixel * 4)) and 15) * 17).toInt() }
    }

    private fun decodeDxt5Alpha(input: ByteArray, offset: Int): IntArray {
        val a0 = input[offset].toInt() and 0xff
        val a1 = input[offset + 1].toInt() and 0xff
        val bits = u48(input, offset + 2)
        val table = IntArray(8)
        table[0] = a0
        table[1] = a1
        if (a0 > a1) {
            for (index in 1..6) table[index + 1] = ((7 - index) * a0 + index * a1) / 7
        } else {
            for (index in 1..4) table[index + 1] = ((5 - index) * a0 + index * a1) / 5
            table[6] = 0
            table[7] = 255
        }
        return IntArray(16) { pixel -> table[((bits ushr (pixel * 3)) and 7).toInt()] }
    }

    private fun colors(first: Int, second: Int, allowTransparent: Boolean): Array<IntArray> {
        fun color(value: Int): IntArray {
            val red = (value ushr 11) and 31
            val green = (value ushr 5) and 63
            val blue = value and 31
            return intArrayOf(red * 255 / 31, green * 255 / 63, blue * 255 / 31, 255)
        }
        val a = color(first)
        val b = color(second)
        val result = arrayOf(a, b, IntArray(4), IntArray(4))
        if (allowTransparent && first <= second) {
            for (channel in 0..2) result[2][channel] = (a[channel] + b[channel]) / 2
            result[2][3] = 255
            result[3][3] = 0
        } else {
            for (channel in 0..2) {
                result[2][channel] = (2 * a[channel] + b[channel]) / 3
                result[3][channel] = (a[channel] + 2 * b[channel]) / 3
            }
            result[2][3] = 255
            result[3][3] = 255
        }
        return result
    }

    private fun downsample(input: ByteArray, sourceWidth: Int, sourceHeight: Int, width: Int, height: Int): ByteArray {
        if (width == sourceWidth && height == sourceHeight) return input
        val output = ByteArray(width * height * 4)
        for (y in 0 until height) for (x in 0 until width) {
            val left = x * sourceWidth / width
            val right = ((x + 1) * sourceWidth / width).coerceAtLeast(left + 1)
            val top = y * sourceHeight / height
            val bottom = ((y + 1) * sourceHeight / height).coerceAtLeast(top + 1)
            val count = (right - left) * (bottom - top)
            for (channel in 0..3) {
                var sum = 0
                for (sy in top until bottom) for (sx in left until right) {
                    sum += input[(sy * sourceWidth + sx) * 4 + channel].toInt() and 0xff
                }
                output[(y * width + x) * 4 + channel] = (sum / count).toByte()
            }
        }
        return output
    }

    private fun write(texture: Texture, format: Int, width: Int, height: Int, mip: Mip): ByteArray {
        val compressed = if (format in setOf(0, 5, 8, 9)) Lz4Block.compress(mip.bytes) else mip.bytes
        val output = ByteArrayOutputStream(compressed.size + 128)
        DataOutputStream(output).use { out ->
            out.writeMagic("TEXV0005\u0000")
            out.writeMagic("TEXI0001\u0000")
            out.writeIntLE(format)
            out.writeIntLE(texture.flags)
            out.writeIntLE(width)
            out.writeIntLE(height)
            out.writeIntLE(texture.originalWidth)
            out.writeIntLE(texture.originalHeight)
            out.writeIntLE(texture.averageColor)
            out.writeMagic("TEXB0004\u0000")
            out.writeIntLE(1)
            out.writeIntLE(-1)
            out.writeIntLE(0)
            out.writeIntLE(1)
            out.writeIntLE(mip.width)
            out.writeIntLE(mip.height)
            out.writeIntLE(1)
            out.writeIntLE(mip.bytes.size)
            out.writeIntLE(compressed.size)
            out.write(compressed)
        }
        return output.toByteArray()
    }

    private fun DataInputStream.readMagic(): String {
        val bytes = ByteArray(HEADER_MAGIC_SIZE).also(::readFully)
        return bytes.toString(Charsets.US_ASCII)
    }

    private fun DataInputStream.readIntLE(): Int {
        val bytes = ByteArray(4).also(::readFully)
        return ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).int
    }

    private fun DataOutputStream.writeIntLE(value: Int) {
        write(ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(value).array())
    }

    private fun DataOutputStream.writeMagic(value: String) {
        require(value.toByteArray(Charsets.US_ASCII).size == HEADER_MAGIC_SIZE)
        write(value.toByteArray(Charsets.US_ASCII))
    }

    private fun u16(bytes: ByteArray, offset: Int) =
        (bytes[offset].toInt() and 0xff) or ((bytes[offset + 1].toInt() and 0xff) shl 8)

    private fun u32(bytes: ByteArray, offset: Int) = ByteBuffer.wrap(bytes, offset, 4)
        .order(ByteOrder.LITTLE_ENDIAN).int.toLong() and 0xffff_ffffL

    private fun u48(bytes: ByteArray, offset: Int): Long {
        var result = 0L
        for (index in 0 until 6) result = result or ((bytes[offset + index].toLong() and 0xff) shl (index * 8))
        return result
    }

    private fun u64(bytes: ByteArray, offset: Int): Long {
        var result = 0L
        for (index in 0 until 8) result = result or ((bytes[offset + index].toLong() and 0xff) shl (index * 8))
        return result
    }
}
