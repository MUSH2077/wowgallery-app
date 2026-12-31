/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.steam

import io.wowgallery.wowgallery.wallpaper.scene.PkgArchive
import io.wowgallery.wowgallery.wallpaper.scene.isValidWorkshopId
import okhttp3.Call
import okhttp3.EventListener
import org.json.JSONObject
import java.io.File
import java.net.InetAddress
import java.util.Locale

internal object BuildConfig {
    const val TRANSFER_LOGS = false
    const val PRIVATE_NAMES = false
}

internal fun elapsedMs(startNanos: Long): Long =
    ((System.nanoTime() - startNanos) / 1_000_000L).coerceAtLeast(0L)

internal class FileIntegrity(
    private val expectedSize: Long,
    private val expectedHash: ByteArray?,
) {
    private val digest = java.security.MessageDigest.getInstance("SHA-1")
    var written: Long = 0L
        private set

    fun accept(offset: Long, buffer: ByteArray, count: Int) {
        if (offset != written || count < 0 || offset + count > expectedSize) {
            throw UserFailure("文件完整性校验失败")
        }
        digest.update(buffer, 0, count)
        written += count
    }

    fun finish() {
        if (written != expectedSize) throw UserFailure("文件大小与清单不符")
        val target = expectedHash ?: return
        if (target.size == 20 && !digest.digest().contentEquals(target)) {
            throw UserFailure("文件校验失败，请重试下载")
        }
    }
}

internal object AppLog {
    fun write(entry: Diagnostic) = Unit
    fun record(event: Event, error: Throwable? = null) = Unit
    fun transfer(task: Int, detail: String) = Unit
}

internal object EndpointNames {
    val trialAddress: InetAddress? = null
    fun host(value: String): String = value
    fun address(value: InetAddress?): String = value?.hostAddress.orEmpty()
}

internal class TransferTrace(private val sink: (String) -> Unit) {
    fun log(message: String) = sink(message)
    fun sample(speed: Long, received: Long, written: Long, network: Network, message: String, handle: Long?) = Unit
    fun listener(call: Call): EventListener = EventListener.NONE

    companion object {
        fun failure(error: Throwable): String = error.javaClass.simpleName
    }
}

internal class DownloadTask(val number: Int = 1) {
    val labels = NodeLabels()
    @Volatile var message: String = ""
    @Volatile var written: Long = 0L
    fun log(entry: Diagnostic) = Unit
}

internal object VideoLibrary {
    fun validId(id: String): Boolean = isValidWorkshopId(id)

    fun videoName(projectJson: String): String {
        val project = runCatching { JSONObject(projectJson.removePrefix("\uFEFF")) }
            .getOrElse { throw UserFailure("作品描述格式无效") }
        if (!project.optString("type").equals("video", true)) {
            throw UserFailure("作品不属于视频类型")
        }
        val raw = project.optString("file").replace('\\', '/').trim()
        if (raw.isEmpty()) throw UserFailure("作品缺少视频入口")
        try {
            PkgArchive.validatePath(raw)
        } catch (_: IllegalArgumentException) {
            throw UserFailure("视频路径无效")
        }
        val ext = raw.substringAfterLast('.', "").lowercase(Locale.ROOT)
        if (ext !in setOf("mp4", "webm", "mkv")) {
            throw UserFailure("暂不支持该视频格式：$ext")
        }
        return raw
    }
}

internal fun io.wowgallery.wowgallery.wallpaper.web.WebLibrary.Companion.validateEntry(
    folder: File,
    project: JSONObject,
): File {
    val entry = entryName(project)
    return io.wowgallery.wowgallery.wallpaper.web.WebPaths.resolve(folder, entry).also {
        if (!it.isFile || it.length() <= 0) throw UserFailure("找不到有效的网页入口")
    }
}
