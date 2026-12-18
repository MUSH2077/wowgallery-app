package io.wowgallery.wowgallery.wallpaper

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
            preview = Preview(selected.file, uri, result)
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, REQUEST_WALLPAPER)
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
