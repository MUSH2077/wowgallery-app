package io.wowgallery.wowgallery

import android.app.Activity
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Rect
import android.graphics.drawable.Icon
import android.os.Build
import android.util.Rational
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Activity-only PiP. Action messages can only reach the current app process. */
internal class VideoPictureInPicture(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "io.wowgallery.wowgallery/picture_in_picture")
    private val action = "${activity.packageName}.PICTURE_IN_PICTURE_TOGGLE"
    private var armed = false
    private var configured = false
    private var playing = false
    private var aspect = Rational(16, 9)
    private var bounds: Rect? = null
    private val available = Build.VERSION.SDK_INT >= 26 &&
        activity.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
    private val toggle = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (available && intent.action == action && activity.isInPictureInPictureMode) {
                channel.invokeMethod("toggle", null)
            }
        }
    }

    init {
        if (available) {
            ContextCompat.registerReceiver(
                activity, toggle, IntentFilter(action), ContextCompat.RECEIVER_NOT_EXPORTED,
            )
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "available" -> result.success(available)
                "configure" -> {
                    val width = call.argument<Int>("width") ?: 0
                    val height = call.argument<Int>("height") ?: 0
                    if (!available || width <= 0 || height <= 0) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    aspect = when {
                        width.toDouble() / height > 2.39 -> Rational(239, 100)
                        height.toDouble() / width > 2.39 -> Rational(100, 239)
                        else -> Rational(width, height)
                    }
                    val rect = call.argument<List<Int>>("rect")
                    bounds = rect?.takeIf { it.size == 4 }
                        ?.let { Rect(it[0], it[1], it[2], it[3]) }?.takeUnless { it.isEmpty }
                    playing = call.argument<Boolean>("playing") == true
                    armed = call.argument<Boolean>("auto") == true && playing
                    configured = true
                    configureWindow()
                    result.success(null)
                }
                "enter" -> result.success(enter())
                "disable" -> {
                    armed = false
                    configured = false
                    bounds = null
                    configureWindow()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    @androidx.annotation.RequiresApi(26)
    private fun windowParams(): PictureInPictureParams {
        val icon = Icon.createWithResource(
            activity, if (playing) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
        )
        val title = activity.getString(if (playing) R.string.video_pip_pause else R.string.video_pip_play)
        val intent = PendingIntent.getBroadcast(
            activity, 41, Intent(action).setPackage(activity.packageName),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val params = PictureInPictureParams.Builder().setAspectRatio(aspect)
            .setActions(if (configured) listOf(RemoteAction(icon, title, title, intent)) else emptyList())
        bounds?.let(params::setSourceRectHint)
        if (Build.VERSION.SDK_INT >= 31) params.setAutoEnterEnabled(armed)
        return params.build()
    }

    private fun configureWindow() {
        if (Build.VERSION.SDK_INT < 26 || !available || activity.isFinishing) return
        activity.setPictureInPictureParams(windowParams())
    }

    private fun enter(): Boolean {
        if (Build.VERSION.SDK_INT < 26 || !available || !configured || activity.isFinishing) {
            return false
        }
        return try {
            activity.enterPictureInPictureMode(windowParams())
        } catch (_: IllegalStateException) {
            false
        }
    }

    fun onUserLeaveHint() {
        if (Build.VERSION.SDK_INT < 31 && armed) enter()
    }

    fun onModeChanged(active: Boolean) {
        armed = false
        configureWindow()
        channel.invokeMethod("mode", active)
    }

    fun close(clearHandler: Boolean) {
        armed = false
        configured = false
        if (available) activity.unregisterReceiver(toggle)
        if (clearHandler) channel.setMethodCallHandler(null)
    }
}
