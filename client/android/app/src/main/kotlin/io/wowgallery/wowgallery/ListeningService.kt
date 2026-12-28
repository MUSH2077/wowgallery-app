package io.wowgallery.wowgallery

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.IBinder
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.MethodChannel

/**
 * System controls for the host's single authorized player. No transport, URI
 * or account data crosses this bridge. A cold start cannot replay an old item.
 */
class ListeningService : Service() {
    companion object {
        private const val CHANNEL = "video_listening"
        private const val NOTICE = 2076
        private var bridge: MethodChannel? = null
        private var snapshot: Map<*, *>? = null
        private var service: ListeningService? = null
        val listening get() = bridge != null
        fun owns(owner: MethodChannel) = bridge === owner
        fun isActive(owner: MethodChannel) = owns(owner) && service?.session?.isActive == true

        // MainActivity is exported. Only our current immutable notification
        // may request navigation, and the intent never carries a work or URI.
        fun onIntent(intent: Intent?) {
            val active = service ?: return
            val action = active.openAction ?: return
            if (intent?.action == action) {
                intent.action = null
                active.dispatch("open")
            }
        }

        fun publish(context: Context, owner: MethodChannel, data: Map<*, *>) {
            bridge = owner
            snapshot = data
            val active = service
            if (active != null) {
                active.render(data)
            } else {
                val intent = Intent(context, ListeningService::class.java)
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
                else context.startService(intent)
            }
        }

        fun end(context: Context, owner: MethodChannel) {
            if (bridge !== owner) return
            bridge = null
            snapshot = null
            service?.cancelDeadline()
            service = null
            context.stopService(Intent(context, ListeningService::class.java))
            Handler(Looper.getMainLooper()).post { MainActivity.releaseDetachedPlayback() }
        }
    }

    private lateinit var session: MediaSession
    private var lastNotice: Triple<Long, Long, Boolean>? = null
    private val handler = Handler(Looper.getMainLooper())
    private var deadline: Long? = null
    private var expired = false
    private val expiration = Runnable { checkDeadline() }

    private fun cancelDeadline() {
        handler.removeCallbacks(expiration)
        expired = false
        deadline = null
    }

    // Handler time excludes suspend. Compare against boot time again when
    // dispatching commands and when receiving fresh player snapshots.
    private fun checkDeadline(): Boolean {
        val due = deadline ?: return false
        handler.removeCallbacks(expiration)
        val left = due - SystemClock.elapsedRealtime()
        if (left > 0) {
            handler.postDelayed(expiration, left)
            return false
        }
        if (!expired) {
            expired = true
            bridge?.invokeMethod("transport", mapOf("id" to epoch, "action" to "expired", "deadline" to due))
        }
        return true
    }
    private var openAction: String? = null
    private var epoch = -1L
    private fun dispatch(action: String, position: Long? = null) {
        if (action in setOf("play", "next", "previous") && checkDeadline()) return
        bridge?.invokeMethod("transport", mapOf("id" to epoch, "action" to action, "position" to position))
    }

    override fun onCreate() {
        super.onCreate()
        service = this
        if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL, "媒体播放", NotificationManager.IMPORTANCE_LOW)
            )
        }
        session = MediaSession(this, packageName + ".listening")
        session.setCallback(object : MediaSession.Callback() {
            override fun onPlay() = dispatch("play")
            override fun onPause() = dispatch("pause")
            override fun onStop() = dispatch("stop")
            override fun onSeekTo(pos: Long) = dispatch("seek", pos)
            override fun onSkipToNext() = dispatch("next")
            override fun onSkipToPrevious() = dispatch("previous")
        })
        session.isActive = true
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val data = snapshot
        if (bridge == null || data == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        render(data)
        if (intent != null && intent.getLongExtra("id", -1L) == epoch) {
            when (val action = intent.action) {
                "play", "pause", "stop" -> dispatch(action)
            }
        }
        return START_NOT_STICKY
    }

    private fun action(icon: Int, label: String, name: String): Notification.Action {
        val command = Intent(this, ListeningService::class.java)
            .setAction(name).putExtra("id", epoch)
        val pending = PendingIntent.getService(this, epoch.toInt(), command, PendingIntent.FLAG_IMMUTABLE)
        val drawable = Icon.createWithResource(resources.getResourcePackageName(icon), icon)
        return Notification.Action.Builder(drawable, label, pending).build()
    }

    private fun render(data: Map<*, *>) {
        fun number(key: String) = (data[key] as? Number)?.toLong() ?: 0L
        val due = (data["deadline"] as? Number)?.toLong()
        if (due != deadline || epoch != number("id")) {
            cancelDeadline()
            deadline = due
        }
        if (epoch != number("id")) {
            openAction = packageName + ".listening." + java.util.UUID.randomUUID()
        }
        epoch = number("id")
        checkDeadline()
        val playing = data["playing"] == true
        // System UI and external media controllers can read metadata even
        // if the notification itself is private.
        val title = "WowGallery"
        var actions = PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or
            PlaybackState.ACTION_PLAY_PAUSE or PlaybackState.ACTION_STOP
        if (data["seekable"] == true) actions = actions or PlaybackState.ACTION_SEEK_TO
        if (data["queue"] == true) actions = actions or PlaybackState.ACTION_SKIP_TO_NEXT or
            PlaybackState.ACTION_SKIP_TO_PREVIOUS
        session.setPlaybackState(PlaybackState.Builder().setActions(actions)
            .setState(if (playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                number("position"), if (playing) (data["rate"] as? Number)?.toFloat() ?: 1f else 0f).build())
        val signature = Triple(epoch, number("duration"), playing)
        if (lastNotice == signature) return
        session.setMetadata(MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, title)
            .putLong(MediaMetadata.METADATA_KEY_DURATION, number("duration")).build())
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java)
            .setAction(openAction)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_IMMUTABLE)
        session.setSessionActivity(open)
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL)
            else Notification.Builder(this)
        val notification = builder.setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(title).setContentIntent(open).setShowWhen(false)
            .setCategory(Notification.CATEGORY_TRANSPORT).setOnlyAlertOnce(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE).setOngoing(playing)
            .addAction(if (playing) action(android.R.drawable.ic_media_pause, "暂停", "pause")
                else action(android.R.drawable.ic_media_play, "播放", "play"))
            .addAction(action(android.R.drawable.ic_menu_close_clear_cancel, "结束播放", "stop"))
            .setStyle(Notification.MediaStyle().setMediaSession(session.sessionToken)
                .setShowActionsInCompactView(0, 1))
            .build()
        startForeground(NOTICE, notification)
        lastNotice = signature
    }

    override fun onDestroy() {
        if (service === this) {
            service = null
            if (bridge != null) dispatch("interrupted")
            bridge = null
            snapshot = null
        }
        cancelDeadline()
        session.release()
        handler.post { MainActivity.releaseDetachedPlayback() }
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
