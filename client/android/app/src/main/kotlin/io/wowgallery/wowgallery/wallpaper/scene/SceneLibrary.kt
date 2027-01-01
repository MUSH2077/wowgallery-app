package io.wowgallery.wowgallery.wallpaper.scene

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.core.content.FileProvider
import org.json.JSONObject
import java.io.File
import java.nio.file.Files

/**
 * Manages downloaded Wallpaper Engine scene directories under `<filesDir>/wowpaper-scene/<id>/`,
 * pure-Kotlin conversion from `scene.pkg` to mobile `.mpkg`, export to public Downloads,
 * and handoff to the official Android Wallpaper Engine app.
 */
internal class SceneLibrary(private val context: Context) {
    private val root: File get() = File(context.filesDir, "wowpaper-scene")

    fun workFolder(id: String): File {
        require(isValidWorkshopId(id)) { "Invalid workshop ID" }
        return File(root, id)
    }

    fun contains(id: String): Boolean {
        if (!isValidWorkshopId(id)) return false
        val dir = File(root, id)
        if (!dir.isDirectory || Files.isSymbolicLink(dir.toPath())) return false
        return hasScenePkg(dir) || hasMpkg(dir, id)
    }

    private fun hasScenePkg(dir: File): Boolean =
        File(dir, "scene.pkg").let { it.isFile && it.length() > 0 && !Files.isSymbolicLink(it.toPath()) }

    private fun mpkgFile(dir: File, id: String): File = File(dir, "$id.mpkg")

    private fun hasMpkg(dir: File, id: String): Boolean =
        mpkgFile(dir, id).let { it.isFile && it.length() > 0 && !Files.isSymbolicLink(it.toPath()) }

    private fun readTitle(dir: File, id: String): String {
        val meta = File(dir, ".wowpaper-meta.json")
        if (meta.isFile) {
            runCatching { JSONObject(meta.readText()).optString("title") }
                .getOrNull()?.takeIf { it.isNotBlank() }?.let { return it }
        }
        val project = File(dir, "project.json")
        if (project.isFile) {
            runCatching { JSONObject(project.readText().removePrefix("\uFEFF")).optString("title") }
                .getOrNull()?.takeIf { it.isNotBlank() }?.let { return it }
        }
        return "Workshop $id"
    }

    private fun findPreview(dir: File): File? = dir.listFiles().orEmpty()
        .firstOrNull {
            it.isFile && it.name.lowercase().startsWith("workshop_preview.") ||
                it.name.lowercase() in setOf("preview.gif", "preview.png", "preview.jpg", "preview.jpeg")
        }

    fun listEntries(): List<Map<String, Any?>> {
        if (!root.isDirectory) return emptyList()
        return root.listFiles().orEmpty()
            .filter { it.isDirectory && isValidWorkshopId(it.name) && !Files.isSymbolicLink(it.toPath()) }
            .filter { hasScenePkg(it) || hasMpkg(it, it.name) }
            .sortedByDescending { it.lastModified() }
            .map { dir ->
                val id = dir.name
                val mpkg = mpkgFile(dir, id)
                val pkg = File(dir, "scene.pkg")
                val converted = hasMpkg(dir, id)
                mapOf(
                    "id" to id,
                    "title" to readTitle(dir, id),
                    "hasScenePkg" to hasScenePkg(dir),
                    "converted" to converted,
                    "mpkgSize" to if (converted) mpkg.length() else 0L,
                    "pkgSize" to if (pkg.isFile) pkg.length() else 0L,
                    "previewPath" to (findPreview(dir)?.absolutePath ?: ""),
                    "updatedAt" to dir.lastModified(),
                )
            }
    }

    fun convertToMpkg(id: String, reduction: Int = 2): Map<String, Any?> {
        val dir = workFolder(id)
        val pkg = File(dir, "scene.pkg")
        if (!pkg.isFile || pkg.length() <= 0) {
            throw SceneConversionException("找不到 scene.pkg 文件")
        }
        val out = mpkgFile(dir, id)
        val temp = File(dir, "$id.mpkg.tmp")
        temp.delete()
        try {
            SceneMpkgConverter(reduction = reduction).convert(
                id = id,
                scenePkg = pkg,
                output = temp,
                fallbackPreview = findPreview(dir),
            )
            if (out.exists()) out.delete()
            if (!temp.renameTo(out)) {
                throw SceneConversionException("无法保存转换后的 .mpkg 文件")
            }
            return mapOf(
                "id" to id,
                "path" to out.absolutePath,
                "size" to out.length(),
                "reduction" to reduction,
            )
        } finally {
            temp.delete()
        }
    }

    fun importToOfficialApp(id: String): Boolean {
        val dir = workFolder(id)
        val out = mpkgFile(dir, id)
        if (!out.isFile || out.length() <= 0) {
            throw SceneConversionException("请先转换为 .mpkg 格式")
        }
        val authority = "${context.packageName}.wallpaper"
        val uri = FileProvider.getUriForFile(context, authority, out)
        val officialPackage = "net.wallpaperengine.weclient"
        val viewIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/octet-stream")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            setPackage(officialPackage)
        }
        val resolvedOfficial = runCatching {
            context.packageManager.resolveActivity(viewIntent, 0)
        }.getOrNull() != null
        val intent = if (resolvedOfficial) {
            viewIntent
        } else {
            Intent.createChooser(
                Intent(Intent.ACTION_SEND).apply {
                    type = "application/octet-stream"
                    putExtra(Intent.EXTRA_STREAM, uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                },
                readTitle(dir, id),
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        context.startActivity(intent)
        return resolvedOfficial
    }

    fun exportToDownloads(id: String): String {
        val dir = workFolder(id)
        val out = mpkgFile(dir, id)
        if (!out.isFile || out.length() <= 0) {
            throw SceneConversionException("请先转换为 .mpkg 格式")
        }
        val safeTitle = readTitle(dir, id)
            .replace(Regex("[\\\\/:*?\"<>|]"), "_")
            .trim()
            .take(64)
            .ifBlank { "workshop_$id" }
        val fileName = "${safeTitle}_$id.mpkg"
        if (Build.VERSION.SDK_INT >= 29) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                put(MediaStore.Downloads.MIME_TYPE, "application/octet-stream")
                put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/WowGallery")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val resolver = context.contentResolver
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw SceneConversionException("无法创建下载文件")
            try {
                resolver.openOutputStream(uri)?.use { dst ->
                    out.inputStream().use { src -> src.copyTo(dst) }
                } ?: throw SceneConversionException("无法写入下载文件")
                values.clear()
                values.put(MediaStore.Downloads.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
                return "${Environment.DIRECTORY_DOWNLOADS}/WowGallery/$fileName"
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
        }
        @Suppress("DEPRECATION")
        val targetDir = File(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
            "WowGallery",
        ).apply { mkdirs() }
        val target = File(targetDir, fileName)
        out.copyTo(target, overwrite = true)
        return target.absolutePath
    }

    fun delete(id: String): Boolean {
        if (!isValidWorkshopId(id)) return false
        val dir = File(root, id)
        return !dir.exists() || dir.deleteRecursively()
    }
}
