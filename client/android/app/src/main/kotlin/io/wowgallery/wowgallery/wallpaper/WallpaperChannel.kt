package io.wowgallery.wowgallery.wallpaper

import io.wowgallery.wowgallery.wallpaper.scene.SceneLibrary
import io.wowgallery.wowgallery.wallpaper.web.WebGyroParallax
import io.wowgallery.wowgallery.wallpaper.web.WebLibrary
import io.wowgallery.wowgallery.wallpaper.web.WebMediaBridge
import io.wowgallery.wowgallery.wallpaper.web.WebWallpaperStore

import android.app.Activity
import android.app.WallpaperManager
import android.content.ClipData
import android.content.ComponentName
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.wowgallery.wowgallery.MainActivity
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors
import org.json.JSONObject

/** Host activity owns picker transactions. Source plugins cannot call this channel. */
internal class WallpaperChannel(
    private val activity: MainActivity,
    messenger: BinaryMessenger,
) {
    private data class Prepared(val file: File, val video: Boolean, val expires: Long)
    private data class Preview(
        val file: File?,
        val uri: Uri?,
        val reply: MethodChannel.Result,
        val timelineDraft: String? = null,
        val webId: String? = null,
        val openedAtMs: Long = 0L,
        val fallbackChooser: Boolean = false,
    )

    private val io = Executors.newSingleThreadExecutor()
    private val channel = MethodChannel(messenger, "io.wowgallery.wowgallery/wallpaper")
    private var closed = false
    private var preparing = false
    private val prepared = mutableMapOf<String, Prepared>()
    private var preview: Preview? = null
    private var queuePicker: MethodChannel.Result? = null
    private var pickerDraft: String? = null
    private val draftIds = mutableSetOf<String>()
    val isPreviewing: Boolean get() = preview != null || queuePicker != null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "prepare" -> {
                    val input = WallpaperInput(
                        call.argument<String>("kind").orEmpty(),
                        Uri.parse(call.argument<String>("uri").orEmpty()),
                        call.argument<String>("root")?.let(Uri::parse),
                    )
                    prepare(input, call.argument<Boolean>("video") == true, result)
                }
                "launch" -> launch(call.argument<String>("token"), result)
                "queueAdd" -> enqueue(call.argument<String>("token"), call.argument<String>("title").orEmpty(),
                    call.argument<String>("draft"), result)
                "queuePick" -> pickQueueMedia(call.argument<String>("draft"), result)
                "queueApplyTimeline" -> applyTimeline(call.argument<String>("draft"), result)
                "queueReplaceClipMedia" -> replaceClipMedia(
                    call.argument<String>("id"),
                    call.argument<ByteArray>("bytes"),
                    call.argument<String>("ext") ?: "png",
                    call.argument<String>("draft"),
                    call.argument<Boolean>("resetFraming") ?: true,
                    result,
                )
                "qaWallpaperFacts" -> {
                    // Keep system readback out of the normal application channel.
                    if (activity.packageName != "io.wowgallery.wowgallery.qa" ||
                        (activity.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) == 0
                    ) {
                        result.notImplemented()
                    } else {
                        val manager = WallpaperManager.getInstance(activity)
                        val info = manager.wallpaperInfo
                        result.success(mapOf(
                            "boot" to Settings.Global.getInt(activity.contentResolver, Settings.Global.BOOT_COUNT, -1),
                            "bootTime" to System.currentTimeMillis() - SystemClock.elapsedRealtime(),
                            "homeId" to manager.getWallpaperId(WallpaperManager.FLAG_SYSTEM),
                            "video" to (info != null && info.packageName == activity.packageName &&
                                info.serviceName == WowPaperVideoService::class.java.name),
                            "focused" to activity.hasWindowFocus(),
                        ))
                    }
                }
                "queueState", "queueOptions", "queueMove", "queueMoveMany", "queueRemove",
                "queueRemoveMany", "queueClear", "queueSkip", "queueApply", "queueTrim",
                "queueReorder", "queueDiscard", "queueCommit", "queueUpdateClip",
                "queueDuplicate" -> {
                    call.argument<String>("draft")?.takeIf { it.matches(Regex("[a-zA-Z0-9_-]{32}")) }?.let {
                        if (call.method == "queueState") draftIds.add(it)
                        if (call.method == "queueDiscard") draftIds.remove(it)
                    }
                    queueCall(result) {
                        WallpaperQueueRuntime.command(activity.applicationContext, call.method, call.arguments as? Map<*, *>)
                    }
                }
                "release" -> {
                    prepared.remove(call.argument<String>("token"))?.file?.delete()
                    result.success(null)
                }
                "singleVideoSpecGet" -> {
                    result.success(VideoWallpaperStore.singleVideoSpec(activity.applicationContext).toJson().toString())
                }
                "singleVideoSpecUpdate" -> {
                    runCatching {
                        val raw = JSONObject(call.argument<String>("spec").orEmpty())
                        val spec = WallpaperClipSpec.fromJson(raw)
                        VideoWallpaperStore.updateSingleVideoSpec(activity.applicationContext, spec)
                        spec.toJson().toString()
                    }.onSuccess { result.success(it) }
                        .onFailure { unavailable(result) }
                }
                "webList" -> queueCall(result) {
                    org.json.JSONArray(
                        WebLibrary(activity.applicationContext)
                            .listEntries()
                            .map { JSONObject(it) },
                    ).toString()
                }
                "webGetConfig" -> {
                    val id = call.argument<String>("id").orEmpty()
                    val app = activity.applicationContext
                    runCatching {
                        val store = WebWallpaperStore(app)
                        val cfg = store.get(id)
                        val lib = WebLibrary(app)
                        val project = runCatching { lib.project(id) }.getOrElse { JSONObject() }
                        val (_, values) = store.runtimeState(id)
                        JSONObject()
                            .put("id", id)
                            .put("fps", cfg.fps)
                            .put("scale", cfg.scale)
                            .put("rotation", cfg.rotation)
                            .put("frameMode", cfg.frameMode)
                            .put("zoom", cfg.zoom)
                            .put("panX", cfg.panX)
                            .put("panY", cfg.panY)
                            .put("networkMode", cfg.networkMode)
                            .put("gyroParallax", cfg.gyroParallax)
                            .put("gyroSensitivity", cfg.gyroSensitivity)
                            .put("audioSpectrum", cfg.audioSpectrum)
                            .put("muted", cfg.muted)
                            .put("mediaBridgeEnabled", WebMediaBridge.enabled(app))
                            .put("gyroAvailable", WebGyroParallax.available(app))
                            .put("properties", JSONObject(values.mapValues { it.value }))
                            .put("projectProperties", project.optJSONObject("general")?.optJSONObject("properties") ?: JSONObject())
                            .toString()
                    }.onSuccess { result.success(it) }
                        .onFailure { result.error("web_wallpaper_error", it.message, null) }
                }
                "webUpdateConfig" -> {
                    val id = call.argument<String>("id").orEmpty()
                    val app = activity.applicationContext
                    runCatching {
                        val store = WebWallpaperStore(app)
                        val cur = store.get(id)
                        val fps = (call.argument<Number>("fps")?.toInt() ?: cur.fps).let { if (it == 60) 60 else 30 }
                        val scale = (call.argument<Number>("scale")?.toDouble() ?: cur.scale)
                            .let { if (it in setOf(0.5, 0.75, 1.0)) it else 0.75 }
                        val rotation = (call.argument<Number>("rotation")?.toInt() ?: cur.rotation)
                            .let { if (it in setOf(0, 90, 180, 270)) it else 0 }
                        val frameMode = call.argument<String>("frameMode")?.takeIf { it in setOf("adaptive", "wide16x9") } ?: cur.frameMode
                        val zoom = (call.argument<Number>("zoom")?.toDouble() ?: cur.zoom).coerceIn(1.0, 2.5)
                        val panX = (call.argument<Number>("panX")?.toDouble() ?: cur.panX).coerceIn(0.0, 1.0)
                        val panY = (call.argument<Number>("panY")?.toDouble() ?: cur.panY).coerceIn(0.0, 1.0)
                        val networkMode = call.argument<String>("networkMode")?.takeIf { it in setOf("off", "trusted", "all") } ?: cur.networkMode
                        val gyro = call.argument<Boolean>("gyroParallax") ?: cur.gyroParallax
                        val gyroSensitivity = (call.argument<Number>("gyroSensitivity")?.toDouble() ?: cur.gyroSensitivity).coerceIn(0.25, 3.0)
                        val spectrum = call.argument<Boolean>("audioSpectrum") ?: cur.audioSpectrum
                        val muted = call.argument<Boolean>("muted") ?: cur.muted
                        store.update(
                            id = id,
                            fps = fps,
                            scale = scale,
                            rotation = rotation,
                            gyroParallax = gyro,
                            audioSpectrum = spectrum,
                            gyroSensitivity = gyroSensitivity,
                        )
                        store.saveWork(
                            id = id,
                            frameMode = frameMode,
                            zoom = zoom,
                            panX = panX,
                            panY = panY,
                            networkMode = networkMode,
                            muted = muted,
                        )
                        call.argument<Map<String, Any?>>("properties")?.let { rawProps ->
                            val sanitized = LinkedHashMap<String, Any>()
                            rawProps.forEach { (k, v) -> if (v != null) sanitized[k] = v }
                            store.setValues(id, sanitized)
                        }
                        true
                    }.onSuccess { result.success(it) }
                        .onFailure { result.error("web_wallpaper_error", it.message, null) }
                }
                "webApply" -> applyWebWallpaper(call.argument<String>("id").orEmpty(), result)
                "webDelete" -> {
                    val id = call.argument<String>("id").orEmpty()
                    io.execute {
                        val ok = runCatching {
                            WebLibrary(activity.applicationContext).delete(id)
                        }.getOrDefault(false)
                        activity.runOnUiThread { result.success(ok) }
                    }
                }
                "webMediaBridgeStatus" -> {
                    result.success(WebMediaBridge.enabled(activity.applicationContext))
                }
                "webOpenNotificationAccess" -> {
                    runCatching {
                        activity.startActivity(
                            Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                        )
                        result.success(true)
                    }.onFailure { result.error("settings_unavailable", it.message, null) }
                }
                "sceneList" -> queueCall(result) {
                    org.json.JSONArray(
                        SceneLibrary(activity.applicationContext)
                            .listEntries()
                            .map { JSONObject(it) },
                    ).toString()
                }
                "sceneConvertMpkg" -> {
                    val id = call.argument<String>("id").orEmpty()
                    val reduction = (call.argument<Number>("reduction")?.toInt() ?: 2)
                        .let { if (it in setOf(1, 2, 4, 8)) it else 2 }
                    io.execute {
                        runCatching {
                            SceneLibrary(activity.applicationContext)
                                .convertToMpkg(id, reduction)
                        }.onSuccess { data ->
                            activity.runOnUiThread { result.success(JSONObject(data).toString()) }
                        }.onFailure { err ->
                            activity.runOnUiThread { result.error("scene_convert_failed", err.message, null) }
                        }
                    }
                }
                "sceneImportOfficial" -> {
                    val id = call.argument<String>("id").orEmpty()
                    runCatching {
                        SceneLibrary(activity.applicationContext)
                            .importToOfficialApp(id)
                    }.onSuccess { result.success(it) }
                        .onFailure { result.error("scene_import_failed", it.message, null) }
                }
                "sceneExportDownloads" -> {
                    val id = call.argument<String>("id").orEmpty()
                    io.execute {
                        runCatching {
                            SceneLibrary(activity.applicationContext)
                                .exportToDownloads(id)
                        }.onSuccess { path ->
                            activity.runOnUiThread { result.success(path) }
                        }.onFailure { err ->
                            activity.runOnUiThread { result.error("scene_export_failed", err.message, null) }
                        }
                    }
                }
                "sceneDelete" -> {
                    val id = call.argument<String>("id").orEmpty()
                    io.execute {
                        val ok = runCatching {
                            SceneLibrary(activity.applicationContext).delete(id)
                        }.getOrDefault(false)
                        activity.runOnUiThread { result.success(ok) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun prepare(input: WallpaperInput, video: Boolean, result: MethodChannel.Result) {
        val now = SystemClock.elapsedRealtime()
        prepared.entries.removeAll {
            if (it.value.expires > now) false else {
                it.value.file.delete()
                true
            }
        }
        if (closed || preparing || prepared.isNotEmpty() || preview != null) {
            unavailable(result)
            return
        }
        preparing = true
        io.execute {
            val file = runCatching {
                if (video) VideoWallpaperStore.prepare(activity, input)
                else WallpaperFiles.prepareImage(activity, input)
            }.getOrNull()
            activity.runOnUiThread {
                preparing = false
                if (file == null || closed) {
                    file?.delete()
                    unavailable(result)
                } else {
                    val token = UUID.randomUUID().toString()
                    prepared[token] = Prepared(file, video, SystemClock.elapsedRealtime() + 60_000)
                    result.success(token)
                }
            }
        }
    }

    private fun launch(token: String?, result: MethodChannel.Result) {
        val selected = prepared.remove(token)
        if (selected == null || selected.expires < SystemClock.elapsedRealtime() || closed ||
            preview != null || activity.isFinishing || activity.isDestroyed || !activity.hasWindowFocus()) {
            selected?.file?.delete()
            unavailable(result)
            return
        }
        if (!WallpaperQueueRuntime.beginPicker()) {
            selected.file.delete()
            unavailable(result)
            return
        }
        try {
            val manager = WallpaperManager.getInstance(activity)
            require(manager.isWallpaperSupported && manager.isSetWallpaperAllowed)
            val uri: Uri?
            val intent: Intent
            if (selected.video) {
                require(activity.packageManager.hasSystemFeature(PackageManager.FEATURE_LIVE_WALLPAPER))
                uri = null
                VideoWallpaperStore.begin(activity, VideoWallpaperStore.identifier(selected.file))
                intent = Intent(WallpaperManager.ACTION_CHANGE_LIVE_WALLPAPER).putExtra(
                    WallpaperManager.EXTRA_LIVE_WALLPAPER_COMPONENT,
                    ComponentName(activity, WowPaperVideoService::class.java),
                )
            } else {
                uri = FileProvider.getUriForFile(activity, "${activity.packageName}.wallpaper", selected.file)
                intent = manager.getCropAndSetWallpaperIntent(uri).apply {
                    clipData = ClipData.newRawUri("Wallpaper", uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
            }
            val (launched, usedFallback) = startPickerWithFallback(intent, isLive = selected.video)
            if (!launched) throw IllegalStateException("Cannot launch wallpaper picker")
            preview = Preview(
                file = selected.file,
                uri = uri,
                reply = result,
                openedAtMs = SystemClock.elapsedRealtime(),
                fallbackChooser = usedFallback,
            )
        } catch (_: Exception) {
            if (selected.video) {
                runCatching { VideoWallpaperStore.finish(activity, VideoWallpaperStore.identifier(selected.file), false) }
            } else {
                preview?.let(::discardImage)
            }
            preview = null
            selected.file.delete()
            WallpaperQueueRuntime.endPicker()
            unavailable(result)
        }
    }

    /** Launches directed live wallpaper intent with WallForge-style chooser fallback. */
    private fun startPickerWithFallback(directed: Intent, isLive: Boolean): Pair<Boolean, Boolean> {
        val candidates = if (isLive) {
            listOf(
                directed to false,
                Intent(WallpaperManager.ACTION_LIVE_WALLPAPER_CHOOSER) to true,
                Intent(Intent.ACTION_SET_WALLPAPER) to true,
            )
        } else {
            listOf(directed to false)
        }
        for ((intent, fallback) in candidates) {
            try {
                @Suppress("DEPRECATION")
                activity.startActivityForResult(intent, REQUEST_WALLPAPER)
                return true to fallback
            } catch (_: android.content.ActivityNotFoundException) {
                continue
            }
        }
        return false to false
    }

    private fun applyWebWallpaper(id: String, result: MethodChannel.Result) {
        if (closed || preview != null || activity.isFinishing || activity.isDestroyed || !activity.hasWindowFocus()) {
            unavailable(result)
            return
        }
        val app = activity.applicationContext
        if (!WebLibrary(app).contains(id)) {
            result.error("web_wallpaper_missing", "找不到本地网页壁纸", null)
            return
        }
        WebWallpaperStore(app).update(id = id)
        if (VideoWallpaperStore.activateWebOnLiveService(app, id)) {
            WallpaperQueueRuntime.executor.execute {
                runCatching { WallpaperQueueRuntime.pauseForLiveWallpaper(app) }
            }
            result.success("hot_reloaded")
            return
        }
        if (!WallpaperQueueRuntime.beginPicker()) {
            unavailable(result)
            return
        }
        try {
            val manager = WallpaperManager.getInstance(activity)
            require(manager.isWallpaperSupported && manager.isSetWallpaperAllowed)
            require(activity.packageManager.hasSystemFeature(PackageManager.FEATURE_LIVE_WALLPAPER))
            VideoWallpaperStore.begin(activity, "${VideoWallpaperStore.webPrefix}$id")
            val intent = Intent(WallpaperManager.ACTION_CHANGE_LIVE_WALLPAPER).putExtra(
                WallpaperManager.EXTRA_LIVE_WALLPAPER_COMPONENT,
                ComponentName(activity, WowPaperVideoService::class.java),
            )
            val (launched, usedFallback) = startPickerWithFallback(intent, isLive = true)
            if (!launched) throw IllegalStateException("Cannot launch live wallpaper picker")
            preview = Preview(
                file = null,
                uri = null,
                reply = result,
                webId = id,
                openedAtMs = SystemClock.elapsedRealtime(),
                fallbackChooser = usedFallback,
            )
        } catch (_: Exception) {
            runCatching { VideoWallpaperStore.finish(activity, "${VideoWallpaperStore.webPrefix}$id", false) }
            preview = null
            WallpaperQueueRuntime.endPicker()
            unavailable(result)
        }
    }

    private fun replaceClipMedia(
        clipId: String?,
        bytes: ByteArray?,
        ext: String,
        draft: String?,
        resetFraming: Boolean,
        result: MethodChannel.Result,
    ) {
        if (closed || clipId.isNullOrEmpty() || bytes == null || bytes.isEmpty()) {
            unavailable(result)
            return
        }
        val safeExt = ext.lowercase().takeIf { it in setOf("png", "jpg", "webp") } ?: "png"
        val app = activity.applicationContext
        queueCall(result) {
            val dir = WallpaperFiles.imageDirectory(app).apply { mkdirs() }
            val temp = File(dir, "${UUID.randomUUID()}.$safeExt")
            try {
                temp.writeBytes(bytes)
                WallpaperQueueRuntime.replaceClipMedia(app, clipId, temp, draft, resetFraming)
            } finally {
                temp.delete()
            }
        }
    }

    private fun applyTimeline(draft: String?, result: MethodChannel.Result) {
        if (closed || preview != null || activity.isFinishing || activity.isDestroyed || !activity.hasWindowFocus()) {
            unavailable(result)
            return
        }
        val app = activity.applicationContext
        WallpaperQueueRuntime.executor.execute {
            val committed = runCatching { WallpaperQueueRuntime.commitDraft(app, draft) }.getOrNull()
            val hasEntries = WallpaperQueueRuntime.hasCommittedEntries(app)
            if (committed == null || !hasEntries) {
                activity.runOnUiThread { unavailable(result) }
                return@execute
            }
            // If WowPaperVideoService is already active on home/lock screen, hot-reload immediately.
            val hotReloaded = runCatching { VideoWallpaperStore.activateTimelineOnLiveService(app) }
                .getOrDefault(false)
            if (hotReloaded) {
                runCatching { WallpaperQueueRuntime.pauseForLiveWallpaper(app) }
                val latest = runCatching {
                    val raw = if (draft == null) WallpaperQueueRuntime.snapshot(app)
                    else WallpaperQueueRuntime.draftSnapshot(app, draft)
                    JSONObject(raw).put("applyOutcome", "hot_reloaded").toString()
                }.getOrNull()
                activity.runOnUiThread {
                    if (latest == null) unavailable(result) else result.success(latest)
                }
                return@execute
            }
            activity.runOnUiThread {
                if (closed || preview != null || activity.isFinishing || activity.isDestroyed ||
                    !activity.hasWindowFocus() || !WallpaperQueueRuntime.beginPicker()
                ) {
                    unavailable(result)
                    return@runOnUiThread
                }
                try {
                    val manager = WallpaperManager.getInstance(activity)
                    require(manager.isWallpaperSupported && manager.isSetWallpaperAllowed)
                    require(activity.packageManager.hasSystemFeature(PackageManager.FEATURE_LIVE_WALLPAPER))
                    VideoWallpaperStore.begin(activity, VideoWallpaperStore.timelineId)
                    val intent = Intent(WallpaperManager.ACTION_CHANGE_LIVE_WALLPAPER).putExtra(
                        WallpaperManager.EXTRA_LIVE_WALLPAPER_COMPONENT,
                        ComponentName(activity, WowPaperVideoService::class.java),
                    )
                    preview = Preview(file = null, uri = null, reply = result, timelineDraft = draft)
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(intent, REQUEST_WALLPAPER)
                } catch (_: Exception) {
                    runCatching { VideoWallpaperStore.finish(activity, VideoWallpaperStore.timelineId, false) }
                    preview = null
                    WallpaperQueueRuntime.endPicker()
                    unavailable(result)
                }
            }
        }
    }

    private fun enqueue(token: String?, title: String, draft: String?, result: MethodChannel.Result) {
        val selected = prepared.remove(token)
        if (selected == null || selected.expires < SystemClock.elapsedRealtime() ||
            closed || activity.isFinishing || activity.isDestroyed || !activity.hasWindowFocus()) {
            selected?.file?.delete()
            unavailable(result)
            return
        }
        queueCall(result) {
            try {
                WallpaperQueueRuntime.enqueue(activity.applicationContext, selected.file, title, draft)
            } finally {
                selected.file.delete()
            }
        }
    }

    private fun queueCall(result: MethodChannel.Result, action: () -> String) {
        WallpaperQueueRuntime.executor.execute {
            val value = runCatching(action).getOrNull()
            activity.runOnUiThread {
                if (value == null) unavailable(result) else result.success(value)
            }
        }
    }

    private fun pickQueueMedia(draft: String?, result: MethodChannel.Result) {
        if (closed || activity.isFinishing || activity.isDestroyed || !activity.hasWindowFocus() || isPreviewing) {
            unavailable(result)
            return
        }
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                type = "*/*"
                putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "video/*"))
                addCategory(Intent.CATEGORY_OPENABLE)
                putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            }
            val picker = activity.packageManager.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
                ?.activityInfo ?: throw SecurityException("No system file picker")
            require((picker.applicationInfo.flags and ApplicationInfo.FLAG_SYSTEM) != 0)
            intent.component = ComponentName(picker.packageName, picker.name)
            queuePicker = result
            pickerDraft = draft
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, REQUEST_QUEUE_IMAGES)
        } catch (_: Exception) {
            queuePicker = null
            pickerDraft = null
            unavailable(result)
        }
    }

    private fun importQueueMedia(data: Intent?, draft: String?, result: MethodChannel.Result) {
        val clip = data?.clipData
        val count = clip?.itemCount ?: if (data?.data != null) 1 else 0
        val selected = if (clip == null) listOfNotNull(data?.data)
            else List(minOf(count, 32)) { clip.getItemAt(it).uri }.filterNotNull().distinct()
        val app = activity.applicationContext
        io.execute {
            var added = 0
            for (uri in selected) {
                if (Thread.currentThread().isInterrupted) break
                try {
                    // A picker request for local data is advisory to providers.
                    // Use only Android's on-device document authorities.
                    require(uri.scheme == "content" && uri.query == null && uri.fragment == null &&
                        uri.authority in localDocuments && DocumentsContract.isDocumentUri(app, uri))
                    val provider = app.packageManager.resolveContentProvider(requireNotNull(uri.authority), 0)
                    require(provider != null &&
                        (provider.applicationInfo.flags and ApplicationInfo.FLAG_SYSTEM) != 0)
                    val resolver = app.contentResolver
                    val mime = resolver.getType(uri).orEmpty()
                    require(mime.startsWith("image/") || mime.startsWith("video/"))
                    val title = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                        ?.use { if (it.moveToFirst()) it.getString(0) else null }.orEmpty()
                    val file = if (mime.startsWith("video/")) VideoWallpaperStore.stage(app, uri)
                        else WallpaperFiles.stageImage(app, uri)
                    try {
                        val outcome = WallpaperQueueRuntime.executor
                            .submit<String> { WallpaperQueueRuntime.enqueue(app, file, title, draft) }.get()
                        if (outcome == "added") added++
                    } finally {
                        file.delete()
                    }
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    break
                } catch (_: Exception) {
                    // Mixed selections retain the successfully added local items.
                    // The result reports the remaining items as skipped.
                }
            }
            queueCall(result) {
                val state = if (draft == null) WallpaperQueueRuntime.snapshot(app)
                    else WallpaperQueueRuntime.draftSnapshot(app, draft)
                JSONObject(state).put("added", added)
                    .put("skipped", count - added).toString()
            }
        }
    }

    fun onActivityResult(request: Int, result: Int, data: Intent?): Boolean {
        if (request == REQUEST_QUEUE_IMAGES) {
            queuePicker?.let {
                val draft = pickerDraft
                queuePicker = null
                pickerDraft = null
                if (result == Activity.RESULT_OK) importQueueMedia(data, draft, it) else it.success(null)
            }
            return true
        }
        if (request != REQUEST_WALLPAPER) return false
        preview?.let {
            preview = null
            val confirmed = when (result) {
                Activity.RESULT_OK -> true
                Activity.RESULT_CANCELED -> false
                else -> null
            }
            if (it.uri != null) {
                if (confirmed == false) discardImage(it) else keepImageForReceiver(it)
                it.reply.success(outcome(confirmed))
            } else if (it.webId != null) {
                val targetId = "${VideoWallpaperStore.webPrefix}${it.webId}"
                val elapsed = if (it.openedAtMs > 0L) SystemClock.elapsedRealtime() - it.openedAtMs else Long.MAX_VALUE
                if (!it.fallbackChooser && confirmed == false && elapsed < 1000L) {
                    // Some OEM ROMs instantly cancel the directed live wallpaper screen; retry chooser.
                    val fallback = Intent(WallpaperManager.ACTION_LIVE_WALLPAPER_CHOOSER)
                    val launched = runCatching {
                        @Suppress("DEPRECATION")
                        activity.startActivityForResult(fallback, REQUEST_WALLPAPER)
                        true
                    }.getOrDefault(false)
                    if (launched) {
                        preview = it.copy(fallbackChooser = true, openedAtMs = SystemClock.elapsedRealtime())
                        return true
                    }
                }
                val applied = runCatching { VideoWallpaperStore.finish(activity, targetId, confirmed) }
                if (confirmed == true || applied.getOrDefault(false)) {
                    WallpaperQueueRuntime.executor.execute {
                        runCatching { WallpaperQueueRuntime.pauseForLiveWallpaper(activity.applicationContext) }
                    }
                }
                it.reply.success(
                    when {
                        applied.getOrDefault(false) -> "confirmed"
                        applied.isSuccess && confirmed == false -> "cancelled"
                        else -> "unknown"
                    },
                )
            } else if (it.file == null) {
                // Live timeline wallpaper picker finished.
                val applied = runCatching {
                    VideoWallpaperStore.finish(activity, VideoWallpaperStore.timelineId, confirmed)
                }
                val isApplied = applied.getOrDefault(false)
                val code = when {
                    isApplied -> "confirmed"
                    applied.isSuccess && confirmed == false -> "cancelled"
                    else -> "unknown"
                }
                val app = activity.applicationContext
                val draft = it.timelineDraft
                queueCall(it.reply) {
                    if (confirmed == true || isApplied) {
                        runCatching { WallpaperQueueRuntime.pauseForLiveWallpaper(app) }
                    }
                    val raw = if (draft == null) WallpaperQueueRuntime.snapshot(app)
                    else runCatching { WallpaperQueueRuntime.draftSnapshot(app, draft) }
                        .getOrElse { WallpaperQueueRuntime.snapshot(app) }
                    JSONObject(raw).put("applyOutcome", code).toString()
                }
            } else {
                val applied = runCatching {
                    VideoWallpaperStore.finish(activity, VideoWallpaperStore.identifier(it.file), confirmed)
                }
                if (confirmed == true || applied.getOrDefault(false)) WallpaperQueueRuntime.executor.execute {
                    runCatching { WallpaperQueueRuntime.pauseForLiveWallpaper(activity.applicationContext) }
                }
                it.reply.success(when {
                    applied.getOrDefault(false) -> "confirmed"
                    applied.isSuccess && confirmed == false -> "cancelled"
                    else -> "unknown"
                })
            }
            WallpaperQueueRuntime.endPicker()
        }
        return true
    }

    private fun outcome(confirmed: Boolean?): String = when (confirmed) {
        true -> "confirmed"
        false -> "cancelled"
        null -> "unknown"
    }

    private fun discardImage(preview: Preview) {
        preview.uri?.let {
            runCatching { activity.revokeUriPermission(it, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
        }
        preview.file?.delete()
    }

    private fun keepImageForReceiver(preview: Preview) {
        val uri = requireNotNull(preview.uri)
        val context = activity.applicationContext
        val file = requireNotNull(preview.file)
        // An activity result is not a read-completion callback. Keep the
        // bounded staged file through handoff, including brief receiver delays.
        Handler(Looper.getMainLooper()).postDelayed({
            runCatching { context.revokeUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
            file.delete()
        }, 5 * 60_000L)
    }

    private fun unavailable(result: MethodChannel.Result) {
        result.error("wallpaper_unavailable", "Cannot prepare or open the system wallpaper picker.", null)
    }

    fun close(clearHandler: Boolean) {
        closed = true
        if (clearHandler) channel.setMethodCallHandler(null)
        io.shutdownNow()
        prepared.values.forEach { it.file.delete() }
        prepared.clear()
        // A system cropper can outlive this activity. Its URI remains readable
        // until its temporary grant expires; old handoff files are reclaimed.
        preview?.let {
            WallpaperQueueRuntime.endPicker()
            it.reply.success(if (it.file == null) null else "unknown")
        }
        preview = null
        queuePicker?.success(null)
        queuePicker = null
        pickerDraft = null
        val abandoned = draftIds.toList()
        draftIds.clear()
        if (abandoned.isNotEmpty()) WallpaperQueueRuntime.executor.execute {
            abandoned.forEach { runCatching { WallpaperQueueRuntime.discardDraft(activity.applicationContext, it) } }
        }
    }

    private companion object {
        const val REQUEST_WALLPAPER = 4110
        const val REQUEST_QUEUE_IMAGES = 4112
        val localDocuments = setOf(
            "com.android.externalstorage.documents",
            "com.android.providers.media.documents",
            "com.android.providers.downloads.documents",
        )
    }
}
