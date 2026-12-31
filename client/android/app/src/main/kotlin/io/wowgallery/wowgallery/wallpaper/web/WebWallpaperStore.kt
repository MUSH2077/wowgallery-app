/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.web

import io.wowgallery.wowgallery.wallpaper.scene.isValidWorkshopId
import android.content.Context
import java.util.concurrent.CopyOnWriteArraySet
import org.json.JSONObject

internal data class WebWallpaperConfig(
    val id: String? = null,
    val fps: Int = 30,
    val scale: Double = 0.75,
    val rotation: Int = 0,
    val frameMode: String = "adaptive",
    val zoom: Double = 1.0,
    val panX: Double = .5,
    val panY: Double = .5,
    val networkMode: String = "off",
    val gyroParallax: Boolean = false,
    val audioSpectrum: Boolean = false,
    val gyroSensitivity: Double = 1.0,
    val muted: Boolean = false,
    val supportsParallax: Boolean = true,
    val supportsAudio: Boolean = true,
) : java.io.Serializable

internal data class WebWallpaperSnapshot(
    val selected: WebWallpaperConfig,
    val work: WebWallpaperConfig,
    val hadWork: Boolean,
) : java.io.Serializable

internal data class WebWallpaperCapabilities(val parallax: Boolean?, val audio: Boolean?)

internal fun webWallpaperCapabilities(tags: List<String>): WebWallpaperCapabilities {
    val normalized = tags.map { it.trim().lowercase() }
    return WebWallpaperCapabilities(
        parallax = true.takeIf { normalized.any {
            it in setOf("mouse", "parallax", "mouse parallax", "cursor", "鼠标", "视差")
        } },
        audio = true.takeIf { normalized.any {
            it in setOf("audio responsive", "audio reactive", "audio spectrum", "音乐响应", "音频响应", "音频频谱")
        } },
    )
}

internal fun webAudioSupported(project: JSONObject?, tagged: Boolean): Boolean {
    val general = project?.optJSONObject("general") ?: return tagged
    return general.opt("supportsaudioprocessing") as? Boolean ?: tagged
}

internal fun webWallpaperRuntimeCapabilities(
    config: WebWallpaperConfig,
    project: JSONObject,
) = WebWallpaperCapabilities(
    parallax = config.supportsParallax,
    audio = webAudioSupported(project, config.supportsAudio),
)

internal interface WebWallpaperStorage {
    fun read(): String
    fun write(value: String)
}

internal class WebWallpaperStore(private val storage: WebWallpaperStorage) {
    constructor(context: Context) : this(object : WebWallpaperStorage {
        private val prefs = context.applicationContext.getSharedPreferences("web_wallpaper", Context.MODE_PRIVATE)
        override fun read() = prefs.getString("state", "{}") ?: "{}"
        override fun write(value: String) { prefs.edit().putString("state", value).apply() }
    })

    private fun data() = runCatching { JSONObject(storage.read()) }.getOrElse { JSONObject() }

    fun get(id: String? = null): WebWallpaperConfig = synchronized(lock) { config(data(), id) }

    private fun config(data: JSONObject, id: String?): WebWallpaperConfig {
        val selected = data.optString("id").takeIf(::isValidWorkshopId)
        val work = data.optJSONObject("works")?.optJSONObject(id ?: selected.orEmpty()) ?: JSONObject()
        return WebWallpaperConfig(
            selected,
            data.optInt("fps", 30).takeIf { it in setOf(30, 60) } ?: 30,
            data.optDouble("scale", 0.75).takeIf { it in setOf(1.0, 0.75, 0.5) } ?: 0.75,
            normalizeRotation(data.optInt("rotation", 0)),
            work.optString("frameMode").takeIf { it in setOf("adaptive", "wide16x9") } ?: "adaptive",
            work.optDouble("zoom", 1.0).validOrDefault(1.0..2.5, 1.0),
            work.optDouble("panX", .5).validOrDefault(0.0..1.0, .5),
            work.optDouble("panY", .5).validOrDefault(0.0..1.0, .5),
            work.optString("networkMode").takeIf { it in setOf("off", "trusted", "all") } ?: "off",
            data.optBoolean("gyroParallax", false),
            data.optBoolean("audioSpectrum", false),
            data.optDouble("gyroSensitivity", 1.0).validOrDefault(0.25..3.0, 1.0),
            work.optBoolean("muted", false),
            work.optBoolean("supportsParallax", true),
            work.optBoolean("supportsAudio", true),
        )
    }

    fun snapshot(id: String): WebWallpaperSnapshot = synchronized(lock) {
        val data = data()
        val hadWork = data.optJSONObject("works")?.has(id) == true
        WebWallpaperSnapshot(config(data, null), config(data, id), hadWork)
    }

    fun runtimeState(id: String): Pair<WebWallpaperConfig, Map<String, Any>> = synchronized(lock) {
        val data = data()
        config(data, id) to values(data, id)
    }

    fun restore(snapshot: WebWallpaperSnapshot, id: String) = synchronized(lock) {
        val data = data()
        if (snapshot.selected.id == null) data.remove("id") else data.put("id", snapshot.selected.id)
        data.put("fps", snapshot.selected.fps)
        data.put("scale", snapshot.selected.scale)
        data.put("rotation", snapshot.selected.rotation)
        val works = data.optJSONObject("works")
        if (snapshot.hadWork) {
            val restoredWorks = works ?: JSONObject()
            val work = restoredWorks.optJSONObject(id) ?: JSONObject()
            work.put("frameMode", snapshot.work.frameMode)
            work.put("zoom", snapshot.work.zoom)
            work.put("panX", snapshot.work.panX)
            work.put("panY", snapshot.work.panY)
            work.put("networkMode", snapshot.work.networkMode)
            work.put("muted", snapshot.work.muted)
            restoredWorks.put(id, work)
            data.put("works", restoredWorks)
        } else if (works != null) {
            works.remove(id)
            if (works.length() == 0) data.remove("works")
        }
        storage.write(data.toString())
        publish(null)
    }

    fun update(
        id: String? = null,
        fps: Int? = null,
        scale: Double? = null,
        rotation: Int? = null,
        gyroParallax: Boolean? = null,
        audioSpectrum: Boolean? = null,
        gyroSensitivity: Double? = null,
    ) {
        if (id != null && !isValidWorkshopId(id)) throw IllegalArgumentException("工坊 ID 无效")
        if (fps != null && fps !in setOf(30, 60) || scale != null && scale !in setOf(1.0, 0.75, 0.5) ||
            rotation != null && rotation !in setOf(0, 90, 180, 270) ||
            gyroSensitivity != null && (!gyroSensitivity.isFinite() || gyroSensitivity !in 0.25..3.0)) {
            throw IllegalArgumentException("网页性能设置无效")
        }
        val selected = synchronized(lock) {
            val data = data()
            if (id != null) data.put("id", id)
            fps?.let { data.put("fps", it) }
            scale?.let { data.put("scale", it) }
            rotation?.let { data.put("rotation", it) }
            gyroParallax?.let { data.put("gyroParallax", it) }
            audioSpectrum?.let { data.put("audioSpectrum", it) }
            gyroSensitivity?.let { data.put("gyroSensitivity", it) }
            storage.write(data.toString())
            data.optString("id").takeIf(::isValidWorkshopId)
        }
        if (audioSpectrum == false) WebAudioSpectrum.clearStatus()
        val globalChanged = id == null || fps != null || scale != null || rotation != null ||
            gyroParallax != null || audioSpectrum != null || gyroSensitivity != null
        publish(if (globalChanged) null else selected)
    }

    fun saveWork(
        id: String,
        frameMode: String? = null,
        zoom: Double? = null,
        panX: Double? = null,
        panY: Double? = null,
        networkMode: String? = null,
        muted: Boolean? = null,
    ) {
        if (!isValidWorkshopId(id)) throw IllegalArgumentException("工坊 ID 无效")
        validateWebFraming(frameMode, zoom, panX, panY, networkMode)
        synchronized(lock) {
            val data = data()
            val works = data.optJSONObject("works") ?: JSONObject()
            val work = works.optJSONObject(id) ?: JSONObject()
            frameMode?.let { work.put("frameMode", it) }
            zoom?.let { work.put("zoom", it) }
            panX?.let { work.put("panX", it) }
            panY?.let { work.put("panY", it) }
            networkMode?.let { work.put("networkMode", it) }
            muted?.let { work.put("muted", it) }
            works.put(id, work)
            data.put("works", works)
            storage.write(data.toString())
        }
        publish(id)
    }

    fun setCapabilities(id: String, supportsParallax: Boolean?, supportsAudio: Boolean?) {
        if (!isValidWorkshopId(id)) throw IllegalArgumentException("工坊 ID 无效")
        synchronized(lock) {
            val data = data()
            val works = data.optJSONObject("works") ?: JSONObject()
            val work = works.optJSONObject(id) ?: JSONObject()
            if (supportsParallax == null) work.remove("supportsParallax")
            else work.put("supportsParallax", supportsParallax)
            if (supportsAudio == null) work.remove("supportsAudio")
            else work.put("supportsAudio", supportsAudio)
            if (work.length() == 0) works.remove(id) else works.put(id, work)
            if (works.length() == 0) data.remove("works") else data.put("works", works)
            storage.write(data.toString())
        }
        publish(id)
    }

    fun values(id: String): Map<String, Any> = synchronized(lock) { values(data(), id) }

    private fun values(data: JSONObject, id: String) =
        data.optJSONObject("properties")?.optJSONObject(id)?.toPlainMap().orEmpty()

    fun setValues(id: String, values: Map<String, Any>) {
        if (!isValidWorkshopId(id)) throw IllegalArgumentException("工坊 ID 无效")
        synchronized(lock) {
            val data = data()
            val properties = data.optJSONObject("properties") ?: JSONObject()
            properties.put(id, JSONObject(values))
            data.put("properties", properties)
            storage.write(data.toString())
        }
        publish(id)
    }

    fun clear(id: String) {
        synchronized(lock) {
            val data = data()
            if (data.optString("id") == id) data.remove("id")
            data.optJSONObject("properties")?.remove(id)
            data.optJSONObject("works")?.remove(id)
            storage.write(data.toString())
        }
        publish(id)
    }

    fun observe(listener: (String?) -> Unit): () -> Unit {
        observers.add(listener)
        return { observers.remove(listener) }
    }

    private fun publish(id: String?) { observers.forEach { runCatching { it(id) } } }

    companion object {
        private val lock = Any()
        private val observers = CopyOnWriteArraySet<(String?) -> Unit>()
    }

    private fun normalizeRotation(value: Int) = value.takeIf { it in setOf(0, 90, 180, 270) } ?: 0
    private fun Double.validOrDefault(range: ClosedFloatingPointRange<Double>, default: Double) =
        takeIf { it.isFinite() && it in range } ?: default
}

internal fun validateWebFraming(
    frameMode: String? = null,
    zoom: Double? = null,
    panX: Double? = null,
    panY: Double? = null,
    networkMode: String? = null,
) {
    if (frameMode != null && frameMode !in setOf("adaptive", "wide16x9") ||
        networkMode != null && networkMode !in setOf("off", "trusted", "all") ||
        zoom != null && (!zoom.isFinite() || zoom !in 1.0..2.5) ||
        listOfNotNull(panX, panY).any { !it.isFinite() || it !in 0.0..1.0 }) {
        throw IllegalArgumentException("网页画面设置无效")
    }
}

internal fun JSONObject.toPlainMap(): Map<String, Any> = keys().asSequence().mapNotNull { key ->
    when (val value = opt(key)) {
        is JSONObject -> key to value.toPlainMap()
        is org.json.JSONArray -> key to (0 until value.length()).map { index ->
            val item = value.opt(index)
            if (item is JSONObject) item.toPlainMap() else item
        }
        null -> null
        JSONObject.NULL -> null
        else -> key to value
    }
}.toMap()

internal object WebProperties {
    fun descriptors(project: JSONObject, saved: Map<String, Any>): List<Map<String, Any>> {
        val general = project.optJSONObject("general") ?: return emptyList()
        val definitions = general.optJSONObject("properties") ?: return emptyList()
        val localization = general.optJSONObject("localization")
        return definitions.keys().asSequence().mapNotNull { key ->
            val property = definitions.optJSONObject(key) ?: return@mapNotNull null
            val type = property.optString("type")
            if (type !in setOf("bool", "slider", "color", "combo", "textinput", "file", "directory")) {
                return@mapNotNull null
            }
            val descriptor = property.toPlainMap().toMutableMap()
            property.optJSONArray("options")?.let { options ->
                descriptor["options"] = (0 until options.length()).mapNotNull { index ->
                    options.optJSONObject(index)?.let { option ->
                        option.toPlainMap() + ("label" to localize(
                            option.optString("label", option.opt("value")?.toString().orEmpty()), localization,
                        ))
                    }
                }.distinctBy { it["value"]?.toString().orEmpty() }
            }
            descriptor + mapOf(
                "key" to key,
                "text" to localize(property.optString("text", key), localization),
                "value" to normalize(property, saved[key] ?: property.opt("value")),
                "default" to normalize(property, property.opt("value")),
                "readonly" to (type in setOf("file", "directory")),
            )
        }.sortedBy { (it["order"] as? Number)?.toDouble() ?: 0.0 }.toList()
    }

    private fun localize(text: String, localization: JSONObject?): String {
        val token = text.trim()
        for (locale in listOf("zh-chs", "zh-cn", "zh", "en-us")) {
            val translated = localization?.optJSONObject(locale)?.optString(token).orEmpty()
            if (translated.isNotBlank()) return translated
        }
        val prefix = "ui_browse_properties_"
        if (!token.startsWith(prefix)) return text
        return builtInLabels[token.removePrefix(prefix)]
            ?: token.removePrefix(prefix).replace('_', ' ').replaceFirstChar { it.uppercaseChar() }
    }

    private val builtInLabels = mapOf(
        "scheme_color" to "主题配色", "alignment" to "对齐方式", "position" to "位置",
        "zoom" to "缩放", "color" to "颜色", "speed" to "速度", "opacity" to "不透明度",
        "volume" to "音量", "size" to "大小", "background" to "背景", "enabled" to "启用",
    )

    fun validate(project: JSONObject, values: Map<*, *>): Map<String, Any> {
        val definitions = project.optJSONObject("general")?.optJSONObject("properties") ?: JSONObject()
        return values.entries.associate { (key, value) ->
            val name = key as? String ?: throw IllegalArgumentException("作品属性无效")
            val definition = definitions.optJSONObject(name) ?: throw IllegalArgumentException("作品属性已变化")
            name to normalize(definition, value)
        }
    }

    fun applied(project: JSONObject, saved: Map<String, Any>): JSONObject {
        val result = JSONObject()
        descriptors(project, saved).forEach { result.put(it["key"] as String, JSONObject().put("value", it["value"])) }
        return result
    }

    private fun normalize(definition: JSONObject, value: Any?): Any = when (definition.optString("type")) {
        "bool" -> value as? Boolean ?: false
        "slider" -> {
            val min = definition.optDouble("min", 0.0).takeIf { it.isFinite() } ?: 0.0
            val max = definition.optDouble("max", 100.0).takeIf { it.isFinite() && it >= min } ?: min
            ((value as? Number)?.toDouble()?.takeIf { it.isFinite() } ?: min).coerceIn(min, max)
        }
        "color" -> {
            val parts = (value as? String).orEmpty().trim().split(Regex("\\s+")).mapNotNull(String::toDoubleOrNull)
            if (parts.size == 3 && parts.all { it.isFinite() }) parts.joinToString(" ") { it.coerceIn(0.0, 1.0).toString() }
            else "1 1 1"
        }
        "combo" -> {
            val options = definition.optJSONArray("options")
            val available = (0 until (options?.length() ?: 0)).mapNotNull { options?.optJSONObject(it)?.opt("value") }
            available.firstOrNull { it.toString() == value.toString() } ?: available.firstOrNull() ?: ""
        }
        "textinput" -> (value as? String).orEmpty().take(4096)
        "file", "directory" -> (value as? String).orEmpty().take(4096)
        else -> ""
    }
}
