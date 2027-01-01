/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.web
import android.content.ComponentName
import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.service.notification.NotificationListenerService
import java.io.ByteArrayOutputStream
import java.util.concurrent.CopyOnWriteArraySet
import org.json.JSONObject

class WebWallpaperMediaService : NotificationListenerService() {
    override fun onListenerConnected() { super.onListenerConnected(); WebMediaBridge.refresh(this) }
    override fun onListenerDisconnected() { WebMediaBridge.disconnect(); super.onListenerDisconnected() }
}

internal object WebMediaBridge {
    private val handler = Handler(Looper.getMainLooper())
    private val observers = CopyOnWriteArraySet<(JSONObject) -> Unit>()
    private var context: Context? = null
    private var manager: MediaSessionManager? = null
    private var controller: MediaController? = null
    private var registered = false
    private var cached = JSONObject().put("Status", JSONObject().put("enabled", false))
    private val sessions = MediaSessionManager.OnActiveSessionsChangedListener { select(it.orEmpty()) }
    private val callback = object : MediaController.Callback() {
        override fun onMetadataChanged(metadata: MediaMetadata?) = schedule()
        override fun onPlaybackStateChanged(state: PlaybackState?) {
            syncTicker()
            schedule()
        }
        override fun onSessionDestroyed() {
            controller?.unregisterCallback(this)
            controller = null
            syncTicker()
            refreshSessions()
        }
    }
    private val publish = Runnable { emit() }
    private val ticker = object : Runnable {
        override fun run() {
            if (!shouldTick()) return
            emit(timelineOnly = true)
            if (shouldTick()) handler.postDelayed(this, 1000)
        }
    }

    private fun shouldTick(): Boolean =
        registered &&
            observers.isNotEmpty() &&
            controller?.playbackState?.state == PlaybackState.STATE_PLAYING

    private fun syncTicker() {
        handler.removeCallbacks(ticker)
        if (shouldTick()) handler.postDelayed(ticker, 1000)
    }

    fun enabled(context: Context): Boolean {
        val target = ComponentName(context, WebWallpaperMediaService::class.java)
        return Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners")
            .orEmpty().split(':').any { ComponentName.unflattenFromString(it) == target }
    }

    fun observe(app: Context, listener: (JSONObject) -> Unit): () -> Unit {
        observers.add(listener)
        refresh(app)
        listener(cached)
        syncTicker()
        return {
            observers.remove(listener)
            if (observers.isEmpty()) {
                handler.removeCallbacks(ticker)
                handler.removeCallbacks(publish)
                disconnect()
            }
        }
    }

    fun refresh(app: Context) {
        context = app.applicationContext
        if (observers.isEmpty()) return
        if (!enabled(app)) { disconnect(); return }
        if (!registered) {
            try {
                manager = app.getSystemService(MediaSessionManager::class.java)
                manager?.addOnActiveSessionsChangedListener(sessions,
                    ComponentName(app, WebWallpaperMediaService::class.java), handler)
                registered = manager != null
            } catch (_: SecurityException) { disconnect(); return }
        }
        refreshSessions()
    }

    fun publishCurrent(app: Context) {
        refresh(app)
        emit()
    }

    private fun refreshSessions() {
        val app = context ?: return
        try {
            select(manager?.getActiveSessions(ComponentName(app, WebWallpaperMediaService::class.java)).orEmpty())
        } catch (_: SecurityException) { disconnect() }
    }

    private fun select(list: List<MediaController>) {
        val next = list.firstOrNull { it.playbackState?.state == PlaybackState.STATE_PLAYING } ?: list.firstOrNull()
        if (controller?.sessionToken != next?.sessionToken) {
            controller?.unregisterCallback(callback)
            controller = next
            controller?.registerCallback(callback, handler)
        }
        syncTicker()
        schedule()
    }

    private fun schedule() {
        handler.removeCallbacks(publish)
        handler.postDelayed(publish, 150)
    }

    fun disconnect() {
        handler.removeCallbacks(ticker)
        if (registered) runCatching { manager?.removeOnActiveSessionsChangedListener(sessions) }
        registered = false
        controller?.unregisterCallback(callback)
        controller = null
        cached = JSONObject().put("Status", JSONObject().put("enabled", false))
            .put("Properties", JSONObject()).put("Thumbnail", thumbnail(null))
            .put("Playback", JSONObject().put("state", 0))
            .put("Timeline", JSONObject().put("position", 0).put("duration", 0))
        observers.forEach { it(cached) }
    }

    private fun emit(timelineOnly: Boolean = false) {
        val app = context ?: return
        if (!enabled(app)) {
            if (registered || cached.optJSONObject("Status")?.optBoolean("enabled") == true) disconnect()
            return
        }
        val metadata = controller?.metadata
        val playback = controller?.playbackState
        val duration = metadata?.getLong(MediaMetadata.METADATA_KEY_DURATION) ?: 0
        val elapsed = playback?.takeIf { it.state == PlaybackState.STATE_PLAYING }?.let {
            ((android.os.SystemClock.elapsedRealtime() - it.lastPositionUpdateTime) * it.playbackSpeed).toLong()
        } ?: 0L
        val position = ((playback?.position ?: 0) + elapsed).coerceIn(0, duration.coerceAtLeast(0))
        val events = JSONObject().put("Timeline", JSONObject().put("position", position / 1000.0).put("duration", duration / 1000.0))
        if (!timelineOnly) {
            val properties = JSONObject()
                .put("title", metadata?.getString(MediaMetadata.METADATA_KEY_TITLE).orEmpty().take(1000))
                .put("subTitle", metadata?.getString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE).orEmpty().take(1000))
                .put("subtitle", metadata?.getString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE).orEmpty().take(1000))
                .put("artist", metadata?.getString(MediaMetadata.METADATA_KEY_ARTIST).orEmpty().take(1000))
                .put("albumTitle", metadata?.getString(MediaMetadata.METADATA_KEY_ALBUM).orEmpty().take(1000))
                .put("albumArtist", metadata?.getString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST).orEmpty().take(1000))
                .put("genres", metadata?.getString(MediaMetadata.METADATA_KEY_GENRE).orEmpty().take(1000))
                .put("contentType", if (metadata?.getString(MediaMetadata.METADATA_KEY_TITLE).isNullOrBlank()) "" else "music")
            events.put("Status", JSONObject().put("enabled", true)).put("Properties", properties)
                .put("Playback", JSONObject().put("state", when (playback?.state) {
                    PlaybackState.STATE_PLAYING -> 1
                    PlaybackState.STATE_PAUSED, PlaybackState.STATE_BUFFERING,
                    PlaybackState.STATE_CONNECTING, PlaybackState.STATE_FAST_FORWARDING,
                    PlaybackState.STATE_REWINDING, PlaybackState.STATE_SKIPPING_TO_NEXT,
                    PlaybackState.STATE_SKIPPING_TO_PREVIOUS -> 2
                    else -> 0
                }))
                .put("Thumbnail", thumbnail(metadata))
            cached = events
        }
        observers.forEach { runCatching { it(events) } }
    }

    private fun thumbnail(metadata: MediaMetadata?): JSONObject {
        val result = JSONObject().put("thumbnail", "data:image/png;base64,")
        WebMediaColor.palette(intArrayOf()).forEach { (key, value) -> result.put(key, value) }
        val art = metadata?.getBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART)
            ?: metadata?.getBitmap(MediaMetadata.METADATA_KEY_ART) ?: return result
        if (art.isRecycled) return result
        var bitmap: Bitmap? = null
        try {
            val scale = minOf(1.0, 160.0 / maxOf(art.width, art.height))
            bitmap = Bitmap.createScaledBitmap(art, (art.width * scale).toInt().coerceAtLeast(1),
                (art.height * scale).toInt().coerceAtLeast(1), true)
            val pixels = IntArray(bitmap.width * bitmap.height)
            bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
            val bytes = ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
            result.put("thumbnail", "data:image/png;base64," +
                android.util.Base64.encodeToString(bytes, android.util.Base64.NO_WRAP))
            WebMediaColor.palette(pixels).forEach { (key, value) -> result.put(key, value) }
        } catch (_: Exception) { /* Artwork is optional. */ }
        catch (_: OutOfMemoryError) { /* Keep metadata available on constrained devices. */ }
        finally { if (bitmap !== art) bitmap?.recycle() }
        return result
    }
}
