package io.wowgallery.wowgallery.wallpaper

import io.wowgallery.wowgallery.wallpaper.web.WebLibrary

import android.app.WallpaperManager
import android.content.Context
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.Build
import java.io.File
import java.io.IOException
import java.util.UUID

// A normal cancellation never selects the pending file. After losing the
// activity, the system target must actually have changed before recovery.
internal fun videoWallpaperTargets(
    confirmed: Boolean?,
    engineTargets: Int,
    changedTargets: Int,
    activeTargets: Int,
): Int = when (confirmed) {
    false -> 0
    null -> changedTargets and activeTargets and (if (engineTargets != 0) engineTargets else activeTargets)
    true -> activeTargets and when {
        engineTargets != 0 -> engineTargets
        changedTargets != 0 -> changedTargets
        Integer.bitCount(activeTargets) == 1 -> activeTargets
        else -> 0
    }
}

internal object VideoWallpaperStore {
    const val activeHome = "home"
    const val activeLock = "lock"
    const val timelineId = "timeline"
    const val singleVideoSpecKey = "single-video-spec"
    const val webPrefix = "web:"
    private const val pending = "pending"
    private const val beforeHome = "before-home"
    private const val beforeLock = "before-lock"
    private const val applyTargets = "targets"
    private const val systemAccepted = "system-accepted"
    private const val maxBytes = 512L * 1024 * 1024
    private const val storageBudget = 4 * maxBytes
    private const val orphanAgeMillis = 24L * 60 * 60 * 1000
    private val identifier = Regex("[a-f0-9-]{36}")
    private val inUse = mutableMapOf<String, Int>()
    private val cancelled = mutableSetOf<String>()
    private val flags = intArrayOf(WallpaperManager.FLAG_SYSTEM, WallpaperManager.FLAG_LOCK)

    fun preferences(context: Context) = context.getSharedPreferences("wowpaper-video", Context.MODE_PRIVATE)
    private fun directory(context: Context) = File(context.filesDir, "wowpaper-video")
    fun identifier(file: File) = file.nameWithoutExtension

    fun file(context: Context, id: String?): File? =
        id?.takeIf(identifier::matches)?.let { File(directory(context), "$it.video") }?.takeIf { it.isFile }

    fun prepare(context: Context, input: WallpaperInput): File {
        val mime = input.check(context, video = true)
        return stage(context, input.uri, explicitMime = mime)
    }

    /** A caller must first establish an authorized on-device read grant. */
    fun stage(context: Context, uri: Uri, explicitMime: String? = null): File {
        val mime = explicitMime ?: context.contentResolver.getType(uri)
        require(mime in setOf("video/mp4", "video/webm", "video/x-matroska"))
        val dir = directory(context).apply { mkdirs() }
        collect(context)
        val remaining = storageBudget - dir.listFiles().orEmpty().sumOf { it.length() }
        require(remaining > 0)
        val id = UUID.randomUUID().toString()
        val temporary = File(dir, "$id.tmp")
        val extractor = MediaExtractor()
        try {
            WallpaperFiles.copy(context, uri, temporary, minOf(maxBytes, remaining))
            extractor.setDataSource(temporary.path)
            val codecs = MediaCodecList(MediaCodecList.REGULAR_CODECS)
            require((0 until extractor.trackCount).any { index ->
                val format = extractor.getTrackFormat(index)
                format.getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true &&
                    codecs.findDecoderForFormat(format) != null
            })
            return File(dir, "$id.video").also {
                if (!temporary.renameTo(it)) throw IOException("Cannot retain video wallpaper")
            }
        } finally {
            extractor.release()
            temporary.delete()
        }
    }

    fun isValidTarget(context: Context, id: String?): Boolean = when {
        id == timelineId -> WallpaperQueueRuntime.hasCommittedEntries(context)
        id != null && id.startsWith(webPrefix) ->
            WebLibrary(context)
                .contains(id.removePrefix(webPrefix))
        else -> file(context, id) != null
    }

    fun singleVideoSpec(context: Context): WallpaperClipSpec {
        val raw = preferences(context).getString(singleVideoSpecKey, null)
            ?: return WallpaperClipSpec.defaultSingleVideo
        return runCatching {
            WallpaperClipSpec.fromJson(org.json.JSONObject(raw))
        }.getOrDefault(WallpaperClipSpec.defaultSingleVideo)
    }

    fun updateSingleVideoSpec(context: Context, spec: WallpaperClipSpec) {
        check(
            preferences(context)
                .edit()
                .putString(singleVideoSpecKey, spec.toJson().toString())
                .commit(),
        )
    }

    @Synchronized
    fun activateWebOnLiveService(context: Context, webId: String): Boolean {
        val targetId = "$webPrefix$webId"
        if (!isServiceActive(context) || !isValidTarget(context, targetId)) {
            return false
        }
        val manager = WallpaperManager.getInstance(context)
        val store = preferences(context)
        val editor = store.edit()
        var updated = false
        for (target in flags) {
            val info = runCatching {
                if (Build.VERSION.SDK_INT >= 34) manager.getWallpaperInfo(target)
                else if (target == WallpaperManager.FLAG_SYSTEM) manager.wallpaperInfo
                else null
            }.getOrNull()
            if (info != null && info.packageName == context.packageName &&
                info.serviceName == WowPaperVideoService::class.java.name) {
                editor.putString(if (target == WallpaperManager.FLAG_SYSTEM) activeHome else activeLock, targetId)
                updated = true
            }
        }
        if (updated) check(editor.commit())
        return updated
    }

    fun isServiceActive(context: Context): Boolean {
        val manager = WallpaperManager.getInstance(context)
        return flags.any { target ->
            val info = runCatching {
                if (Build.VERSION.SDK_INT >= 34) manager.getWallpaperInfo(target)
                else if (target == WallpaperManager.FLAG_SYSTEM) manager.wallpaperInfo
                else null
            }.getOrNull()
            info != null && info.packageName == context.packageName &&
                info.serviceName == WowPaperVideoService::class.java.name
        }
    }

    fun isTimelineLive(context: Context): Boolean {
        if (!isServiceActive(context)) return false
        val store = preferences(context)
        return store.getString(activeHome, null) == timelineId ||
            store.getString(activeLock, null) == timelineId
    }

    @Synchronized
    fun activateTimelineOnLiveService(context: Context): Boolean {
        if (!isServiceActive(context) || !WallpaperQueueRuntime.hasCommittedEntries(context)) {
            return false
        }
        val manager = WallpaperManager.getInstance(context)
        val store = preferences(context)
        val editor = store.edit()
        var updated = false
        for (target in flags) {
            val info = runCatching {
                if (Build.VERSION.SDK_INT >= 34) manager.getWallpaperInfo(target)
                else if (target == WallpaperManager.FLAG_SYSTEM) manager.wallpaperInfo
                else null
            }.getOrNull()
            if (info != null && info.packageName == context.packageName &&
                info.serviceName == WowPaperVideoService::class.java.name) {
                editor.putString(if (target == WallpaperManager.FLAG_SYSTEM) activeHome else activeLock, timelineId)
                updated = true
            }
        }
        if (updated) check(editor.commit())
        return updated
    }

    @Synchronized
    fun begin(context: Context, id: String) {
        recover(context)
        val manager = WallpaperManager.getInstance(context)
        val store = preferences(context)
        // We are launching a new picker from a foreground activity. If an
        // older orphan could not be proven active, it is no longer a preview.
        check(store.edit()
            .putString(pending, id)
            .putInt(beforeHome, manager.getWallpaperId(WallpaperManager.FLAG_SYSTEM))
            .putInt(beforeLock, manager.getWallpaperId(WallpaperManager.FLAG_LOCK))
            .putInt(applyTargets, 0)
            .putBoolean(systemAccepted, false)
            .commit())
    }

    fun candidate(context: Context): String? = preferences(context).getString(pending, null)

    fun awaitingActivation(context: Context): Boolean {
        val store = preferences(context)
        return store.getString(pending, null) != null &&
            (store.getBoolean(systemAccepted, false) || store.getInt(applyTargets, 0) != 0)
    }

    @Synchronized
    fun markApplying(context: Context, id: String, flags: Int): Boolean {
        val store = preferences(context)
        return candidate(context) == id && isValidTarget(context, id) &&
            store.edit().putInt(applyTargets, flags).commit()
    }

    @Synchronized
    fun recover(context: Context) {
        val id = candidate(context) ?: return
        finish(context, id, confirmed = null)
    }

    /** Commit only to targets that actually use this service. No wallpaper
     * system write is issued by the store, including on error or recovery. */
    @Synchronized
    fun finish(context: Context, id: String, confirmed: Boolean?): Boolean {
        val store = preferences(context)
        if (candidate(context) != id) {
            return listOf(activeHome, activeLock).any { store.getString(it, null) == id }
        }
        val manager = WallpaperManager.getInstance(context)
        var active = 0
        var changed = 0
        for (target in flags) {
            val info = runCatching {
                if (Build.VERSION.SDK_INT >= 34) manager.getWallpaperInfo(target)
                else if (target == WallpaperManager.FLAG_SYSTEM) manager.wallpaperInfo
                else null
            }.getOrNull()
            if (info == null || info.packageName != context.packageName ||
                info.serviceName != WowPaperVideoService::class.java.name) continue
            active = active or target
            val key = if (target == WallpaperManager.FLAG_SYSTEM) beforeHome else beforeLock
            if (manager.getWallpaperId(target) != store.getInt(key, Int.MIN_VALUE)) changed = changed or target
        }
        val accepted = confirmed ?: true.takeIf { store.getBoolean(systemAccepted, false) }
        val selected = if (!isValidTarget(context, id)) 0
            else videoWallpaperTargets(accepted, store.getInt(applyTargets, 0), changed, active)
        if (confirmed != false && selected == 0) {
            // Some pickers report success before WallpaperManager exposes the
            // new target. Preserve the candidate for the recreated engine.
            if (confirmed == true) check(store.edit().putBoolean(systemAccepted, true).commit())
            return false
        }
        val editor = store.edit().remove(pending).remove(beforeHome).remove(beforeLock)
            .remove(applyTargets).remove(systemAccepted)
        for (target in flags) {
            if (selected and target != 0) {
                editor.putString(if (target == WallpaperManager.FLAG_SYSTEM) activeHome else activeLock, id)
            }
        }
        check(editor.commit())
        if (confirmed == false && changed == 0 && id != timelineId &&
            store.getString(activeHome, null) != id &&
            store.getString(activeLock, null) != id) {
            if (id in inUse) cancelled.add(id) else file(context, id)?.delete()
        }
        // On API 36 the framework may already have persisted a description
        // bearing this ID. Orphan collection waits before removing files
        // without a confirmed target or an engine lease.
        collect(context)
        return selected != 0
    }

    fun active(context: Context, flags: Int): String? {
        val store = preferences(context)
        return if (flags == WallpaperManager.FLAG_LOCK) store.getString(activeLock, null)
            ?: store.getString(activeHome, null)
        else store.getString(activeHome, null)
    }

    @Synchronized
    fun retain(id: String) {
        inUse[id] = (inUse[id] ?: 0) + 1
    }

    @Synchronized
    fun release(context: Context, id: String) {
        val count = inUse[id] ?: return
        if (count == 1) {
            inUse.remove(id)
            if (cancelled.remove(id)) file(context, id)?.delete()
        } else inUse[id] = count - 1
    }

    @Synchronized
    private fun collect(context: Context) {
        val store = preferences(context)
        val retained = listOf(pending, activeHome, activeLock).map { store.getString(it, null) }.toSet()
        directory(context).listFiles()?.forEach { file ->
            val id = identifier(file)
            if (identifier.matches(id) && file.extension in setOf("video", "tmp") &&
                id !in retained && id !in inUse &&
                System.currentTimeMillis() - file.lastModified() > orphanAgeMillis) file.delete()
        }
    }
}
