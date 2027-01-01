/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.web
import android.content.Context
import android.os.Handler
import android.os.Looper
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.pow
import kotlin.math.sin
import kotlin.random.Random

internal class WebAudioSpectrum(
    context: Context,
    private val onBins: (FloatArray) -> Unit,
) {
    private val handler = Handler(Looper.getMainLooper())
    private val token = Any()
    private val lock = Any()
    @Volatile private var enabled = false
    @Volatile private var destroyed = false
    @Volatile private var state = "off"
    private var phase = Random.nextDouble(0.0, Math.PI * 2)
    private val emit = object : Runnable {
        override fun run() {
            if (!enabled || destroyed) return
            phase += .17
            val sweep = ((phase * 7).toInt() and 63)
            val bins = FloatArray(128) { index ->
                val band = index and 63
                val distance = minOf(abs(band - sweep), 64 - abs(band - sweep))
                val peak = exp(-(distance * distance) / 90.0).toFloat() * .62f
                val motion = ((sin(phase + band * .21) + 1.0) * .06).toFloat()
                (peak + motion + Random.nextFloat() * .045f).coerceIn(0f, 1f)
            }
            synchronized(lock) { publishState("simulated") }
            onBins(bins)
            handler.postDelayed(this, 33L)
        }
    }

    fun setEnabled(value: Boolean) {
        if (destroyed) return
        if (!value) {
            if (enabled) {
                enabled = false
                stop()
            }
            states.remove(token)
            state = "off"
            return
        }
        if (enabled) return
        enabled = true
        publishState("simulated")
        handler.removeCallbacks(emit)
        handler.post(emit)
    }

    private fun publishState(value: String) {
        state = value
        states.put(token, value)
    }

    private fun stop() {
        handler.removeCallbacks(emit)
    }

    fun destroy() {
        if (destroyed) return
        destroyed = true
        enabled = false
        stop()
        states.remove(token)
    }

    companion object {
        private val states = WebSpectrumStates()
        fun clearStatus() { states.clear() }
        fun status(context: Context, enabled: Boolean): String = when {
            !enabled -> { states.clear(); "off" }
            else -> states.current()
        }
    }
}

internal class WebSpectrumStates {
    private val states = mutableMapOf<Any, String>()
    private var recent: String? = null
    @Synchronized fun put(key: Any, state: String) {
        states[key] = state
        live()?.takeIf { it != "no_permission" }?.let { recent = it }
    }
    @Synchronized fun remove(key: Any) {
        states.remove(key)
        live()?.takeIf { it != "no_permission" }?.let { recent = it }
    }
    @Synchronized fun clear() { states.clear(); recent = null }
    @Synchronized fun current(): String = live() ?: recent ?: "silent"
    private fun live(): String? = when {
        states.values.any { it == "simulated" } -> "simulated"
        states.values.any { it == "active" } -> "active"
        states.values.any { it == "silent" } -> "silent"
        states.isNotEmpty() && states.values.all { it == "unsupported" } -> "unsupported"
        states.values.any { it == "no_permission" } -> "no_permission"
        else -> null
    }
}

internal fun webSpectrumCaptureSize(minimum: Int, maximum: Int): Int {
    require(minimum > 0 && maximum >= minimum)
    var size = 1
    val target = 1_024.coerceIn(minimum, maximum)
    while (size <= target / 2) size *= 2
    require(size >= minimum)
    return size
}

internal fun webSpectrumBins(fft: ByteArray, sampleRate: Int): FloatArray {
    val result = FloatArray(128)
    if (fft.size < 4 || fft.size % 2 != 0 || sampleRate <= 0) return result
    val last = fft.size / 2 - 1
    val highest = minOf(16_000.0, sampleRate / 2.0)
    val lowest = minOf(30.0, highest)
    fun amplitude(index: Int) = hypot(fft[index * 2].toDouble(), fft[index * 2 + 1].toDouble()) / 128.0
    for (band in 0 until 64) {
        val start = lowest * (highest / lowest).pow(band / 64.0) * fft.size / sampleRate
        val end = lowest * (highest / lowest).pow((band + 1) / 64.0) * fft.size / sampleRate
        val lower = floor(start).toInt().coerceIn(1, last)
        val upper = ceil(end).toInt().coerceIn(lower, last)
        val value = (lower..upper).maxOf(::amplitude).toFloat()
        result[band] = value
        // Keep the browser contract at 128 bins by mirroring the 64 frequency bands.
        result[band + 64] = value
    }
    return result
}
