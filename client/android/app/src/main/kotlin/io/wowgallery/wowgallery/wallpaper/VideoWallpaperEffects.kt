package io.wowgallery.wowgallery.wallpaper

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Matrix
import androidx.media3.common.Effect
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.Brightness
import androidx.media3.effect.GaussianBlur
import androidx.media3.effect.HslAdjustment
import androidx.media3.effect.MatrixTransformation
import androidx.media3.effect.OverlayEffect
import androidx.media3.effect.RgbAdjustment
import androidx.media3.effect.RgbFilter
import androidx.media3.effect.StaticOverlaySettings
import androidx.media3.effect.TextureOverlay
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Real-time Media3 video wallpaper effects & geometry pipeline adapted from
 * Wowpaper Engine (MUSH2077, MIT License) and WallForge (feiniaonn, MIT License).
 */
@androidx.annotation.OptIn(markerClass = [UnstableApi::class])
internal object VideoWallpaperEffects {
    data class ValidationResult(
        val supported: Boolean,
        val reason: String? = null,
    )

    private const val epsilon = 0.0001f
    private const val vignetteMaskSize = 512

    fun hasVisualEffects(spec: WallpaperClipSpec): Boolean {
        return spec.flipHorizontal ||
            abs(spec.scale - 1.0f) > epsilon ||
            abs(spec.offsetX) > epsilon ||
            abs(spec.offsetY) > epsilon ||
            abs(spec.rotationDeg) > 0.05f ||
            spec.fitMode == "contain" ||
            spec.blur > epsilon ||
            spec.dim > epsilon ||
            abs(spec.exposure) > epsilon ||
            abs(spec.contrast - 1.0f) > epsilon ||
            abs(spec.saturation - 1.0f) > epsilon ||
            abs(spec.warmth) > epsilon ||
            abs(spec.tint) > epsilon ||
            abs(spec.hue) > 0.05f ||
            spec.vignette > epsilon ||
            spec.invertColors
    }

    fun validateFullPipeline(spec: WallpaperClipSpec): ValidationResult {
        return try {
            buildEffects(probeSpec(spec))
            ValidationResult(supported = true)
        } catch (error: Throwable) {
            ValidationResult(
                supported = false,
                reason = error.message ?: error.javaClass.simpleName,
            )
        }
    }

    fun buildEffects(
        spec: WallpaperClipSpec,
        scrollPan: ScrollPanTransformation? = null,
    ): List<Effect> {
        val effects = mutableListOf<Effect>()
        if (scrollPan != null) {
            effects.add(scrollPan)
        }
        buildGeometryEffect(spec)?.let(effects::add)
        buildColorEffects(spec, effects)
        buildPostEffects(spec, effects)
        return effects
    }

    private fun probeSpec(spec: WallpaperClipSpec): WallpaperClipSpec = spec.copy(
        flipHorizontal = true,
        scale = 1.2f,
        offsetX = 0.08f,
        offsetY = -0.06f,
        rotationDeg = 90f,
        blur = 10.0f,
        dim = 0.35f,
        exposure = 0.2f,
        contrast = 1.25f,
        saturation = 1.3f,
        warmth = 0.25f,
        tint = 0.12f,
        hue = 18.0f,
        vignette = 0.28f,
        invertColors = true,
    )

    internal fun buildGeometryEffect(spec: WallpaperClipSpec): Effect? {
        val needsGeometry = spec.flipHorizontal ||
            abs(spec.scale - 1.0f) > epsilon ||
            abs(spec.offsetX) > epsilon ||
            abs(spec.offsetY) > epsilon ||
            abs(spec.rotationDeg) > 0.05f
        if (!needsGeometry) return null
        return NdcGeometryTransformation(
            flipHorizontal = spec.flipHorizontal,
            zoom = spec.scale,
            offsetX = spec.offsetX,
            offsetY = spec.offsetY,
            rotationDeg = spec.rotationDeg,
        )
    }

    private fun buildColorEffects(
        spec: WallpaperClipSpec,
        target: MutableList<Effect>,
    ) {
        val exposureFactor = 2.0f.pow(spec.exposure.coerceIn(-1.0f, 1.0f))
        if (!isNear(exposureFactor, 1.0f)) {
            target += rgbScale(exposureFactor, exposureFactor, exposureFactor)
        }

        val contrastFactor = spec.contrast.coerceIn(0.6f, 1.8f)
        if (!isNear(contrastFactor, 1.0f)) {
            target += rgbScale(contrastFactor, contrastFactor, contrastFactor)
            val brightnessOffset = (0.5f * (1.0f - contrastFactor)).coerceIn(-1.0f, 1.0f)
            target += Brightness(brightnessOffset)
        }

        val saturationAdjustment = ((spec.saturation.coerceIn(0.0f, 2.0f) - 1.0f) * 100.0f)
            .coerceIn(-100.0f, 100.0f)
        val hueAdjustment = spec.hue.coerceIn(-45.0f, 45.0f)
        if (!isNear(saturationAdjustment, 0.0f) || !isNear(hueAdjustment, 0.0f)) {
            val hslBuilder = HslAdjustment.Builder()
            if (!isNear(hueAdjustment, 0.0f)) {
                hslBuilder.adjustHue(hueAdjustment)
            }
            if (!isNear(saturationAdjustment, 0.0f)) {
                hslBuilder.adjustSaturation(saturationAdjustment)
            }
            target += hslBuilder.build()
        }

        val warmth = spec.warmth.coerceIn(-1.0f, 1.0f)
        val tint = spec.tint.coerceIn(-1.0f, 1.0f)
        val redScale = (1.0f + (0.22f * warmth) + (0.10f * tint)).coerceIn(0.55f, 1.65f)
        val greenScale = (1.0f - (0.16f * tint)).coerceIn(0.55f, 1.65f)
        val blueScale = (1.0f - (0.24f * warmth) + (0.05f * tint)).coerceIn(0.55f, 1.65f)
        if (!isNear(redScale, 1.0f) || !isNear(greenScale, 1.0f) || !isNear(blueScale, 1.0f)) {
            target += rgbScale(redScale, greenScale, blueScale)
        }

        if (spec.invertColors) {
            target += RgbFilter.createInvertedFilter()
        }
    }

    private fun buildPostEffects(
        spec: WallpaperClipSpec,
        target: MutableList<Effect>,
    ) {
        val sigma = spec.blur.coerceIn(0.0f, 24.0f)
        if (sigma > epsilon) {
            target += GaussianBlur(max(0.1f, sigma))
        }

        val dimAmount = spec.dim.coerceIn(0.0f, 0.75f)
        val vignetteAmount = spec.vignette.coerceIn(0.0f, 0.8f)
        if (dimAmount > epsilon || vignetteAmount > epsilon) {
            val mask = createVignetteMask(dimAmount, vignetteAmount)
            val settings = StaticOverlaySettings.Builder()
                .setBackgroundFrameAnchor(0.0f, 0.0f)
                .setOverlayFrameAnchor(0.0f, 0.0f)
                .setScale(1.0f, 1.0f)
                .build()
            val overlay = BitmapOverlay.createStaticBitmapOverlay(mask, settings)
            target += OverlayEffect(listOf<TextureOverlay>(overlay))
        }
    }

    internal fun createVignetteMask(dimAmount: Float, vignetteAmount: Float): Bitmap {
        val size = vignetteMaskSize
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val center = (size - 1) / 2.0f
        val maxDistance = sqrt((center * center * 2.0f).toDouble()).toFloat()
        val vignetteStart = 0.35f

        for (y in 0 until size) {
            for (x in 0 until size) {
                val dx = x - center
                val dy = y - center
                val normalizedDistance = sqrt((dx * dx + dy * dy).toDouble()).toFloat() / maxDistance
                val edgeFalloff = ((normalizedDistance - vignetteStart) / (1.0f - vignetteStart))
                    .coerceIn(0.0f, 1.0f)
                val vignetteAlpha = edgeFalloff * vignetteAmount
                val combinedAlpha = (dimAmount + vignetteAlpha * (1.0f - dimAmount))
                    .coerceIn(0.0f, 1.0f)
                bitmap.setPixel(
                    x,
                    y,
                    Color.argb((combinedAlpha * 255.0f).roundToInt(), 0, 0, 0),
                )
            }
        }
        return bitmap
    }

    /** Computes the aspect-corrected NDC transform matrix for a video frame. */
    internal fun computeGeometryMatrix(
        flipHorizontal: Boolean,
        zoom: Float,
        offsetX: Float,
        offsetY: Float,
        rotationDeg: Float,
        aspectRatio: Float,
    ): Matrix {
        val effectiveZoom = zoom.coerceIn(0.5f, 6.0f)
        val sx = if (flipHorizontal) -effectiveZoom else effectiveZoom
        val sy = effectiveZoom
        val safeAr = aspectRatio.takeIf { it.isFinite() && it > 0.01f } ?: 1.0f
        val rad = Math.toRadians(rotationDeg.toDouble())
        val c = cos(rad).toFloat()
        val s = sin(rad).toFloat()
        // Rotate in aspect-corrected space so 90/180/270 and fine tilts preserve proportions.
        val m00 = c * sx
        val m01 = -s * sy / safeAr
        val m10 = s * sx * safeAr
        val m11 = c * sy
        // Convert Flutter normalized offset (0..1 of viewport width/height, +Y down)
        // to OpenGL NDC (-1..+1, +Y up).
        val tx = (offsetX.coerceIn(-2.0f, 2.0f)) * 2.0f
        val ty = (-offsetY.coerceIn(-2.0f, 2.0f)) * 2.0f
        return Matrix().apply {
            setValues(
                floatArrayOf(
                    m00, m01, tx,
                    m10, m11, ty,
                    0.0f, 0.0f, 1.0f,
                ),
            )
        }
    }

    private fun rgbScale(red: Float, green: Float, blue: Float): Effect =
        RgbAdjustment.Builder()
            .setRedScale(red)
            .setGreenScale(green)
            .setBlueScale(blue)
            .build()

    private fun isNear(a: Float, b: Float): Boolean = abs(a - b) <= epsilon
}

/**
 * Per-frame [MatrixTransformation] that maps video frames to the wallpaper surface
 * using cover/contain scaling, optional content rotation compensation, and horizontal
 * launcher scroll panning from `WallpaperService.Engine.onOffsetsChanged`.
 */
@androidx.annotation.OptIn(markerClass = [UnstableApi::class])
internal class ScrollPanTransformation : MatrixTransformation {
    @Volatile var scrollOffset: Float = 0.5f
    @Volatile var enabled: Boolean = false
    @Volatile var fitMode: String = "cover"
    @Volatile var rotationDeg: Float = 0f
    @Volatile var surfaceWidth: Int = 0
    @Volatile var surfaceHeight: Int = 0

    private val maxPanNdc = 0.35f
    private var videoWidth: Int = 0
    private var videoHeight: Int = 0

    override fun configure(inputWidth: Int, inputHeight: Int): Size {
        videoWidth = inputWidth
        videoHeight = inputHeight
        val sw = surfaceWidth
        val sh = surfaceHeight
        return if (sw > 0 && sh > 0) Size(sw, sh) else Size(inputWidth, inputHeight)
    }

    override fun getMatrix(presentationTimeUs: Long): Matrix {
        val vw = videoWidth
        val vh = videoHeight
        val sw = surfaceWidth
        val sh = surfaceHeight

        var scaleX = 1f
        var scaleY = 1f
        if (vw > 0 && vh > 0 && sw > 0 && sh > 0) {
            val rotatedRightAngle = abs(((rotationDeg % 180f) + 180f) % 180f - 90f) < 15f
            val effectiveVw = if (rotatedRightAngle) vh.toFloat() else vw.toFloat()
            val effectiveVh = if (rotatedRightAngle) vw.toFloat() else vh.toFloat()
            val arRatio = (effectiveVw / effectiveVh) / (sw.toFloat() / sh.toFloat())
            if (fitMode == "contain") {
                if (arRatio >= 1f) {
                    scaleY = 1f / arRatio
                } else {
                    scaleX = arRatio
                }
            } else {
                if (arRatio >= 1f) {
                    scaleX = arRatio
                } else {
                    scaleY = 1f / arRatio
                }
            }
        }

        var translateX = 0f
        if (enabled && fitMode != "contain") {
            val excessX = (scaleX - 1f).coerceAtLeast(0f)
            val effectiveMaxPan = min(maxPanNdc, excessX)
            translateX = (0.5f - scrollOffset.coerceIn(0f, 1f)) * effectiveMaxPan * 2f
        }

        return Matrix().apply {
            setValues(
                floatArrayOf(
                    scaleX, 0f, translateX,
                    0f, scaleY, 0f,
                    0f, 0f, 1f,
                ),
            )
        }
    }

    override fun isNoOp(inputWidth: Int, inputHeight: Int): Boolean = false
}

@androidx.annotation.OptIn(markerClass = [UnstableApi::class])
internal class NdcGeometryTransformation(
    private val flipHorizontal: Boolean,
    private val zoom: Float,
    private val offsetX: Float,
    private val offsetY: Float,
    private val rotationDeg: Float = 0f,
) : MatrixTransformation {
    private var outputAspect = 1.0f

    override fun configure(inputWidth: Int, inputHeight: Int): Size {
        outputAspect = if (inputHeight > 0) inputWidth.toFloat() / inputHeight.toFloat() else 1.0f
        return Size(inputWidth, inputHeight)
    }

    override fun getMatrix(presentationTimeUs: Long): Matrix =
        VideoWallpaperEffects.computeGeometryMatrix(
            flipHorizontal = flipHorizontal,
            zoom = zoom,
            offsetX = offsetX,
            offsetY = offsetY,
            rotationDeg = rotationDeg,
            aspectRatio = outputAspect,
        )

    override fun isNoOp(inputWidth: Int, inputHeight: Int): Boolean {
        return !flipHorizontal &&
            abs(zoom - 1.0f) <= 0.0001f &&
            abs(offsetX) <= 0.0001f &&
            abs(offsetY) <= 0.0001f &&
            abs(rotationDeg) <= 0.05f
    }
}
