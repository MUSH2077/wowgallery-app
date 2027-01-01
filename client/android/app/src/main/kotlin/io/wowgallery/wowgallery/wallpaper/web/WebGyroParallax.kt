/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.web
import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.display.DisplayManager
import android.os.Handler
import android.os.Looper
import android.view.Display
import android.view.Surface
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.exp
import kotlin.math.hypot

internal class WebGyroParallax(context: Context, private val onValue: (Double, Double) -> Unit) :
    SensorEventListener {
    private val sensors = context.applicationContext.getSystemService(SensorManager::class.java)
    private val displays = context.applicationContext.getSystemService(DisplayManager::class.java)
    private val sensor = sensors?.getDefaultSensor(Sensor.TYPE_GAME_ROTATION_VECTOR)
    private val handler = Handler(Looper.getMainLooper())
    private val matrix = FloatArray(9)
    private val screenMatrix = FloatArray(9)
    private var reference: FloatArray? = null
    private var enabled = false
    private var destroyed = false
    private var contentRotation = 0
    private var sensitivity = 1.0
    private var lastDisplayRotation = -1
    private var lastSample = 0L
    private var lastPublish = 0L
    private var filteredX = 0.0
    private var filteredY = 0.0
    private var publishedX = 0.0
    private var publishedY = 0.0

    fun setEnabled(value: Boolean) {
        if (destroyed || enabled == value) return
        enabled = value
        reset()
        if (value && sensor != null) {
            enabled = runCatching { sensors?.registerListener(this, sensor, 50_000, handler) == true }
                .getOrDefault(false)
        } else {
            sensors?.unregisterListener(this)
        }
    }

    fun setSensitivity(value: Double) {
        sensitivity = value.takeIf { it.isFinite() }?.coerceIn(0.25, 3.0) ?: 1.0
    }

    fun setRotation(rotation: Int) {
        val next = rotation.takeIf { it in setOf(90, 180, 270) } ?: 0
        if (next == contentRotation) return
        contentRotation = next
        reset()
    }

    fun reset() {
        reference = null
        lastSample = 0
        lastPublish = 0
        filteredX = 0.0
        filteredY = 0.0
        publishedX = 0.0
        publishedY = 0.0
        if (!destroyed) onValue(0.0, 0.0)
    }

    override fun onSensorChanged(event: SensorEvent) {
        if (!enabled || destroyed || event.sensor.type != Sensor.TYPE_GAME_ROTATION_VECTOR) return
        val displayRotation = displays?.getDisplay(Display.DEFAULT_DISPLAY)?.rotation ?: Surface.ROTATION_0
        if (displayRotation != lastDisplayRotation) {
            lastDisplayRotation = displayRotation
            reset()
        }
        SensorManager.getRotationMatrixFromVector(matrix, event.values)
        val axes = when (displayRotation) {
            Surface.ROTATION_90 -> SensorManager.AXIS_Y to SensorManager.AXIS_MINUS_X
            Surface.ROTATION_180 -> SensorManager.AXIS_MINUS_X to SensorManager.AXIS_MINUS_Y
            Surface.ROTATION_270 -> SensorManager.AXIS_MINUS_Y to SensorManager.AXIS_X
            else -> SensorManager.AXIS_X to SensorManager.AXIS_Y
        }
        if (!SensorManager.remapCoordinateSystem(matrix, axes.first, axes.second, screenMatrix)) return
        val baseline = reference
        if (baseline == null) {
            reference = screenMatrix.copyOf()
            lastSample = event.timestamp
            return
        }
        val (x, y) = webParallaxPoint(baseline, screenMatrix, contentRotation, sensitivity)
        val elapsed = ((event.timestamp - lastSample).coerceAtLeast(0) / 1_000_000_000.0).coerceAtMost(.5)
        val weight = 1 - exp(-elapsed / .10)
        lastSample = event.timestamp
        filteredX += (x - filteredX) * weight
        filteredY += (y - filteredY) * weight
        if (event.timestamp - lastPublish < 50_000_000L) return
        if (abs(filteredX - publishedX) < .002 && abs(filteredY - publishedY) < .002) return
        lastPublish = event.timestamp
        publishedX = filteredX
        publishedY = filteredY
        onValue(filteredX, filteredY)
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    fun destroy() {
        if (destroyed) return
        destroyed = true
        enabled = false
        sensors?.unregisterListener(this)
        handler.removeCallbacksAndMessages(null)
        reference = null
    }

    companion object {
        fun available(context: Context): Boolean = runCatching {
            context.applicationContext.getSystemService(SensorManager::class.java)
                ?.getDefaultSensor(Sensor.TYPE_GAME_ROTATION_VECTOR) != null
        }.getOrDefault(false)
    }
}

internal fun webParallaxPoint(
    reference: FloatArray,
    current: FloatArray,
    rotation: Int,
    sensitivity: Double = 1.0,
): Pair<Double, Double> {
    if (reference.size != 9 || current.size != 9 ||
        reference.any { !it.isFinite() } || current.any { !it.isFinite() }) return 0.0 to 0.0
    // Express the new screen axes relative to the pose at activation, including when held upright.
    fun relative(row: Int, column: Int) = (0..2).sumOf {
        reference[it * 3 + row].toDouble() * current[it * 3 + column]
    }
    val zX = relative(0, 2)
    val zY = relative(1, 2)
    val zZ = relative(2, 2)
  // Allow tilting Left/Right (x) and Up/Down (y) with configurable sensitivity.
    val limit = Math.toRadians(12.0 / sensitivity.coerceIn(0.25, 3.0))
    val x = (-atan2(zX, zZ) / limit).coerceIn(-1.0, 1.0)
    val y = (atan2(zY, hypot(zX, zZ)) / limit).coerceIn(-1.0, 1.0)
    return when (rotation) {
        90 -> y to -x
        180 -> -x to -y
        270 -> -y to x
        else -> x to y
    }
}
