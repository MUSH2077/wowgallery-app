/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.scene
import java.io.BufferedOutputStream
import java.io.EOFException
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.charset.StandardCharsets
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.Locale

internal data class PkgEntry(val name: String, val offset: Long, val size: Long)
internal data class PkgSource(val name: String, val file: File)

internal class PkgArchive private constructor(
    val magic: String,
    private val dataStart: Long,
    val entries: List<PkgEntry>,
    private val file: File,
) {
    fun open(entry: PkgEntry): InputStream =
        BoundedFileInputStream(file, dataStart + entry.offset, entry.size)

    fun extract(entry: PkgEntry, target: File) {
        target.parentFile?.mkdirs()
        open(entry).use { input ->
            target.outputStream().buffered().use(input::copyTo)
        }
    }

    companion object {
        private const val MAX_ENTRIES = 100_000
        private const val MAX_NAME_BYTES = 4_096
        private const val MAX_U32 = 0xffff_ffffL

        fun open(file: File): PkgArchive = RandomAccessFile(file, "r").use { input ->
            val magicLength = input.readU32()
            require(magicLength in 1..64) { "Invalid package magic length" }
            val magic = ByteArray(magicLength.toInt()).also(input::readFully)
                .toString(StandardCharsets.US_ASCII)
            require(magic.matches(Regex("PKG[MV][0-9]{4}"))) { "Unsupported package magic" }
            val count = input.readU32()
            require(count in 1..MAX_ENTRIES.toLong()) { "Invalid package entry count" }
            val entries = ArrayList<PkgEntry>(count.toInt())
            val names = HashSet<String>()
            repeat(count.toInt()) {
                val nameLength = input.readU32()
                require(nameLength in 1..MAX_NAME_BYTES.toLong()) { "Invalid package path length" }
                val name = ByteArray(nameLength.toInt()).also(input::readFully)
                    .toString(StandardCharsets.UTF_8)
                val normalized = validatePath(name)
                require(names.add(normalized.lowercase(Locale.ROOT))) { "Duplicate package path" }
                val offset = input.readU32()
                val size = input.readU32()
                entries.add(PkgEntry(normalized, offset, size))
            }
            val dataStart = input.filePointer
            val dataLength = file.length() - dataStart
            val ranges = entries.sortedBy { it.offset }
            var previousEnd = 0L
            for (entry in ranges) {
                require(entry.offset <= dataLength && entry.size <= dataLength - entry.offset) {
                    "Package entry exceeds data section"
                }
                require(entry.offset >= previousEnd) { "Overlapping package entries" }
                previousEnd = entry.offset + entry.size
            }
            PkgArchive(magic, dataStart, entries, file)
        }

        fun validatePath(value: String): String {
            val name = value.replace('\\', '/')
            require(name.isNotBlank() && !name.startsWith('/') && !name.contains('\u0000')) {
                "Invalid package path"
            }
            require(!name.contains(':') && name.split('/').all { it.isNotBlank() && it != "." && it != ".." }) {
                "Invalid package path"
            }
            return name
        }

        fun write(target: File, magic: String, sources: List<PkgSource>) {
            require(magic.matches(Regex("PKG[MV][0-9]{4}"))) { "Invalid package magic" }
            require(sources.isNotEmpty() && sources.size <= MAX_ENTRIES) { "Invalid package entry count" }
            val normalized = sources.map { source ->
                val name = validatePath(source.name)
                require(source.file.isFile && !Files.isSymbolicLink(source.file.toPath())) {
                    "Package source is not a regular file"
                }
                name to source.file
            }
            require(normalized.map { it.first.lowercase(Locale.ROOT) }.toSet().size == normalized.size) {
                "Duplicate package path"
            }
            val encoded = normalized.map { (name, file) ->
                val nameBytes = name.toByteArray(StandardCharsets.UTF_8)
                require(nameBytes.size in 1..MAX_NAME_BYTES) { "Invalid package path length" }
                require(file.length() <= MAX_U32) { "Package entry is too large" }
                nameBytes to file
            }
            val magicBytes = magic.toByteArray(StandardCharsets.US_ASCII)
            var offset = 0L
            val offsets = encoded.map { (_, file) ->
                val current = offset
                offset += file.length()
                require(offset <= MAX_U32) { "Package is too large" }
                current
            }
            target.parentFile?.mkdirs()
            val temporary = File.createTempFile("pkg-", ".partial", target.parentFile)
            try {
                BufferedOutputStream(FileOutputStream(temporary)).use { out ->
                    out.write(littleInt(magicBytes.size))
                    out.write(magicBytes)
                    out.write(littleInt(encoded.size))
                    encoded.forEachIndexed { index, (name, file) ->
                        out.write(littleInt(name.size))
                        out.write(name)
                        out.write(littleInt(offsets[index].toInt()))
                        out.write(littleInt(file.length().toInt()))
                    }
                    encoded.forEach { (_, file) ->
                        file.inputStream().buffered().use { input -> input.copyTo(out) }
                    }
                }
                try {
                    Files.move(
                        temporary.toPath(),
                        target.toPath(),
                        StandardCopyOption.ATOMIC_MOVE,
                        StandardCopyOption.REPLACE_EXISTING,
                    )
                } catch (_: java.nio.file.AtomicMoveNotSupportedException) {
                    Files.move(temporary.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING)
                }
            } finally {
                temporary.delete()
            }
        }

        private fun RandomAccessFile.readU32(): Long {
            val bytes = ByteArray(4)
            try {
                readFully(bytes)
            } catch (_: EOFException) {
                throw IllegalArgumentException("Truncated package index")
            }
            return ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).int.toLong() and MAX_U32
        }

        private fun littleInt(value: Int) = ByteBuffer.allocate(4)
            .order(ByteOrder.LITTLE_ENDIAN).putInt(value).array()
    }

    private class BoundedFileInputStream(file: File, offset: Long, private var remaining: Long) : InputStream() {
        private val input = FileInputStream(file)

        init {
            input.channel.position(offset)
        }

        override fun read(): Int {
            if (remaining == 0L) return -1
            val value = input.read()
            if (value >= 0) remaining--
            return value
        }

        override fun read(bytes: ByteArray, offset: Int, length: Int): Int {
            require(offset >= 0 && length >= 0 && length <= bytes.size - offset)
            if (length == 0) return 0
            if (remaining == 0L) return -1
            val count = input.read(bytes, offset, minOf(length.toLong(), remaining).toInt())
            if (count > 0) remaining -= count
            return count
        }

        override fun skip(count: Long): Long {
            val skipped = input.skip(minOf(count.coerceAtLeast(0), remaining))
            remaining -= skipped
            return skipped
        }

        override fun available(): Int = minOf(input.available().toLong(), remaining)
            .coerceAtMost(Int.MAX_VALUE.toLong()).toInt()

        override fun close() = input.close()
    }
}
