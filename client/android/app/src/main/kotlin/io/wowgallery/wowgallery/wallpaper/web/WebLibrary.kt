/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.web

import android.content.Context
import io.wowgallery.wowgallery.wallpaper.scene.PkgArchive
import io.wowgallery.wowgallery.wallpaper.scene.isValidWorkshopId
import org.json.JSONException
import org.json.JSONObject
import java.io.File
import java.nio.file.Files

internal object WebPaths {
    fun resolve(root: File, path: String): File {
        PkgArchive.validatePath(path)
        require(!Files.isSymbolicLink(root.toPath()))
        val target = root.resolve(path)
        require(target.canonicalFile.toPath().startsWith(root.canonicalFile.toPath()))
        var current: File? = target
        while (current != null) {
            require(!Files.isSymbolicLink(current.toPath()))
            if (current == root) break
            current = current.parentFile
        }
        return target
    }

    fun files(root: File): List<File> {
        require(!Files.isSymbolicLink(root.toPath()))
        return root.walkTopDown()
            .onEnter {
                require(!Files.isSymbolicLink(it.toPath()))
                true
            }
            .filter {
                require(!Files.isSymbolicLink(it.toPath()))
                it.isFile
            }
            .toList()
    }
}

/** Manages downloaded Wallpaper Engine web wallpapers under `<filesDir>/wowpaper-web/<id>/`. */
internal class WebLibrary(private val context: Context) {
    private val root: File get() = File(context.filesDir, "wowpaper-web")

    fun workFolder(id: String): File {
        require(isValidWorkshopId(id)) { "工坊 ID 无效" }
        return File(root, id)
    }

    fun project(id: String): JSONObject {
        val file = WebPaths.resolve(workFolder(id), "project.json")
        require(file.isFile && file.length() in 1..(4L shl 20)) { "网页作品描述无效" }
        return try {
            JSONObject(file.readText().removePrefix("\uFEFF")).also {
                require(it.optString("type").equals("web", true)) { "作品不属于网页类型" }
            }
        } catch (e: JSONException) {
            throw IllegalArgumentException("网页作品描述无效", e)
        }
    }

    fun entryFile(id: String): File {
        val dir = workFolder(id)
        val proj = project(id)
        val entry = entryName(proj)
        return WebPaths.resolve(dir, entry).also {
            require(it.isFile && it.length() > 0) { "找不到有效的网页入口" }
        }
    }

    fun contains(id: String): Boolean = runCatching { entryFile(id).isFile }.getOrDefault(false)

    private fun readTitle(dir: File, id: String): String {
        val meta = File(dir, ".wowpaper-meta.json")
        if (meta.isFile) {
            runCatching { JSONObject(meta.readText()).optString("title") }
                .getOrNull()?.takeIf { it.isNotBlank() }?.let { return it }
        }
        val titleFile = File(dir, ".wallforge-title")
        if (titleFile.isFile) {
            runCatching { titleFile.readText() }
                .getOrNull()?.takeIf { it.isNotBlank() }?.let { return it.trim() }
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
            it.isFile && it.name.lowercase() in setOf(
                "preview.gif",
                "preview.jpg",
                "preview.jpeg",
                "preview.png",
                "workshop_preview.gif",
                "workshop_preview.jpg",
                "workshop_preview.jpeg",
                "workshop_preview.png",
            )
        }

    fun listEntries(): List<Map<String, Any?>> {
        if (!root.isDirectory) return emptyList()
        return root.listFiles().orEmpty()
            .filter { it.isDirectory && isValidWorkshopId(it.name) && !Files.isSymbolicLink(it.toPath()) }
            .filter { contains(it.name) }
            .sortedByDescending { it.lastModified() }
            .map { dir ->
                val id = dir.name
                val proj = runCatching { project(id) }.getOrNull()
                val size = runCatching { WebPaths.files(dir).sumOf { it.length() } }.getOrDefault(0L)
                mapOf(
                    "id" to id,
                    "title" to readTitle(dir, id),
                    "size" to size,
                    "previewPath" to (findPreview(dir)?.absolutePath ?: ""),
                    "entry" to (proj?.let { runCatching { entryName(it) }.getOrNull() } ?: "index.html"),
                    "updatedAt" to dir.lastModified(),
                )
            }
    }

    fun delete(id: String): Boolean {
        if (!isValidWorkshopId(id)) return false
        WebWallpaperStore(context).clear(id)
        val dir = File(root, id)
        return !dir.exists() || dir.deleteRecursively()
    }

    companion object {
        fun entryName(project: JSONObject): String {
            val raw = project.optString("file").replace('\\', '/').trim()
            require(raw.isNotEmpty()) { "网页入口路径无效" }
            PkgArchive.validatePath(raw)
            val ext = raw.substringAfterLast('.', "").lowercase()
            require(ext in setOf("htm", "html")) { "网页入口必须是 HTML 文件" }
            return raw
        }
    }
}
