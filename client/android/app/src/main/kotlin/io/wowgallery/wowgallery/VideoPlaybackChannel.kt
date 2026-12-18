package io.wowgallery.wowgallery

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Debug
import android.provider.Settings
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** One focus owner for video, PiP and listening. Focus gain never resumes automatically. */
class VideoPlaybackChannel(initialActivity: Activity, messenger: BinaryMessenger) {
    // The playback channel outlives a window only while the service is active.
    // Never retain the original Activity in a receiver or a channel callback.
    private val context = initialActivity.applicationContext
    private var host: Activity? = initialActivity
    private val activity: Activity get() = checkNotNull(host)
    fun attach(next: Activity) { host = next }
    fun detach() {
        resetBrightness()
        host?.window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        host = null
    }
    fun ownsSession() = ListeningService.owns(channel)
    private val channel = MethodChannel(messenger, "io.wowgallery.wowgallery/video")
    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val profileFormats by lazy {
        if (context.packageName != "io.wowgallery.wowgallery.qa") {
            false
        } else {
            val suite = context.packageManager
                .getApplicationInfo(context.packageName, PackageManager.GET_META_DATA)
                .metaData?.getString("io.wowgallery.release_qa_suite")
            suite == "bilibili-live-overlays" || suite == "bilibili-startup"
        }
    }
    private var originalBrightness: Float? = null
    private val listener = AudioManager.OnAudioFocusChangeListener { change ->
        if (change < 0) pause()
    }
    private val focus = if (Build.VERSION.SDK_INT >= 26) AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
        .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build())
        .setOnAudioFocusChangeListener(listener).build() else null
    private val noisy = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) { pause() }
    }
    init {
        val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
        if (Build.VERSION.SDK_INT >= 33) context.registerReceiver(noisy, filter, Context.RECEIVER_NOT_EXPORTED)
        else context.registerReceiver(noisy, filter)
        channel.setMethodCallHandler { call, result ->
            if (host == null && call.method !in setOf("session", "focus", "playing", "elapsed", "formatSupport")) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            when (call.method) {
                "sessionActive" -> result.success(ListeningService.isActive(channel))
                "elapsed" -> result.success(android.os.SystemClock.elapsedRealtime())
                "formatSupport" -> {
                    val input = call.arguments as? Map<*, *>
                    if (input?.get("_qaFormatTiming") == true && profileFormats) {
                        val begin = System.nanoTime()
                        val cpu = Debug.threadCpuTimeNanos()
                        val support = DeviceMediaFormats.query(host ?: context, input)
                        val cpuEnd = Debug.threadCpuTimeNanos()
                        val end = System.nanoTime()
                        result.success(support + mapOf(
                            "_queryBeginUs" to begin / 1000,
                            "_queryEndUs" to end / 1000,
                            "_queryCpuUs" to if (cpu >= 0 && cpuEnd >= cpu) (cpuEnd - cpu) / 1000 else null,
                        ))
                    } else {
                        result.success(DeviceMediaFormats.query(host ?: context, input))
                    }
                }
                "formatSupportClock" -> if (call.arguments == null && profileFormats) {
                    result.success(System.nanoTime() / 1000)
                } else result.notImplemented()
                "hdrDisplayState" -> result.success(DeviceMediaFormats.displayState(activity))
                "brightness" -> {
                    val value = activity.window.attributes.screenBrightness
                    result.success(if (value >= 0) value.toDouble() else
                        Settings.System.getInt(activity.contentResolver,
                            Settings.System.SCREEN_BRIGHTNESS, 128) / 255.0)
                }
                "setBrightness" -> {
                    val value = (call.arguments as? Number)?.toFloat()
                    if (value == null || !value.isFinite() || value !in 0f..1f) {
                        result.error("brightness", "Invalid window brightness", null)
                    } else {
                        val attributes = activity.window.attributes
                        if (originalBrightness == null) originalBrightness = attributes.screenBrightness
                        attributes.screenBrightness = value.coerceIn(.01f, 1f)
                        activity.window.attributes = attributes
                        result.success(null)
                    }
                }
                "resetBrightness" -> { resetBrightness(); result.success(null) }
                "session" -> {
                    val data = call.arguments as? Map<*, *>
                    try {
                        if (data == null) ListeningService.end(context, channel)
                        else ListeningService.publish(context, channel, data)
                        result.success(true)
                    } catch (e: RuntimeException) {
                        ListeningService.end(context, channel)
                        result.error("session", e.javaClass.simpleName, null)
                    }
                }
                "focus" -> {
                    val granted = if (Build.VERSION.SDK_INT >= 26) audio.requestAudioFocus(focus!!)
                    else { @Suppress("DEPRECATION") audio.requestAudioFocus(listener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN) }
                    result.success(granted == AudioManager.AUDIOFOCUS_REQUEST_GRANTED)
                }
                "playing" -> {
                    if (call.arguments == true) host?.window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else releaseFocus()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
    private fun releaseFocus() {
        host?.window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (Build.VERSION.SDK_INT >= 26) audio.abandonAudioFocusRequest(focus!!)
        else { @Suppress("DEPRECATION") audio.abandonAudioFocus(listener) }
    }
    private fun resetBrightness() {
        val previous = originalBrightness ?: return
        originalBrightness = null
        val attributes = activity.window.attributes
        attributes.screenBrightness = previous
        activity.window.attributes = attributes
    }
    fun pause() { resetBrightness(); releaseFocus(); channel.invokeMethod("pause", null) }
    fun close(clearHandler: Boolean = true) {
        resetBrightness()
        releaseFocus()
        ListeningService.end(context, channel)
        context.unregisterReceiver(noisy)
        if (clearHandler) channel.setMethodCallHandler(null)
    }
}
