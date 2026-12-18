package io.wowgallery.wowgallery

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.UUID

/** File operations shared by the native saved-download handler and JVM checks. */
internal class SavedDownloadStagingIo(
    private val cacheRoot: File,
    private val packageName: String,
) {
    private val directory by lazy {
        if (packageName == "io.wowgallery.wowgallery.qa") {
            val parent = File(cacheRoot, "saved-download-share-qa")
            if (!parent.mkdirs() && !parent.isDirectory) {
                throw IOException("QA staging directory unavailable")
            }
            val owner = File(parent, "owner-${UUID.randomUUID()}")
            if (!owner.mkdir()) throw IOException("QA staging owner unavailable")
            owner
        } else {
            File(cacheRoot, "saved-download-share")
        }
    }

    fun copy(token: String, liveFiles: Collection<File>, openSource: () -> InputStream?): File {
        val directory = directory
        directory.mkdirs()
        directory.listFiles()?.filter { it !in liveFiles }?.forEach { it.delete() }
        val file = File(directory, token)
        try {
            openSource()?.use { input -> file.outputStream().use { input.copyTo(it) } }
                ?: throw SecurityException()
            return file
        } catch (error: Exception) {
            file.delete()
            throw error
        }
    }

    fun discard(file: File) { file.delete() }
}
