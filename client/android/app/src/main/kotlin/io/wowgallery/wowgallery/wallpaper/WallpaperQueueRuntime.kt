package io.wowgallery.wowgallery.wallpaper

import android.app.AlarmManager
import android.app.KeyguardManager
import android.app.PendingIntent
import android.app.WallpaperManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Rect
import android.media.MediaMetadataRetriever
import android.os.BatteryManager
import android.os.Build
import android.os.SystemClock
import android.util.DisplayMetrics
import android.view.WindowManager
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.roundToInt
import kotlin.random.Random

/**
 * One durable state for Flutter controls, live timeline wallpaper playback, and
 * background rotation alarms. Entries reference content-addressed app-owned
 * files by [asset] while holding an independent instance [id] so the same
 * media can appear multiple times with independent framing, trim, and duration.
 */
internal object WallpaperQueueRuntime {
    private const val maxItems = 128
    private const val maxBytes = 512L * 1024 * 1024
    private const val alarmRequest = 4111
    const val prefName = "wowpaper-queue"
    const val prefVersionKey = "timeline-version"
    private val fileId = Regex("[a-f0-9]{64}\\.(jpg|png|heic|avif|bmp|webp|video)")
    val executor = Executors.newSingleThreadExecutor()

    private data class Draft(var baseline: String, var state: JSONObject)
    private val drafts = mutableMapOf<String, Draft>()
    private val systemUse = AtomicInteger()

    fun beginPicker() = systemUse.compareAndSet(0, 1)
    fun endPicker() { systemUse.compareAndSet(1, 0) }

    fun prefs(context: Context) = context.getSharedPreferences(prefName, Context.MODE_PRIVATE)
    private fun directory(context: Context) = File(context.filesDir, "wowpaper-queue")
    private fun load(context: Context): JSONObject {
        val raw = JSONObject(prefs(context).getString("state", "{}")!!)
        normalizeEntries(raw)
        return raw
    }

    private fun save(context: Context, state: JSONObject, bumpVersion: Boolean = false) {
        val store = prefs(context)
        val editor = store.edit().putString("state", state.toString())
        if (bumpVersion) {
            editor.putLong(prefVersionKey, store.getLong(prefVersionKey, 0L) + 1L)
        }
        check(editor.commit())
    }

    /** Ensure every entry has an independent instance `id` and a valid `asset` file name. */
    private fun normalizeEntries(state: JSONObject) {
        val array = state.optJSONArray("entries") ?: return
        var changed = false
        for (i in 0 until array.length()) {
            val item = array.optJSONObject(i) ?: continue
            val id = item.optString("id")
            val asset = item.optString("asset")
            if (asset.isEmpty() && fileId.matches(id)) {
                item.put("asset", id)
                changed = true
            }
            if (id.isEmpty()) {
                item.put("id", UUID.randomUUID().toString())
                changed = true
            }
        }
        if (changed) state.put("entries", array)
    }

    private fun assetOf(item: JSONObject): String =
        item.optString("asset").ifEmpty { item.optString("id") }

    private fun entries(state: JSONObject): List<JSONObject> = objects(state.optJSONArray("entries"))
    private fun objects(array: JSONArray?): List<JSONObject> =
        List(array?.length() ?: 0) { i -> array!!.getJSONObject(i) }

    private fun storedFile(context: Context, asset: String): File {
        require(fileId.matches(asset))
        return File(directory(context), asset)
    }

    fun hasCommittedEntries(context: Context): Boolean =
        committedTimeline(context).isNotEmpty()

    fun isScrollWithPages(context: Context): Boolean =
        load(context).optBoolean("scrollWithPages", false)

    fun applyTargetFlags(state: JSONObject): Int = when (state.optString("applyTarget", "both")) {
        "home" -> WallpaperManager.FLAG_SYSTEM
        "lock" -> WallpaperManager.FLAG_LOCK
        else -> WallpaperManager.FLAG_SYSTEM or WallpaperManager.FLAG_LOCK
    }

    /** Full physical screen size including system bars so wallpapers never shift vertically. */
    fun realDisplaySize(context: Context): Pair<Int, Int> {
        val wm = context.getSystemService(WindowManager::class.java)
        if (wm != null) {
            if (Build.VERSION.SDK_INT >= 30) {
                val bounds = wm.maximumWindowMetrics.bounds
                if (bounds.width() > 0 && bounds.height() > 0) {
                    return bounds.width() to bounds.height()
                }
            } else {
                val dm = DisplayMetrics()
                @Suppress("DEPRECATION")
                wm.defaultDisplay?.getRealMetrics(dm)
                if (dm.widthPixels > 0 && dm.heightPixels > 0) {
                    return dm.widthPixels to dm.heightPixels
                }
            }
        }
        val metrics = context.resources.displayMetrics
        return metrics.widthPixels.coerceAtLeast(1) to metrics.heightPixels.coerceAtLeast(1)
    }

    /** Snapshot of committed timeline clips + resolved app-owned files for WowPaperVideoService. */
    fun committedTimeline(context: Context): List<Pair<WallpaperClipSpec, File>> {
        val state = load(context)
        return entries(state).mapNotNull { item ->
            val spec = WallpaperClipSpec.fromJson(item)
            val file = runCatching { storedFile(context, spec.asset) }.getOrNull()
                ?.takeIf { it.isFile } ?: return@mapNotNull null
            spec to file
        }
    }

    fun snapshot(context: Context): String = present(context, load(context))

    private fun track(state: JSONObject) = state.optJSONArray("entries")?.toString() ?: "[]"

    private fun draftState(context: Context, draft: Draft): String {
        val visible = load(context).put("entries", JSONArray(entries(draft.state)))
        return JSONObject(present(context, visible))
            .put("draftDirty", track(draft.state) != draft.baseline).toString()
    }

    fun draftSnapshot(context: Context, id: String): String =
        draftState(context, requireNotNull(drafts[id]))

    fun discardDraft(context: Context, id: String) {
        if (drafts.remove(id) != null) collect(context, entries(load(context)))
    }

    private fun present(context: Context, state: JSONObject): String {
        val response = JSONObject(state.toString())
        val items = entries(state)
        next(context, state, items)?.let { response.put("nextTitle", it.optString("title")) }
        response.put("timelineLive", VideoWallpaperStore.isTimelineLive(context))
        response.put("scrollWithPages", state.optBoolean("scrollWithPages", false))
        response.put("applyTarget", state.optString("applyTarget", "both"))
        response.put("entries", JSONArray(items.map { item ->
            val asset = assetOf(item)
            val file = runCatching { storedFile(context, asset) }.getOrNull()
            JSONObject(item.toString()).apply {
                put("asset", asset)
                if (file != null && file.isFile) put("previewPath", file.path)
            }
        }))
        return response.toString()
    }

    private fun ingestFile(context: Context, prepared: File, committed: JSONObject): Pair<String, File> {
        val digest = MessageDigest.getInstance("SHA-256")
        prepared.inputStream().use {
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = it.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        val asset = digest.digest().joinToString("") { "%02x".format(it) } + "." + prepared.extension
        val destination = storedFile(context, asset)
        collect(context, entries(committed))
        val incomingBytes = if (destination.isFile) 0L else prepared.length()
        require(incomingBytes + directory(context).listFiles().orEmpty().sumOf(File::length) <= maxBytes)
        check(directory(context).isDirectory || directory(context).mkdirs())
        if (!destination.isFile) {
            if (!prepared.renameTo(destination)) {
                prepared.copyTo(destination, overwrite = true)
                prepared.delete()
            }
        }
        return asset to destination
    }

    /**
     * Appends a new clip instance to the queue or draft. Identical media files
     * share a single deduplicated file on disk while each clip receives its own
     * unique UUID so users can reuse the same image/video freely on the timeline.
     */
    fun enqueue(context: Context, prepared: File, title: String, draftId: String? = null): String {
        val committed = load(context)
        val state = if (draftId == null) committed else requireNotNull(drafts[draftId]).state
        val items = entries(state)
        require(items.size < maxItems)
        val (asset, destination) = ingestFile(context, prepared, committed)
        val clipId = UUID.randomUUID().toString()
        val entry = JSONObject()
            .put("id", clipId)
            .put("asset", asset)
            .put("title", title.trim().take(160))
            .put("startMs", 0L)
            .put("endMs", 5_000L)
            .put("scale", 1.0)
            .put("offsetX", 0.0)
            .put("offsetY", 0.0)
            .put("rotationDeg", 0.0)
            .put("dim", 0.0)
            .put("blurBackdrop", true)
            .put("fitMode", "cover")
            .put("playbackSpeed", 1.0)
            .put("transition", "fade")
        if (destination.extension == "video") {
            val reader = MediaMetadataRetriever()
            val duration = try {
                reader.setDataSource(destination.path)
                reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
            } finally {
                reader.release()
            }
            require(duration != null && duration > 0)
            entry.put("video", true)
                .put("sourceDurationMs", duration)
                .put("endMs", minOf(30_000L, duration))
        }
        state.put("entries", JSONArray(items + entry))
        if (draftId == null) {
            save(context, state, bumpVersion = true)
        }
        return "added"
    }

    /** Replaces the media file backing an existing clip (e.g. after editing in the image editor). */
    fun replaceClipMedia(
        context: Context,
        clipId: String,
        prepared: File,
        draftId: String?,
        resetFraming: Boolean = true,
    ): String {
        val committed = load(context)
        val draft = draftId?.let { requireNotNull(drafts[it]) }
        val state = draft?.state ?: committed
        val items = entries(state)
        val item = items.firstOrNull { it.getString("id") == clipId }
            ?: throw IllegalArgumentException("Clip not found")
        val (asset, _) = ingestFile(context, prepared, committed)
        item.put("asset", asset)
        if (resetFraming) {
            item.put("scale", 1.0)
                .put("offsetX", 0.0)
                .put("offsetY", 0.0)
                .put("rotationDeg", 0.0)
        }
        state.put("entries", JSONArray(items))
        if (draft != null) {
            collect(context, entries(committed))
            return draftState(context, draft)
        }
        writeTrack(context, state, items)
        collect(context, items)
        return present(context, state)
    }

    /** Commit any active draft immediately before applying the queue or live timeline. */
    fun commitDraft(context: Context, draftId: String?): String {
        val committed = load(context)
        if (draftId == null) return present(context, committed)
        val draft = drafts[draftId] ?: return present(context, committed)
        val items = entries(draft.state)
        items.forEach { require(storedFile(context, assetOf(it)).isFile) }
        writeTrack(context, committed, items)
        draft.baseline = track(committed)
        draft.state = committed
        collect(context, items)
        return draftState(context, draft)
    }

    fun command(context: Context, method: String, args: Map<*, *>?): String {
        val draftId = args?.get("draft") as? String
        val committed = load(context)
        if (draftId != null) {
            require(draftId.matches(Regex("[a-zA-Z0-9_-]{32}")))
            when (method) {
                "queueState" -> {
                    if (draftId !in drafts) require(drafts.size < 8)
                    val draft = drafts.getOrPut(draftId) { Draft(track(committed), committed) }
                    if (track(draft.state) == draft.baseline) {
                        draft.baseline = track(committed)
                        draft.state = committed
                    }
                    return draftState(context, draft)
                }
                "queueDiscard" -> {
                    discardDraft(context, draftId)
                    return present(context, committed)
                }
                "queueCommit" -> {
                    val draft = requireNotNull(drafts[draftId])
                    val items = entries(draft.state)
                    items.forEach { require(storedFile(context, assetOf(it)).isFile) }
                    writeTrack(context, committed, items)
                    draft.baseline = track(committed)
                    draft.state = committed
                    collect(context, items)
                    return draftState(context, draft)
                }
                "queueClear" -> {
                    // Confirmed clear commits immediately so the user never leaves a stale queue behind.
                    val draft = drafts[draftId]
                    val empty = emptyList<JSONObject>()
                    writeTrack(context, committed, empty)
                    if (draft != null) {
                        draft.baseline = track(committed)
                        draft.state = committed
                    }
                    collect(context, empty)
                    return if (draft != null) draftState(context, draft) else present(context, committed)
                }
            }
            require(
                method in setOf(
                    "queueTrim",
                    "queueReorder",
                    "queueMove",
                    "queueMoveMany",
                    "queueRemove",
                    "queueRemoveMany",
                    "queueDuplicate",
                    "queueUpdateClip",
                ),
            )
        }
        val draft = draftId?.let { requireNotNull(drafts[it]) }
        val state = draft?.state ?: committed
        val items = entries(state).toMutableList()
        val id = args?.get("id") as? String
        when (method) {
            "queueState" -> return present(context, state)
            "queueOptions" -> {
                val value = args?.get("value")
                when (val key = args?.get("key")) {
                    "enabled" -> {
                        state.put("enabled", value == true && items.any(::isStatic))
                        scheduleAndSave(context, state)
                    }
                    "minutes" -> {
                        state.put("minutes", (value as Int).coerceIn(5, 180))
                        scheduleAndSave(context, state)
                    }
                    "shuffle", "avoidRecent", "charging", "unlocked" -> {
                        state.put(key as String, value as Boolean)
                        if (key == "shuffle") state.put("nonce", Random.nextLong())
                        save(context, state)
                    }
                    "scrollWithPages" -> {
                        state.put("scrollWithPages", value as Boolean)
                        save(context, state, bumpVersion = true)
                    }
                    "applyTarget" -> {
                        val target = (value as? String)?.takeIf { it in setOf("both", "home", "lock") } ?: "both"
                        state.put("applyTarget", target)
                        save(context, state)
                    }
                    else -> throw IllegalArgumentException("Unknown wallpaper queue option")
                }
                return present(context, state)
            }
            "queueMove" -> {
                val from = items.indexOfFirst { it.getString("id") == id }
                val direction = args?.get("direction") as? Int ?: 0
                val to = from + direction
                if (from in items.indices && to in items.indices && direction in setOf(-1, 1)) {
                    items.add(to, items.removeAt(from))
                }
            }
            "queueMoveMany" -> {
                val selected = (args?.get("ids") as? List<*>)?.filterIsInstance<String>()?.toSet().orEmpty()
                val direction = (args?.get("direction") as? Number)?.toInt() ?: 0
                val moved = moveSelectedItems(items, selected, direction) { it.getString("id") }
                items.clear()
                items.addAll(moved)
            }
            "queueReorder" -> {
                val from = items.indexOfFirst { it.getString("id") == id }
                val target = args?.get("target") as? String
                val to = items.indexOfFirst { it.getString("id") == target }
                if (from in items.indices && to in items.indices && from != to) {
                    items.add(to, items.removeAt(from))
                }
            }
            "queueTrim" -> {
                val item = items.firstOrNull { it.getString("id") == id }
                    ?: return if (draft != null) draftState(context, draft) else present(context, state)
                val start = (args?.get("startMs") as? Number)?.toLong()
                    ?: throw IllegalArgumentException("Missing clip start")
                val end = (args["endMs"] as? Number)?.toLong()
                    ?: throw IllegalArgumentException("Missing clip end")
                val limit = if (isStatic(item)) 300_000L else item.getLong("sourceDurationMs")
                require(start >= 0 && end <= limit && end - start >= minOf(500L, limit))
                require(!isStatic(item) || start == 0L)
                item.put("startMs", start).put("endMs", end)
            }
            "queueUpdateClip" -> {
                val item = items.firstOrNull { it.getString("id") == id }
                    ?: return if (draft != null) draftState(context, draft) else present(context, state)
                applyClipPatch(item, args)
            }
            "queueDuplicate" -> {
                val index = items.indexOfFirst { it.getString("id") == id }
                if (index in items.indices && items.size < maxItems) {
                    val clone = JSONObject(items[index].toString()).put("id", UUID.randomUUID().toString())
                    items.add(index + 1, clone)
                }
            }
            "queueRemove" -> items.removeAll { it.getString("id") == id }
            "queueRemoveMany" -> {
                val selected = (args?.get("ids") as? List<*>)?.filterIsInstance<String>()?.toSet().orEmpty()
                items.removeAll { it.getString("id") in selected }
            }
            "queueClear" -> items.clear()
            "queueSkip" -> {
                next(context, state, items)?.let { advance(state, it.getString("id")) }
                save(context, state)
                return present(context, state)
            }
            "queueApply" -> {
                val targetFlags = (args?.get("which") as? Number)?.toInt()
                    ?: (WallpaperManager.FLAG_SYSTEM or WallpaperManager.FLAG_LOCK)
                apply(context, state, items, timer = false, requestedId = id, targetFlags = targetFlags)
                scheduleAndSave(context, state)
                return present(context, state)
            }
            else -> throw IllegalArgumentException("Unknown queue action")
        }
        state.put("entries", JSONArray(items))
        if (draft != null) {
            collect(context, entries(committed))
            return draftState(context, draft)
        }
        writeTrack(context, state, items)
        collect(context, items)
        return present(context, state)
    }

    private fun applyClipPatch(item: JSONObject, args: Map<*, *>?) {
        if (args == null) return
        (args["scale"] as? Number)?.toDouble()?.let {
            item.put("scale", it.coerceIn(0.5, 6.0))
        }
        (args["offsetX"] as? Number)?.toDouble()?.let {
            item.put("offsetX", it.coerceIn(-2.0, 2.0))
        }
        (args["offsetY"] as? Number)?.toDouble()?.let {
            item.put("offsetY", it.coerceIn(-2.0, 2.0))
        }
        (args["rotationDeg"] as? Number)?.toDouble()?.let {
            item.put("rotationDeg", it.coerceIn(-360.0, 360.0))
        }
        (args["dim"] as? Number)?.toDouble()?.let {
            item.put("dim", it.coerceIn(0.0, 0.75))
        }
        (args["blurBackdrop"] as? Boolean)?.let {
            item.put("blurBackdrop", it)
        }
        (args["fitMode"] as? String)?.takeIf { it in setOf("cover", "contain") }?.let {
            item.put("fitMode", it)
        }
        (args["playbackSpeed"] as? Number)?.toDouble()?.let {
            item.put("playbackSpeed", it.coerceIn(0.25, 2.0))
        }
        (args["transition"] as? String)?.takeIf { it in setOf("fade", "none") }?.let {
            item.put("transition", it)
        }
        (args["muted"] as? Boolean)?.let { item.put("muted", it) }
        (args["flipHorizontal"] as? Boolean)?.let { item.put("flipHorizontal", it) }
        (args["blur"] as? Number)?.toDouble()?.let { item.put("blur", it.coerceIn(0.0, 24.0)) }
        (args["exposure"] as? Number)?.toDouble()?.let { item.put("exposure", it.coerceIn(-1.0, 1.0)) }
        (args["contrast"] as? Number)?.toDouble()?.let { item.put("contrast", it.coerceIn(0.6, 1.8)) }
        (args["saturation"] as? Number)?.toDouble()?.let { item.put("saturation", it.coerceIn(0.0, 2.0)) }
        (args["warmth"] as? Number)?.toDouble()?.let { item.put("warmth", it.coerceIn(-1.0, 1.0)) }
        (args["tint"] as? Number)?.toDouble()?.let { item.put("tint", it.coerceIn(-1.0, 1.0)) }
        (args["hue"] as? Number)?.toDouble()?.let { item.put("hue", it.coerceIn(-45.0, 45.0)) }
        (args["vignette"] as? Number)?.toDouble()?.let { item.put("vignette", it.coerceIn(0.0, 0.8)) }
        (args["invertColors"] as? Boolean)?.let { item.put("invertColors", it) }
        (args["title"] as? String)?.let {
            item.put("title", it.trim().take(160))
        }
        val start = (args["startMs"] as? Number)?.toLong()
        val end = (args["endMs"] as? Number)?.toLong()
        if (start != null && end != null) {
            val limit = if (isStatic(item)) 300_000L else item.getLong("sourceDurationMs")
            val safeStart = if (isStatic(item)) 0L else start.coerceIn(0L, (limit - minOf(500L, limit)).coerceAtLeast(0L))
            val safeEnd = end.coerceIn(safeStart + minOf(500L, limit), limit)
            item.put("startMs", safeStart).put("endMs", safeEnd)
        }
    }

    private fun writeTrack(context: Context, state: JSONObject, items: List<JSONObject>) {
        state.put("entries", JSONArray(items))
        if (items.isEmpty()) {
            state.put("enabled", false).remove("last")
            state.remove("recent")
            state.remove("nonce")
            scheduleAndSave(context, state, bumpVersion = true)
        } else if (state.optBoolean("enabled") && items.none(::isStatic)) {
            scheduleAndSave(context, state, bumpVersion = true)
        } else {
            save(context, state, bumpVersion = true)
        }
    }

    private fun collect(context: Context, items: List<JSONObject>) {
        val keep = items.map(::assetOf).toMutableSet()
        drafts.values.forEach { draft -> entries(draft.state).mapTo(keep, ::assetOf) }
        directory(context).listFiles()?.forEach {
            if (it.name !in keep && fileId.matches(it.name)) it.delete()
        }
    }

    private fun isStatic(item: JSONObject) = !item.optBoolean("video")

    private fun next(context: Context, state: JSONObject, items: List<JSONObject>): JSONObject? {
        val ids = items.filter(::isStatic)
            .filter { runCatching { storedFile(context, assetOf(it)).isFile }.getOrDefault(false) }
            .map { it.getString("id") }
        val recent = state.optJSONArray("recent") ?: JSONArray()
        val id = nextQueuedWallpaper(
            ids,
            state.optString("last").takeIf(String::isNotEmpty),
            List(recent.length(), recent::getString),
            state.optBoolean("shuffle"),
            state.optBoolean("avoidRecent", true),
            Random(state.optLong("nonce")),
        )
        return items.firstOrNull { it.getString("id") == id }
    }

    private fun advance(state: JSONObject, id: String) {
        val recent = state.optJSONArray("recent") ?: JSONArray()
        state.put("last", id)
            .put("nonce", Random.nextLong())
            .put("recent", JSONArray((listOf(id) + List(recent.length(), recent::getString)).distinct().take(6)))
    }

    private fun record(state: JSONObject, code: String, entry: JSONObject? = null) {
        val run = JSONObject().put("code", code).put("time", System.currentTimeMillis())
        if (entry != null) run.put("id", entry.getString("id")).put("title", entry.optString("title"))
        state.put("history", JSONArray((listOf(run) + objects(state.optJSONArray("history"))).take(20)))
    }

    private fun apply(
        context: Context,
        state: JSONObject,
        items: List<JSONObject>,
        timer: Boolean,
        requestedId: String? = null,
        targetFlags: Int = WallpaperManager.FLAG_SYSTEM,
    ) {
        if (timer && state.optBoolean("charging")) {
            val status = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
                ?.getIntExtra(BatteryManager.EXTRA_STATUS, BatteryManager.BATTERY_STATUS_UNKNOWN)
            if (status != BatteryManager.BATTERY_STATUS_CHARGING &&
                status != BatteryManager.BATTERY_STATUS_FULL) {
                record(state, "charging")
                return
            }
        }
        if (timer && state.optBoolean("unlocked")) {
            val keyguard = context.getSystemService(KeyguardManager::class.java)
            if (keyguard == null || keyguard.isKeyguardLocked || keyguard.isDeviceLocked) {
                record(state, "locked")
                return
            }
        }
        val item = if (requestedId == null) next(context, state, items)
        else items.firstOrNull { isStatic(it) && it.getString("id") == requestedId }
        if (item == null) { record(state, "missing"); return }
        if (!systemUse.compareAndSet(0, 2)) { record(state, "busy", item); return }
        try {
            val manager = WallpaperManager.getInstance(context)
            if (timer && (manager.wallpaperInfo != null || VideoWallpaperStore.awaitingActivation(context))) {
                record(state, "live", item)
                return
            }
            check(manager.isWallpaperSupported && manager.isSetWallpaperAllowed)
            val spec = WallpaperClipSpec.fromJson(item)
            val image = WallpaperFramingRenderer.decodeBounded(storedFile(context, spec.asset))
            try {
                val (screenW, screenH) = realDisplaySize(context)
                val scrollWithPages = state.optBoolean("scrollWithPages", false)
                val renderW = if (scrollWithPages) {
                    (screenW * 1.35f).roundToInt().coerceAtLeast(screenW)
                } else {
                    screenW
                }
                val rendered = WallpaperFramingRenderer.renderFramedBitmap(image, renderW, screenH, spec)
                try {
                    val requestedFlags = if (timer) applyTargetFlags(state) else targetFlags
                    val safeFlags = requestedFlags and (WallpaperManager.FLAG_SYSTEM or WallpaperManager.FLAG_LOCK)
                    val which = if (safeFlags == 0) WallpaperManager.FLAG_SYSTEM else safeFlags
                    runCatching { manager.suggestDesiredDimensions(renderW, screenH) }
                    val cropHint = if (scrollWithPages) null else Rect(0, 0, renderW, screenH)
                    check(manager.setBitmap(rendered, cropHint, false, which) > 0)
                } finally {
                    rendered.recycle()
                }
            } finally {
                image.recycle()
            }
            advance(state, spec.id)
            record(state, "applied", item)
        } catch (_: Exception) {
            record(state, "failed", item)
        } finally {
            systemUse.compareAndSet(2, 0)
        }
    }

    private fun scheduleAndSave(
        context: Context,
        state: JSONObject,
        bumpVersion: Boolean = false,
    ) {
        val alarm = context.getSystemService(AlarmManager::class.java)
        val intent = PendingIntent.getBroadcast(
            context,
            alarmRequest,
            Intent(context, WallpaperQueueReceiver::class.java).setAction(tickAction(context)),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val interval = state.optInt("minutes", 60).coerceIn(5, 180) * 60_000L
        val enabled = state.optBoolean("enabled") && entries(state).any(::isStatic)
        val trigger = if (enabled) SystemClock.elapsedRealtime() + interval else 0L
        state.put("enabled", enabled).put("nextElapsed", trigger)
            .put("nextAt", if (enabled) System.currentTimeMillis() + interval else 0L)
        save(context, state, bumpVersion = bumpVersion)
        try {
            if (enabled) alarm.set(AlarmManager.ELAPSED_REALTIME, trigger, intent) else alarm.cancel(intent)
        } catch (error: Exception) {
            state.put("enabled", false).put("nextElapsed", 0).put("nextAt", 0)
            save(context, state, bumpVersion = bumpVersion)
            throw error
        }
    }

    fun onAlarm(context: Context) {
        val state = load(context)
        val trigger = state.optLong("nextElapsed")
        if (!state.optBoolean("enabled") || trigger <= 0 || SystemClock.elapsedRealtime() < trigger) return
        apply(context, state, entries(state), timer = true)
        scheduleAndSave(context, state)
    }

    fun restore(context: Context) = scheduleAndSave(context, load(context))

    fun pauseForLiveWallpaper(context: Context) {
        val state = load(context)
        if (state.optBoolean("enabled")) {
            state.put("enabled", false)
            record(state, "paused_live")
            scheduleAndSave(context, state)
        }
    }

    fun tickAction(context: Context) = "${context.packageName}.WOWPAPER_QUEUE_TICK"
}

/** Explicit alarms are private. Boot and package replacement are system-only. */
class WallpaperQueueReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action
        val alarm = action == WallpaperQueueRuntime.tickAction(context)
        if (!alarm && action != Intent.ACTION_BOOT_COMPLETED && action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        val pending = goAsync()
        val app = context.applicationContext
        WallpaperQueueRuntime.executor.execute {
            try {
                if (alarm) WallpaperQueueRuntime.onAlarm(app) else WallpaperQueueRuntime.restore(app)
            } catch (_: Exception) {
                // Corrupt storage or a system failure must not crash the host.
            } finally {
                pending.finish()
            }
        }
    }
}
