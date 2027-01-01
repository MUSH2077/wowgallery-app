/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.scene

import android.graphics.BitmapFactory
import org.json.JSONObject
import java.io.File
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.nio.charset.StandardCharsets
import java.nio.file.Files

internal class SceneConversionException(message: String, cause: Throwable? = null) :
    Exception(message, cause)

internal fun isValidWorkshopId(id: String): Boolean =
    id.matches(Regex("[1-9][0-9]{0,19}"))

internal class SceneMpkgConverter(private val reduction: Int = 1) {
    fun convert(id: String, scenePkg: File, output: File, fallbackPreview: File? = null) {
        if (!isValidWorkshopId(id)) throw SceneConversionException("工坊 ID 无效")
        if (reduction !in setOf(1, 2, 4, 8)) throw SceneConversionException("场景缩放参数无效")
        val archive = try {
            PkgArchive.open(scenePkg)
        } catch (e: Exception) {
            throw SceneConversionException("场景包格式不受支持或已损坏", e)
        }
        if (!archive.magic.startsWith("PKGV")) {
            throw SceneConversionException("场景包格式不受支持或已损坏")
        }
        val parent = output.parentFile ?: throw SceneConversionException("无法创建场景转换目录")
        parent.mkdirs()
        val work = File(parent, ".convert-${System.nanoTime()}")
        if (Files.isSymbolicLink(work.toPath())) throw SceneConversionException("场景暂存目录无效")
        work.deleteRecursively()
        if (!work.mkdirs()) throw SceneConversionException("无法创建场景转换目录")
        try {
            val extracted = LinkedHashMap<String, File>()
            for (entry in archive.entries) {
                val outFile = File(work, entry.name)
                archive.extract(entry, outFile)
                extracted[entry.name] = outFile
            }
            val parentProject = scenePkg.parentFile?.resolve("project.json")
                ?.takeIf { it.isFile && !Files.isSymbolicLink(it.toPath()) }
            val projectFile = parentProject ?: extracted["project.json"]
                ?: throw SceneConversionException("场景包缺少作品描述")
            val project = readJson(projectFile)
            if (!project.optString("type").equals("scene", true)) {
                throw SceneConversionException("作品不属于场景类型")
            }
            val referencedScene = project.optString("file").ifBlank { "scene.json" }
            try {
                PkgArchive.validatePath(referencedScene)
            } catch (_: IllegalArgumentException) {
                throw SceneConversionException("场景描述中的文件路径无效")
            }
            val sceneFile = extracted[referencedScene]
                ?: extracted.entries.firstOrNull { it.key.equals(referencedScene, true) }?.value
                ?: extracted["scene.json"]
                ?: throw SceneConversionException("场景包缺少 scene.json")
            val sceneJson = readJson(sceneFile)
            val normalizedProject = File(work, "__project.json").apply {
                writeText(normalizeProject(project, id).toString(), Charsets.UTF_8)
            }
            val normalizedScene = File(work, "__scene.json").apply {
                writeText(sceneJson.toString(), Charsets.UTF_8)
            }
            val previewEntry = extracted.entries
                .filter { it.key.isPreferredGifPreview() || it.key.isPreferredStillPreview() || it.key.isImage() }
                .minByOrNull {
                    when {
                        it.key.isPreferredGifPreview() -> 0
                        it.key.isPreferredStillPreview() -> 1
                        it.key.isGif() -> 2
                        else -> 3
                    }
                }?.value
            val previewSource = previewEntry ?: fallbackPreview?.takeIf { it.isFile }
            val normalizedPreview = when {
                previewSource != null && previewSource.name.isGif() -> previewSource
                previewSource != null -> staticPreview(previewSource, work)
                else -> null
            } ?: File(work, "__preview.gif").apply {
                writeBytes(GifEncoder.encode(2, 2, intArrayOf(0xff000000.toInt(), 0xff000000.toInt(), 0xff000000.toInt(), 0xff000000.toInt())))
            }
            val previewAssets = setOf(
                "preview.gif",
                "preview.jpg",
                "preview.jpeg",
                "preview.png",
                "gifpreview.gif",
            )
            val sources = mutableListOf(
                PkgSource("project.json", normalizedProject),
                PkgSource("scene.json", normalizedScene),
                PkgSource("preview.gif", normalizedPreview),
            )
            for ((name, file) in extracted) {
                if (name.equals("project.json", true) || name.equals(referencedScene, true) ||
                    name.equals("scene.json", true) || name.lowercase() in previewAssets
                ) continue
                val extension = name.substringAfterLast('.', "").lowercase()
                val transformed = when (extension) {
                    "tex" -> transformTexture(file, work)
                    "frag", "vert", "h" -> transformShader(file, work)
                    else -> file
                }
                sources.add(PkgSource(name, transformed))
            }
            PkgArchive.write(output, "PKGM0020", sources)
        } finally {
            work.deleteRecursively()
        }
    }

    private fun normalizeProject(project: JSONObject, id: String) = project.apply {
        put("type", "scene")
        put("file", "scene.json")
        put("preview", "preview.gif")
        put("workshopurl", "https://steamcommunity.com/sharedfiles/filedetails/?id=$id")
    }

    private fun readJson(file: File): JSONObject {
        if (file.length() !in 1..(4L shl 20)) throw SceneConversionException("场景描述大小异常")
        val text = file.readText(Charsets.UTF_8).removePrefix("\uFEFF")
        return try {
            JSONObject(text)
        } catch (e: Exception) {
            throw SceneConversionException("场景描述格式无效", e)
        }
    }

    private fun transformTexture(source: File, work: File): File {
        if (source.length() > TexConverter.MAX_INPUT_BYTES) throw SceneConversionException("场景贴图过大")
        val bytes = source.readBytes()
        val result = try {
            TexConverter.convert(bytes, reduction)
        } catch (_: OutOfMemoryError) {
            throw SceneConversionException("设备内存不足，场景贴图无法转换")
        } catch (e: Exception) {
            throw SceneConversionException("场景包含暂不支持或损坏的贴图，未能转换", e)
        }
        return File.createTempFile("tex-", ".converted", work).apply { writeBytes(result) }
    }

    private fun transformShader(source: File, work: File): File {
        if (source.length() > (4L shl 20)) throw SceneConversionException("场景着色器过大")
        val bytes = source.readBytes()
        val text = try {
            StandardCharsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
                .decode(ByteBuffer.wrap(bytes)).toString()
        } catch (e: Exception) {
            throw SceneConversionException("场景着色器格式无效", e)
        }
        val fixed = ShaderGlesFixer.fix(text)
        return File.createTempFile("shader-", ".converted", work).apply {
            writeText(fixed, Charsets.UTF_8)
        }
    }

    private fun staticPreview(image: File?, work: File): File? {
        if (image == null || !image.isFile) return null
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(image.absolutePath, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        var sampleSize = 1
        while (maxOf(bounds.outWidth / sampleSize, bounds.outHeight / sampleSize) > 640) {
            sampleSize *= 2
        }
        val bitmap = BitmapFactory.decodeFile(
            image.absolutePath,
            BitmapFactory.Options().apply { inSampleSize = sampleSize },
        ) ?: return null
        return try {
            val pixels = IntArray(bitmap.width * bitmap.height)
            bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
            File.createTempFile("preview-", ".gif", work).apply {
                writeBytes(GifEncoder.encode(bitmap.width, bitmap.height, pixels))
            }
        } finally {
            bitmap.recycle()
        }
    }

    private fun String.isGif() = endsWith(".gif", true)
    private fun String.isStillPreview() =
        substringAfterLast('.', "").lowercase() in setOf("png", "jpg", "jpeg")
    private fun String.isImage() = isGif() || isStillPreview()
    private fun String.isPreferredGifPreview() =
        equals("preview.gif", true) || equals("gifpreview.gif", true)
    private fun String.isPreferredStillPreview() =
        substringAfterLast('/', "").lowercase() in setOf("preview.png", "preview.jpg", "preview.jpeg")
}
