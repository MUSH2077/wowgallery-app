package io.wowgallery.wowgallery.wallpaper

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.graphics.Paint
import android.media.ExifInterface
import android.os.Build
import org.json.JSONObject
import java.io.File
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Resolution-independent framing & appearance parameters for a single clip
 * on the wallpaper timeline. Coordinates match Flutter's Interactive framing box:
 * - [scale] = 1.0 matches the base [fitMode] ("cover" or "contain")
 * - [offsetX], [offsetY] are normalized fractions of viewport width/height
 * - [rotationDeg] rotates around the image center
 * - [dim] darkens the rendered wallpaper (0.0..0.75) for icon/clock legibility
 */
internal data class WallpaperClipSpec(
    val id: String,
    val asset: String,
    val title: String,
    val video: Boolean,
    val startMs: Long,
    val endMs: Long,
    val sourceDurationMs: Long,
    val scale: Float = 1f,
    val offsetX: Float = 0f,
    val offsetY: Float = 0f,
    val rotationDeg: Float = 0f,
    val dim: Float = 0f,
    val blurBackdrop: Boolean = true,
    val fitMode: String = "cover",
    val playbackSpeed: Float = 1f,
    val transition: String = "fade",
    val muted: Boolean = true,
    val flipHorizontal: Boolean = false,
    val blur: Float = 0f,
    val exposure: Float = 0f,
    val contrast: Float = 1f,
    val saturation: Float = 1f,
    val warmth: Float = 0f,
    val tint: Float = 0f,
    val hue: Float = 0f,
    val vignette: Float = 0f,
    val invertColors: Boolean = false,
) {
    val durationMs: Long get() = (endMs - startMs).coerceAtLeast(500L)

    fun toJson(): JSONObject = JSONObject()
        .put("id", id)
        .put("asset", asset)
        .put("title", title)
        .put("video", video)
        .put("startMs", startMs)
        .put("endMs", endMs)
        .put("sourceDurationMs", sourceDurationMs)
        .put("scale", scale.toDouble())
        .put("offsetX", offsetX.toDouble())
        .put("offsetY", offsetY.toDouble())
        .put("rotationDeg", rotationDeg.toDouble())
        .put("dim", dim.toDouble())
        .put("blurBackdrop", blurBackdrop)
        .put("fitMode", fitMode)
        .put("playbackSpeed", playbackSpeed.toDouble())
        .put("transition", transition)
        .put("muted", muted)
        .put("flipHorizontal", flipHorizontal)
        .put("blur", blur.toDouble())
        .put("exposure", exposure.toDouble())
        .put("contrast", contrast.toDouble())
        .put("saturation", saturation.toDouble())
        .put("warmth", warmth.toDouble())
        .put("tint", tint.toDouble())
        .put("hue", hue.toDouble())
        .put("vignette", vignette.toDouble())
        .put("invertColors", invertColors)

    companion object {
        val defaultSingleVideo: WallpaperClipSpec = WallpaperClipSpec(
            id = "single-video",
            asset = "single-video",
            title = "",
            video = true,
            startMs = 0L,
            endMs = 30_000L,
            sourceDurationMs = 30_000L,
        )

        fun fromJson(item: JSONObject): WallpaperClipSpec {
            val id = item.optString("id")
            val asset = item.optString("asset").ifEmpty { id }
            val video = item.optBoolean("video", false)
            val sourceDuration = item.optLong("sourceDurationMs", if (video) 30_000L else 300_000L)
            val start = item.optLong("startMs", 0L).coerceAtLeast(0L)
            val defaultEnd = if (video) min(30_000L, sourceDuration) else 5_000L
            val end = item.optLong("endMs", defaultEnd).coerceAtLeast(start + min(500L, sourceDuration))
            return WallpaperClipSpec(
                id = id,
                asset = asset,
                title = item.optString("title", ""),
                video = video,
                startMs = if (video) start else 0L,
                endMs = end,
                sourceDurationMs = sourceDuration,
                scale = item.optDouble("scale", 1.0).toFloat().coerceIn(0.5f, 6.0f),
                offsetX = item.optDouble("offsetX", 0.0).toFloat().coerceIn(-2.0f, 2.0f),
                offsetY = item.optDouble("offsetY", 0.0).toFloat().coerceIn(-2.0f, 2.0f),
                rotationDeg = item.optDouble("rotationDeg", 0.0).toFloat().coerceIn(-360f, 360f),
                dim = item.optDouble("dim", 0.0).toFloat().coerceIn(0f, 0.75f),
                blurBackdrop = item.optBoolean("blurBackdrop", true),
                fitMode = item.optString("fitMode", "cover").takeIf { it == "contain" } ?: "cover",
                playbackSpeed = item.optDouble("playbackSpeed", 1.0).toFloat().coerceIn(0.25f, 2.0f),
                transition = item.optString("transition", "fade").takeIf { it == "none" } ?: "fade",
                muted = item.optBoolean("muted", true),
                flipHorizontal = item.optBoolean("flipHorizontal", false),
                blur = item.optDouble("blur", 0.0).toFloat().coerceIn(0f, 24f),
                exposure = item.optDouble("exposure", 0.0).toFloat().coerceIn(-1f, 1f),
                contrast = item.optDouble("contrast", 1.0).toFloat().coerceIn(0.6f, 1.8f),
                saturation = item.optDouble("saturation", 1.0).toFloat().coerceIn(0f, 2f),
                warmth = item.optDouble("warmth", 0.0).toFloat().coerceIn(-1f, 1f),
                tint = item.optDouble("tint", 0.0).toFloat().coerceIn(-1f, 1f),
                hue = item.optDouble("hue", 0.0).toFloat().coerceIn(-45f, 45f),
                vignette = item.optDouble("vignette", 0.0).toFloat().coerceIn(0f, 0.8f),
                invertColors = item.optBoolean("invertColors", false),
            )
        }
    }
}

internal object WallpaperFramingRenderer {
    fun buildMatrix(
        srcWidth: Float,
        srcHeight: Float,
        dstWidth: Float,
        dstHeight: Float,
        spec: WallpaperClipSpec,
    ): Matrix {
        val baseScale = if (spec.fitMode == "contain") {
            min(dstWidth / srcWidth, dstHeight / srcHeight)
        } else {
            max(dstWidth / srcWidth, dstHeight / srcHeight)
        }
        val finalScale = baseScale * spec.scale
        return Matrix().apply {
            postTranslate(-srcWidth / 2f, -srcHeight / 2f)
            if (spec.rotationDeg != 0f) postRotate(spec.rotationDeg)
            postScale(finalScale, finalScale)
            postTranslate(
                dstWidth / 2f + spec.offsetX * dstWidth,
                dstHeight / 2f + spec.offsetY * dstHeight,
            )
        }
    }

    fun decodeBounded(file: File, maxPixels: Long = 8_000_000L): Bitmap {
        fun sample(w: Int, h: Int): Int {
            var power = 1
            while (w.toLong() * h / power / power > maxPixels) power *= 2
            return power
        }
        if (Build.VERSION.SDK_INT >= 28) {
            return ImageDecoder.decodeBitmap(ImageDecoder.createSource(file)) { decoder, info, _ ->
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                decoder.setTargetSampleSize(sample(info.size.width, info.size.height))
            }
        }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, bounds)
        val options = BitmapFactory.Options().apply {
            inSampleSize = sample(bounds.outWidth, bounds.outHeight)
        }
        val bitmap = requireNotNull(BitmapFactory.decodeFile(file.path, options))
        val orientation = runCatching {
            ExifInterface(file.path).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)
        }.getOrDefault(1)
        val matrix = Matrix()
        when (orientation) {
            2 -> matrix.setScale(-1f, 1f)
            3 -> matrix.setRotate(180f)
            4 -> matrix.setScale(1f, -1f)
            5 -> { matrix.setRotate(90f); matrix.postScale(-1f, 1f) }
            6 -> matrix.setRotate(90f)
            7 -> { matrix.setRotate(270f); matrix.postScale(-1f, 1f) }
            8 -> matrix.setRotate(270f)
            else -> return bitmap
        }
        return try {
            Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
        } finally {
            bitmap.recycle()
        }
    }

    /** Renders a still image into an exact [dstWidth] x [dstHeight] frame matching the user's framing. */
    fun renderFramedBitmap(
        source: Bitmap,
        dstWidth: Int,
        dstHeight: Int,
        spec: WallpaperClipSpec,
    ): Bitmap {
        val w = dstWidth.coerceAtLeast(1)
        val h = dstHeight.coerceAtLeast(1)
        val out = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        drawFramed(canvas, source, w.toFloat(), h.toFloat(), spec, alpha = 255)
        return out
    }

    fun drawFramed(
        canvas: Canvas,
        source: Bitmap,
        dstWidth: Float,
        dstHeight: Float,
        spec: WallpaperClipSpec,
        alpha: Int = 255,
    ) {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG).apply {
            this.alpha = alpha.coerceIn(0, 255)
        }
        if (alpha >= 255) {
            canvas.drawColor(Color.BLACK)
        }
        val needsBackdrop = spec.blurBackdrop && (
            spec.fitMode == "contain" ||
                spec.scale < 1.0f ||
                spec.offsetX != 0f ||
                spec.offsetY != 0f ||
                spec.rotationDeg % 90f != 0f
            )
        if (needsBackdrop) {
            val blurred = createBlurredBackdrop(source)
            try {
                val bgScale = max(dstWidth / blurred.width, dstHeight / blurred.height) * 1.08f
                val bgMatrix = Matrix().apply {
                    postTranslate(-blurred.width / 2f, -blurred.height / 2f)
                    postScale(bgScale, bgScale)
                    postTranslate(dstWidth / 2f, dstHeight / 2f)
                }
                canvas.drawBitmap(blurred, bgMatrix, paint)
                val bgScrim = Paint().apply {
                    color = Color.argb(((alpha / 255f) * 90).roundToInt(), 0, 0, 0)
                }
                canvas.drawRect(0f, 0f, dstWidth, dstHeight, bgScrim)
            } finally {
                blurred.recycle()
            }
        }
        val fgMatrix = buildMatrix(
            source.width.toFloat(),
            source.height.toFloat(),
            dstWidth,
            dstHeight,
            spec,
        )
        canvas.drawBitmap(source, fgMatrix, paint)
        if (spec.dim > 0.005f) {
            val dimPaint = Paint().apply {
                color = Color.argb(((alpha / 255f) * spec.dim * 255f).roundToInt().coerceIn(0, 220), 0, 0, 0)
            }
            canvas.drawRect(0f, 0f, dstWidth, dstHeight, dimPaint)
        }
    }

    /** Fast downscale + separable box blur that works across all Android API levels. */
    private fun createBlurredBackdrop(source: Bitmap): Bitmap {
        val targetMax = 72
        val scale = min(1f, targetMax.toFloat() / max(source.width, source.height).coerceAtLeast(1))
        val bw = (source.width * scale).roundToInt().coerceAtLeast(8)
        val bh = (source.height * scale).roundToInt().coerceAtLeast(8)
        val small = Bitmap.createScaledBitmap(source, bw, bh, true)
        val pixels = IntArray(bw * bh)
        small.getPixels(pixels, 0, bw, 0, 0, bw, bh)
        val temp = IntArray(bw * bh)
        val radius = 5
        // Two passes of separable box blur approximate a smooth Gaussian blur.
        repeat(2) {
            boxBlurHorizontal(pixels, temp, bw, bh, radius)
            boxBlurVertical(temp, pixels, bw, bh, radius)
        }
        val blurred = Bitmap.createBitmap(bw, bh, Bitmap.Config.ARGB_8888)
        blurred.setPixels(pixels, 0, bw, 0, 0, bw, bh)
        if (small != source) small.recycle()
        return blurred
    }

    private fun boxBlurHorizontal(src: IntArray, dst: IntArray, w: Int, h: Int, r: Int) {
        val div = r * 2 + 1
        for (y in 0 until h) {
            val row = y * w
            var sr = 0; var sg = 0; var sb = 0
            for (i in -r..r) {
                val p = src[row + i.coerceIn(0, w - 1)]
                sr += (p shr 16) and 0xff
                sg += (p shr 8) and 0xff
                sb += p and 0xff
            }
            for (x in 0 until w) {
                dst[row + x] = (0xff shl 24) or ((sr / div) shl 16) or ((sg / div) shl 8) or (sb / div)
                val outP = src[row + (x - r).coerceIn(0, w - 1)]
                val inP = src[row + (x + r + 1).coerceIn(0, w - 1)]
                sr += ((inP shr 16) and 0xff) - ((outP shr 16) and 0xff)
                sg += ((inP shr 8) and 0xff) - ((outP shr 8) and 0xff)
                sb += (inP and 0xff) - (outP and 0xff)
            }
        }
    }

    private fun boxBlurVertical(src: IntArray, dst: IntArray, w: Int, h: Int, r: Int) {
        val div = r * 2 + 1
        for (x in 0 until w) {
            var sr = 0; var sg = 0; var sb = 0
            for (i in -r..r) {
                val p = src[i.coerceIn(0, h - 1) * w + x]
                sr += (p shr 16) and 0xff
                sg += (p shr 8) and 0xff
                sb += p and 0xff
            }
            for (y in 0 until h) {
                dst[y * w + x] = (0xff shl 24) or ((sr / div) shl 16) or ((sg / div) shl 8) or (sb / div)
                val outP = src[(y - r).coerceIn(0, h - 1) * w + x]
                val inP = src[(y + r + 1).coerceIn(0, h - 1) * w + x]
                sr += ((inP shr 16) and 0xff) - ((outP shr 16) and 0xff)
                sg += ((inP shr 8) and 0xff) - ((outP shr 8) and 0xff)
                sb += (inP and 0xff) - (outP and 0xff)
            }
        }
    }
}
