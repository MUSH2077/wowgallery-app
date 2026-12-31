/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.scene
import java.io.ByteArrayOutputStream

internal object Lz4Block {
    fun decompress(input: ByteArray, expectedSize: Int): ByteArray {
        require(expectedSize >= 0) { "Invalid LZ4 output size" }
        val output = ByteArray(expectedSize)
        var source = 0
        var target = 0
        while (source < input.size) {
            val token = input[source++].toInt() and 0xff
            var literals = token ushr 4
            if (literals == 15) {
                var extension: Int
                do {
                    require(source < input.size) { "Truncated LZ4 literal length" }
                    extension = input[source++].toInt() and 0xff
                    literals = Math.addExact(literals, extension)
                } while (extension == 255)
            }
            require(literals <= input.size - source && literals <= output.size - target) {
                "Invalid LZ4 literal range"
            }
            input.copyInto(output, target, source, source + literals)
            source += literals
            target += literals
            if (source == input.size) break
            require(source + 2 <= input.size) { "Truncated LZ4 match offset" }
            val distance = (input[source].toInt() and 0xff) or
                ((input[source + 1].toInt() and 0xff) shl 8)
            source += 2
            require(distance in 1..target) { "Invalid LZ4 match offset" }
            var match = token and 0x0f
            if (match == 15) {
                var extension: Int
                do {
                    require(source < input.size) { "Truncated LZ4 match length" }
                    extension = input[source++].toInt() and 0xff
                    match = Math.addExact(match, extension)
                } while (extension == 255)
            }
            match = Math.addExact(match, 4)
            require(match <= output.size - target) { "LZ4 output exceeds declared size" }
            repeat(match) {
                output[target] = output[target - distance]
                target++
            }
        }
        require(target == expectedSize) { "LZ4 output size mismatch" }
        return output
    }

    fun compress(input: ByteArray): ByteArray {
        val output = ByteArrayOutputStream(input.size)
        val table = IntArray(1 shl 16) { -1 }
        var anchor = 0
        var cursor = 0

        fun writeLength(length: Int) {
            var remaining = length
            while (remaining >= 255) {
                output.write(255)
                remaining -= 255
            }
            output.write(remaining)
        }

        fun writeLastLiterals(start: Int) {
            val length = input.size - start
            output.write(minOf(length, 15) shl 4)
            if (length >= 15) writeLength(length - 15)
            output.write(input, start, length)
        }

        while (cursor <= input.size - 12) {
            val sequence = readInt(input, cursor)
            val hash = (sequence * -1640531535) ushr 16
            val matchAt = table[hash]
            table[hash] = cursor
            if (matchAt < 0 || cursor - matchAt > 0xffff ||
                readInt(input, matchAt) != sequence
            ) {
                cursor++
                continue
            }

            var matchLength = 4
            val maxLength = input.size - 5 - cursor
            while (matchLength < maxLength &&
                input[matchAt + matchLength] == input[cursor + matchLength]
            ) {
                matchLength++
            }
            val literalLength = cursor - anchor
            val matchCode = matchLength - 4
            output.write((minOf(literalLength, 15) shl 4) or minOf(matchCode, 15))
            if (literalLength >= 15) writeLength(literalLength - 15)
            output.write(input, anchor, literalLength)
            val distance = cursor - matchAt
            output.write(distance and 255)
            output.write(distance ushr 8)
            if (matchCode >= 15) writeLength(matchCode - 15)
            cursor += matchLength
            anchor = cursor
        }
        writeLastLiterals(anchor)
        return output.toByteArray()
    }

    private fun readInt(input: ByteArray, offset: Int): Int =
        (input[offset].toInt() and 255) or
            ((input[offset + 1].toInt() and 255) shl 8) or
            ((input[offset + 2].toInt() and 255) shl 16) or
            ((input[offset + 3].toInt() and 255) shl 24)
}
