/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.web
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.roundToInt

internal data class WebWallpaperLayoutSpec(
    val virtualWidth: Int,
    val virtualHeight: Int,
    val contentWidth: Int,
    val contentHeight: Int,
    val viewRotation: Float,
)

internal fun webWallpaperLayoutSpec(
    surfaceWidth: Int,
    surfaceHeight: Int,
    scale: Double,
    rotation: Int,
    preview: Boolean,
): WebWallpaperLayoutSpec {
    val width = (surfaceWidth * scale).roundToInt().coerceAtLeast(1)
    val height = (surfaceHeight * scale).roundToInt().coerceAtLeast(1)
    val rotated = !preview && rotation in setOf(90, 270)
    return WebWallpaperLayoutSpec(width, height, if (rotated) height else width,
        if (rotated) width else height, if (preview) 0f else rotation.toFloat())
}

internal data class WebWallpaperGeometry(
    val layout: WebWallpaperLayoutSpec,
    val contentScale: Double,
    val translationX: Double,
    val translationY: Double,
    val overflowX: Double,
    val overflowY: Double,
)

internal fun webWallpaperGeometry(
    width: Int,
    height: Int,
    config: WebWallpaperConfig,
    preview: Boolean,
): WebWallpaperGeometry {
    val viewport = webWallpaperLayoutSpec(width, height, config.scale, config.rotation, preview)
    val contentWidth = if (config.frameMode == "wide16x9") {
        ceil(viewport.contentHeight * 16.0 / 9.0).toInt().coerceAtLeast(1)
    } else viewport.contentWidth
    val content = viewport.copy(contentWidth = contentWidth)
    val logicalContentWidth = if (config.frameMode == "wide16x9") {
        viewport.contentHeight.toDouble() * 16.0 / 9.0
    } else content.contentWidth.toDouble()
    val logicalContentHeight = content.contentHeight.toDouble()
    val cover = max(viewport.contentWidth.toDouble() / logicalContentWidth,
        viewport.contentHeight.toDouble() / logicalContentHeight)
    val scale = cover * config.zoom
    val overflowX = (logicalContentWidth * scale - viewport.contentWidth).coerceAtLeast(0.0)
    val overflowY = (logicalContentHeight * scale - viewport.contentHeight).coerceAtLeast(0.0)
    val x = overflowX * (.5 - config.panX)
    val y = overflowY * (.5 - config.panY)
    val (offsetX, offsetY) = rotateWallpaperPoint(x, y, content.viewRotation.toInt())
    return WebWallpaperGeometry(content, scale, offsetX, offsetY, overflowX, overflowY)
}

internal fun dragWebWallpaper(
    config: WebWallpaperConfig,
    geometry: WebWallpaperGeometry,
    deltaX: Double,
    deltaY: Double,
): WebWallpaperConfig {
    val (x, y) = rotateWallpaperPoint(deltaX * config.scale, deltaY * config.scale,
        (360 - geometry.layout.viewRotation.toInt()) % 360)
    return config.copy(
        panX = if (geometry.overflowX > .01)
            (config.panX - x / geometry.overflowX).coerceIn(0.0, 1.0) else .5,
        panY = if (geometry.overflowY > .01)
            (config.panY - y / geometry.overflowY).coerceIn(0.0, 1.0) else .5,
    )
}

internal fun zoomWebWallpaper(
    config: WebWallpaperConfig,
    width: Int,
    height: Int,
    factor: Double,
    focusX: Double,
    focusY: Double,
): WebWallpaperConfig {
    if (!factor.isFinite() || factor <= 0) return config
    val zoom = (config.zoom * factor).coerceIn(1.0, 2.5)
    if (zoom == config.zoom || width <= 0 || height <= 0) return config
    val before = webWallpaperGeometry(width, height, config, preview = true)
    val after = webWallpaperGeometry(width, height, config.copy(zoom = zoom), preview = true)
    fun position(pan: Double, oldOverflow: Double, newOverflow: Double, focus: Double): Double {
        if (newOverflow < .01) return .5
        val offset = oldOverflow * (.5 - pan)
        val nextOffset = focus - (focus - offset) * (zoom / config.zoom)
        return (.5 - nextOffset / newOverflow).coerceIn(0.0, 1.0)
    }
    return config.copy(zoom = zoom,
        panX = position(config.panX, before.overflowX, after.overflowX,
            (focusX - width / 2.0) * config.scale),
        panY = position(config.panY, before.overflowY, after.overflowY,
            (focusY - height / 2.0) * config.scale))
}

private fun rotateWallpaperPoint(x: Double, y: Double, rotation: Int) = when (rotation) {
    90 -> -y to x
    180 -> -x to -y
    270 -> y to -x
    else -> x to y
}
