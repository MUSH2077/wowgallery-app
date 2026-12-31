/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.web

import android.app.Presentation
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.view.Surface
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import kotlin.math.roundToInt

internal class WebWallpaperRenderer(
    private val context: Context,
    private val overrideId: String? = null,
    private var previewConfig: WebWallpaperConfig? = null,
) {
    private val handler = Handler(Looper.getMainLooper())
    private val store = WebWallpaperStore(context)
    private val powerManager = context.applicationContext.getSystemService(PowerManager::class.java)
    private var display: VirtualDisplay? = null
    private var presentation: Presentation? = null
    private var runtime: WebWallpaperRuntime? = null
    private var contentLayout: WallpaperContentLayout? = null
    private var surface: Surface? = null
    private var width = 0
    private var height = 0
    private var visible = false
    private var destroyed = false
    private var renderFailures = 0
    private var previous: Triple<String, Double, String>? = null
    private var checkedId: String? = null
    private var checkedAvailable = false
    private var interacting = false
    private var surfaceAttachedToDisplay = false
    private var presentationVisible = false
    private var powerSaveReceiverRegistered = false
    private val powerSaveReceiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context?, intent: Intent?) {
            handler.post { if (!destroyed && visible) applySurfaceFrameRate() }
        }
    }
    private val removeStore = store.observe { changedId ->
        handler.post {
            if (destroyed) return@post
            val currentId = overrideId ?: store.get().id
            if (changedId == null || changedId == currentId || changedId == previous?.first) {
                checkedId = null
                render()
            }
        }
    }

    init {
        powerSaveReceiverRegistered = runCatching {
            val filter = IntentFilter(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
            if (Build.VERSION.SDK_INT >= 33) {
                context.applicationContext.registerReceiver(
                    powerSaveReceiver,
                    filter,
                    Context.RECEIVER_NOT_EXPORTED,
                )
            } else {
                @Suppress("DEPRECATION")
                context.applicationContext.registerReceiver(powerSaveReceiver, filter)
            }
            true
        }.getOrDefault(false)
    }

    fun attach(surface: Surface, width: Int, height: Int) {
        check(Looper.myLooper() == Looper.getMainLooper())
        releaseDisplay()
        this.surface = surface
        this.width = width
        this.height = height
        checkedId = null
        render()
    }

    fun setVisible(value: Boolean) {
        visible = value
        if (value) {
            if (runtime == null && surface?.isValid == true) {
                render()
            } else {
                val output = surface?.takeIf { it.isValid }
                val activeDisplay = display
                if (activeDisplay != null && output != null && !surfaceAttachedToDisplay) {
                    if (runCatching { activeDisplay.setSurface(output) }.isSuccess) {
                        surfaceAttachedToDisplay = true
                    }
                }
                if (visible) applySurfaceFrameRate()
                runtime?.view?.visibility = View.VISIBLE
                val activePresentation = presentation
                if (activePresentation != null && !presentationVisible) {
                    if (runCatching { activePresentation.show() }.isSuccess) {
                        presentationVisible = true
                    }
                }
                runtime?.setVisible(true)
            }
        } else {
            runtime?.setVisible(false)
            runtime?.view?.visibility = View.INVISIBLE
            val activePresentation = presentation
            if (activePresentation != null && presentationVisible) {
                if (runCatching { activePresentation.hide() }.isSuccess) {
                    presentationVisible = false
                }
            }
            val activeDisplay = display
            if (activeDisplay != null && surfaceAttachedToDisplay) {
                if (runCatching { activeDisplay.setSurface(null) }.isSuccess) {
                    surfaceAttachedToDisplay = false
                }
            }
        }
    }

    private fun applySurfaceFrameRate(current: WebWallpaperConfig? = null) {
        if (Build.VERSION.SDK_INT < 30) return
        val output = surface?.takeIf { it.isValid } ?: return
        val config = current ?: previewConfig ?: store.get(overrideId)
        val effectiveFps = if (powerManager?.isPowerSaveMode == true) 30 else config.fps
        runCatching {
            output.setFrameRate(effectiveFps.toFloat(), Surface.FRAME_RATE_COMPATIBILITY_DEFAULT)
        }
    }

    private fun render() {
        val surface = surface?.takeIf { it.isValid } ?: return
        if (width <= 0 || height <= 0) return
        val id = overrideId ?: store.get().id ?: run {
            releaseDisplay()
            return
        }
        val config = previewConfig ?: store.get(id)
        if (checkedId != id || !checkedAvailable) {
            checkedId = id
            checkedAvailable = WebLibrary(context).contains(id)
        }
        if (!checkedAvailable) {
            releaseDisplay()
            return
        }
        if (visible) applySurfaceFrameRate(config)
        val geometry = webWallpaperGeometry(width, height, config, previewConfig != null)
        if (previous == Triple(id, config.scale, config.networkMode) && runtime != null) {
            contentLayout?.update(geometry)
            runtime?.updatePreviewConfig(config)
            runtime?.setDisplayRotation(if (previewConfig == null) config.rotation else 0)
            return
        }
        releaseDisplay()
        try {
            val density = context.resources.displayMetrics.densityDpi
            val spec = geometry.layout
            val virtualWidth = spec.virtualWidth
            val virtualHeight = spec.virtualHeight
            val densityDpi = (density * config.scale).roundToInt().coerceAtLeast(1)
            display = context.getSystemService(DisplayManager::class.java)?.createVirtualDisplay(
                "WowPaper Web",
                virtualWidth,
                virtualHeight,
                densityDpi,
                if (visible) surface else null,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY or DisplayManager.VIRTUAL_DISPLAY_FLAG_PRESENTATION,
            ) ?: throw IllegalStateException("设备无法创建网页壁纸画面")
            surfaceAttachedToDisplay = visible
            presentation = Presentation(context, display!!.display).also { window ->
                window.window?.addFlags(
                    WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED or
                        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                        WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
                )
                lateinit var created: WebWallpaperRuntime
                created = WebWallpaperRuntime(
                    window.context,
                    id,
                    previewConfig = previewConfig,
                    onPageLoaded = { renderFailures = 0 },
                    onRenderProcessGone = {
                        handler.post {
                            if (!destroyed && runtime === created) {
                                releaseDisplay()
                                if (renderFailures++ == 0) {
                                    handler.postDelayed({ if (!destroyed && runtime == null) render() }, 500)
                                }
                            }
                        }
                    },
                )
                runtime = created
                created.setDisplayRotation(if (previewConfig == null) config.rotation else 0)
                created.setInteraction(interacting)
                created.view.visibility = if (visible) View.VISIBLE else View.INVISIBLE
                val container = WallpaperContentLayout(window.context, created.view, geometry)
                contentLayout = container
                container.setBackgroundColor(Color.BLACK)
                window.setContentView(container)
                if (visible) {
                    window.show()
                    presentationVisible = true
                } else {
                    presentationVisible = false
                }
            }
            previous = Triple(id, config.scale, config.networkMode)
            runtime?.setVisible(visible)
        } catch (_: Exception) {
            releaseDisplay()
        }
    }

    private fun releaseDisplay() {
        presentation?.dismiss()
        presentation = null
        runtime?.destroy()
        runtime = null
        contentLayout = null
        display?.release()
        display = null
        surfaceAttachedToDisplay = false
        presentationVisible = false
        previous = null
    }

    fun destroy() {
        destroyed = true
        handler.removeCallbacksAndMessages(null)
        if (powerSaveReceiverRegistered) {
            powerSaveReceiverRegistered = false
            runCatching { context.applicationContext.unregisterReceiver(powerSaveReceiver) }
        }
        removeStore()
        releaseDisplay()
        surface = null
    }
}

internal fun wallpaperContentPixelSize(layout: WebWallpaperLayoutSpec): Pair<Int, Int> =
    layout.contentWidth.coerceAtLeast(1) to layout.contentHeight.coerceAtLeast(1)

private class WallpaperContentLayout(
    context: Context,
    content: View,
    private var geometry: WebWallpaperGeometry,
) : ViewGroup(context) {
    init {
        val (w, h) = wallpaperContentPixelSize(geometry.layout)
        addView(content, LayoutParams(w, h))
        applyTransform()
    }

    fun update(next: WebWallpaperGeometry) {
        val changedLayout = geometry.layout != next.layout
        geometry = next
        if (changedLayout) {
            val (w, h) = wallpaperContentPixelSize(next.layout)
            getChildAt(0).layoutParams = LayoutParams(w, h)
        }
        applyTransform()
        if (changedLayout) requestLayout()
    }

    private fun applyTransform() {
        getChildAt(0).apply {
            pivotX = geometry.layout.contentWidth / 2f
            pivotY = geometry.layout.contentHeight / 2f
            rotation = geometry.layout.viewRotation
            scaleX = geometry.contentScale.toFloat()
            scaleY = geometry.contentScale.toFloat()
            translationX = geometry.translationX.toFloat()
            translationY = geometry.translationY.toFloat()
        }
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = MeasureSpec.getSize(widthMeasureSpec)
        val h = MeasureSpec.getSize(heightMeasureSpec)
        getChildAt(0).measure(
            MeasureSpec.makeMeasureSpec(geometry.layout.contentWidth, MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(geometry.layout.contentHeight, MeasureSpec.EXACTLY),
        )
        setMeasuredDimension(w, h)
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        val child = getChildAt(0)
        val childLeft = (right - left - child.measuredWidth) / 2
        val childTop = (bottom - top - child.measuredHeight) / 2
        child.layout(childLeft, childTop, childLeft + child.measuredWidth, childTop + child.measuredHeight)
    }
}
