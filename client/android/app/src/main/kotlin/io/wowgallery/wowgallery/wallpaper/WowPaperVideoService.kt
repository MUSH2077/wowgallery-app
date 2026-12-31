package io.wowgallery.wowgallery.wallpaper

import io.wowgallery.wowgallery.wallpaper.web.WebWallpaperRenderer

import android.app.WallpaperManager
import android.app.wallpaper.WallpaperDescription
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Paint
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.service.wallpaper.WallpaperService
import android.view.SurfaceHolder
import androidx.annotation.OptIn
import androidx.annotation.RequiresApi
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.FileDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import java.io.File
import java.util.concurrent.Executors
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.roundToLong

/**
 * Local playback engine adapted from Wowpaper Engine (MUSH2077, MIT).
 * Supports both standalone single-video wallpapers and mixed photo+video
 * timeline playlists with framing, dimming, backdrop blur, trim, and live hot-reload.
 */
@OptIn(UnstableApi::class)
class WowPaperVideoService : WallpaperService() {
    override fun onCreateEngine(): Engine = LocalVideoEngine(null)

    @RequiresApi(36)
    override fun onCreateEngine(description: WallpaperDescription): Engine =
        LocalVideoEngine(description.id)

    private inner class LocalVideoEngine(private val descriptionId: String?) :
        Engine(), SharedPreferences.OnSharedPreferenceChangeListener {
        private val main = Handler(Looper.getMainLooper())
        private val decodeExecutor = Executors.newSingleThreadExecutor()
        private var candidate: String? = null
        private var retainedDescription: String? = null
        private var player: ExoPlayer? = null
        private var playingSingleId: String? = null
        private var playingSingleSpec: WallpaperClipSpec? = null
        private var activeWebId: String? = null
        private var webRenderer: WebWallpaperRenderer? = null
        private val scrollPanTransform = ScrollPanTransformation()
        private var surface: SurfaceHolder? = null
        private var surfaceWidth = 0
        private var surfaceHeight = 0
        private var shown = false
        private var destroyed = false
        private var targetFlags = WallpaperManager.FLAG_SYSTEM

        // Timeline state
        private var timelineMode = false
        private var timelineClips: List<Pair<WallpaperClipSpec, File>> = emptyList()
        private var timelineIndex = 0
        private var timelineVersionLoaded = -1L
        private var timelineGeneration = 0
        private var activeStillBitmap: Bitmap? = null
        private var pendingAdvance: Runnable? = null
        private var scrollWithPages = false
        private var lastXOffset = 0.5f

        override fun onCreate(surfaceHolder: SurfaceHolder) {
            super.onCreate(surfaceHolder)
            if (isPreview) {
                candidate = VideoWallpaperStore.candidate(this@WowPaperVideoService)
                candidate?.takeIf { it != VideoWallpaperStore.timelineId }?.let(VideoWallpaperStore::retain)
            } else {
                retainedDescription = when {
                    descriptionId == VideoWallpaperStore.timelineId -> VideoWallpaperStore.timelineId
                    else -> VideoWallpaperStore.file(this@WowPaperVideoService, descriptionId)
                        ?.let(VideoWallpaperStore::identifier)
                }
                retainedDescription?.takeIf { it != VideoWallpaperStore.timelineId }?.let(VideoWallpaperStore::retain)
                runCatching { VideoWallpaperStore.recover(this@WowPaperVideoService) }
            }
            if (Build.VERSION.SDK_INT >= 34) targetFlags = wallpaperFlags
            VideoWallpaperStore.preferences(this@WowPaperVideoService)
                .registerOnSharedPreferenceChangeListener(this)
            WallpaperQueueRuntime.prefs(this@WowPaperVideoService)
                .registerOnSharedPreferenceChangeListener(this)
        }

        @RequiresApi(36)
        override fun onApplyWallpaper(which: Int): WallpaperDescription? {
            val id = candidate
            if (id == null || !VideoWallpaperStore.markApplying(this@WowPaperVideoService, id, which)) {
                return super.onApplyWallpaper(which)
            }
            return WallpaperDescription.Builder().setId(id).build()
        }

        @RequiresApi(34)
        override fun onWallpaperFlagsChanged(which: Int) {
            super.onWallpaperFlagsChanged(which)
            targetFlags = which
            render(forceReload = false)
        }

        override fun onVisibilityChanged(visible: Boolean) {
            shown = visible
            if (visible && !isPreview) {
                runCatching { VideoWallpaperStore.recover(this@WowPaperVideoService) }
            }
            render(forceReload = false)
            if (visible && timelineMode) {
                val holder = surface
                val bitmap = activeStillBitmap
                if (holder != null && holder.surface.isValid && bitmap != null && !bitmap.isRecycled) {
                    drawStillFrame(holder, bitmap)
                }
            }
        }

        override fun onOffsetsChanged(
            xOffset: Float,
            yOffset: Float,
            xOffsetStep: Float,
            yOffsetStep: Float,
            xPixelOffset: Int,
            yPixelOffset: Int,
        ) {
            super.onOffsetsChanged(xOffset, yOffset, xOffsetStep, yOffsetStep, xPixelOffset, yPixelOffset)
            val safeX = if (xOffset.isFinite()) xOffset.coerceIn(0f, 1f) else 0.5f
            if (!scrollWithPages) {
                lastXOffset = 0.5f
                return
            }
            if (abs(safeX - lastXOffset) < 0.0005f) return
            lastXOffset = safeX
            scrollPanTransform.scrollOffset = safeX
            val holder = surface
            val bitmap = activeStillBitmap
            if (timelineMode && shown && holder != null && holder.surface.isValid && bitmap != null && !bitmap.isRecycled) {
                drawStillFrame(holder, bitmap)
            }
        }

        override fun onSurfaceCreated(holder: SurfaceHolder) {
            super.onSurfaceCreated(holder)
            surface = holder
            val frame = holder.surfaceFrame
            surfaceWidth = frame.width()
            surfaceHeight = frame.height()
            render(forceReload = false)
        }

        override fun onSurfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
            super.onSurfaceChanged(holder, format, width, height)
            surface = holder
            surfaceWidth = width
            surfaceHeight = height
            scrollPanTransform.surfaceWidth = width
            scrollPanTransform.surfaceHeight = height
            val currentWeb = webRenderer
            if (currentWeb != null && holder.surface.isValid) {
                currentWeb.attach(holder.surface, width, height)
                currentWeb.setVisible(shown)
                return
            }
            if (shown) {
                render(forceReload = true)
            }
        }

        override fun onSurfaceDestroyed(holder: SurfaceHolder) {
            surface = null
            stopAllPlayback()
            super.onSurfaceDestroyed(holder)
        }

        override fun onSharedPreferenceChanged(store: SharedPreferences?, key: String?) {
            if (destroyed) return
            if (key == WallpaperQueueRuntime.prefVersionKey) {
                main.post { render(forceReload = true) }
                return
            }
            if (!isPreview && key in setOf(
                    VideoWallpaperStore.activeHome,
                    VideoWallpaperStore.activeLock,
                    VideoWallpaperStore.singleVideoSpecKey,
                )
            ) {
                main.post { render(forceReload = true) }
            }
        }

        override fun onDestroy() {
            destroyed = true
            VideoWallpaperStore.preferences(this@WowPaperVideoService)
                .unregisterOnSharedPreferenceChangeListener(this)
            WallpaperQueueRuntime.prefs(this@WowPaperVideoService)
                .unregisterOnSharedPreferenceChangeListener(this)
            stopAllPlayback()
            decodeExecutor.shutdownNow()
            candidate?.takeIf { it != VideoWallpaperStore.timelineId }?.let {
                VideoWallpaperStore.release(this@WowPaperVideoService, it)
            }
            retainedDescription?.takeIf { it != VideoWallpaperStore.timelineId }?.let {
                VideoWallpaperStore.release(this@WowPaperVideoService, it)
            }
            super.onDestroy()
        }

        private fun resolveTargetId(): String? {
            val context = this@WowPaperVideoService
            return if (isPreview) candidate
            else retainedDescription ?: VideoWallpaperStore.active(context, targetFlags)
        }

        private fun render(forceReload: Boolean) {
            val holder = surface
            if (destroyed || !shown || holder == null || !holder.surface.isValid) {
                stopAllPlayback()
                return
            }
            val id = resolveTargetId()
            if (id != null && id.startsWith(VideoWallpaperStore.webPrefix)) {
                renderWebWallpaper(holder, id.removePrefix(VideoWallpaperStore.webPrefix))
            } else if (id == VideoWallpaperStore.timelineId) {
                releaseWebRenderer()
                renderTimeline(holder, forceReload)
            } else {
                releaseWebRenderer()
                renderSingleVideo(holder, id, forceReload)
            }
        }

        private fun renderWebWallpaper(holder: SurfaceHolder, webId: String) {
            if (timelineMode) {
                stopTimeline()
                timelineMode = false
            }
            releasePlayer()
            if (!holder.surface.isValid) return
            if (activeWebId == webId && webRenderer != null) {
                webRenderer?.setVisible(shown)
                return
            }
            releaseWebRenderer()
            activeWebId = webId
            val renderer = WebWallpaperRenderer(
                this@WowPaperVideoService,
                overrideId = webId,
            )
            webRenderer = renderer
            val (fallbackW, fallbackH) = WallpaperQueueRuntime.realDisplaySize(this@WowPaperVideoService)
            val w = (if (surfaceWidth > 0) surfaceWidth else holder.surfaceFrame.width()).takeIf { it > 0 } ?: fallbackW
            val h = (if (surfaceHeight > 0) surfaceHeight else holder.surfaceFrame.height()).takeIf { it > 0 } ?: fallbackH
            renderer.attach(holder.surface, w, h)
            renderer.setVisible(shown)
        }

        private fun releaseWebRenderer() {
            webRenderer?.destroy()
            webRenderer = null
            activeWebId = null
        }

        private fun applyVideoEffectsSafely(engine: ExoPlayer, spec: WallpaperClipSpec) {
            val allowScroll = WallpaperQueueRuntime.isScrollWithPages(this@WowPaperVideoService)
            scrollWithPages = allowScroll
            scrollPanTransform.enabled = allowScroll
            scrollPanTransform.fitMode = spec.fitMode
            scrollPanTransform.rotationDeg = spec.rotationDeg
            scrollPanTransform.surfaceWidth = surfaceWidth
            scrollPanTransform.surfaceHeight = surfaceHeight
            val effects = VideoWallpaperEffects.buildEffects(spec, scrollPanTransform)
            runCatching {
                engine.setVideoEffects(effects)
            }.onFailure {
                // Retry with plain playback if device GPU rejects an effect shader.
                runCatching { engine.setVideoEffects(emptyList()) }
            }
        }

        private fun renderSingleVideo(holder: SurfaceHolder, id: String?, forceReload: Boolean) {
            if (timelineMode) {
                stopTimeline()
                timelineMode = false
            }
            val context = this@WowPaperVideoService
            val file = VideoWallpaperStore.file(context, id)
            val spec = VideoWallpaperStore.singleVideoSpec(context)
            if (!forceReload && id != null && playingSingleId == id && player != null && playingSingleSpec == spec) {
                return
            }
            releasePlayer()
            if (id == null || file == null) return
            VideoWallpaperStore.retain(id)
            playingSingleId = id
            playingSingleSpec = spec
            try {
                val engine = ExoPlayer.Builder(context).build()
                player = engine
                engine.repeatMode = Player.REPEAT_MODE_ONE
                engine.volume = if (spec.muted) 0f else 1f
                engine.playbackParameters = PlaybackParameters(spec.playbackSpeed)
                engine.videoScalingMode = if (spec.fitMode == "contain") {
                    C.VIDEO_SCALING_MODE_SCALE_TO_FIT
                } else {
                    C.VIDEO_SCALING_MODE_SCALE_TO_FIT_WITH_CROPPING
                }
                engine.setVideoSurfaceHolder(holder)
                applyVideoEffectsSafely(engine, spec)
                engine.setMediaSource(
                    ProgressiveMediaSource.Factory(FileDataSource.Factory())
                        .createMediaSource(MediaItem.fromUri(Uri.fromFile(file))),
                )
                engine.prepare()
                engine.play()
            } catch (_: Exception) {
                releasePlayer()
            }
        }

        private fun renderTimeline(holder: SurfaceHolder, forceReload: Boolean) {
            val context = this@WowPaperVideoService
            val version = WallpaperQueueRuntime.prefs(context)
                .getLong(WallpaperQueueRuntime.prefVersionKey, 0L)
            val needsLoad = !timelineMode || forceReload || timelineVersionLoaded != version || timelineClips.isEmpty()
            if (needsLoad) {
                stopAllPlayback()
                timelineMode = true
                timelineVersionLoaded = version
                timelineClips = WallpaperQueueRuntime.committedTimeline(context)
                if (timelineClips.isEmpty()) {
                    drawEmptySurface(holder)
                    return
                }
                if (timelineIndex >= timelineClips.size) timelineIndex = 0
                playTimelineClip(holder, timelineIndex, ++timelineGeneration)
            } else if (player == null && activeStillBitmap == null && pendingAdvance == null) {
                if (timelineIndex >= timelineClips.size) timelineIndex = 0
                playTimelineClip(holder, timelineIndex, ++timelineGeneration)
            }
        }

        private fun playTimelineClip(holder: SurfaceHolder, index: Int, generation: Int) {
            if (destroyed || !shown || !timelineMode || generation != timelineGeneration) return
            if (timelineClips.isEmpty()) {
                drawEmptySurface(holder)
                return
            }
            val safeIndex = index % timelineClips.size
            timelineIndex = safeIndex
            val (spec, file) = timelineClips[safeIndex]
            cancelAdvance()

            if (spec.video) {
                playTimelineVideoClip(holder, spec, file, generation)
            } else {
                playTimelineStillClip(holder, spec, file, generation)
            }
        }

        private fun playTimelineStillClip(
            holder: SurfaceHolder,
            spec: WallpaperClipSpec,
            file: File,
            generation: Int,
        ) {
            // Detach ExoPlayer before acquiring a Canvas on the Surface.
            releasePlayer()
            val (fallbackW, fallbackH) = WallpaperQueueRuntime.realDisplaySize(this@WowPaperVideoService)
            val viewW = (if (surfaceWidth > 0) surfaceWidth else holder.surfaceFrame.width())
                .takeIf { it > 0 } ?: fallbackW
            val viewH = (if (surfaceHeight > 0) surfaceHeight else holder.surfaceFrame.height())
                .takeIf { it > 0 } ?: fallbackH
            val allowParallax = WallpaperQueueRuntime.isScrollWithPages(this@WowPaperVideoService)
            scrollWithPages = allowParallax
            if (!allowParallax) lastXOffset = 0.5f
            val renderW = if (allowParallax && !isPreview) {
                (viewW * 1.35f).roundToInt().coerceAtLeast(viewW)
            } else {
                viewW
            }

            decodeExecutor.execute {
                val decoded = runCatching {
                    val raw = WallpaperFramingRenderer.decodeBounded(file, maxPixels = 6_000_000L)
                    try {
                        WallpaperFramingRenderer.renderFramedBitmap(raw, renderW, viewH, spec)
                    } finally {
                        raw.recycle()
                    }
                }.getOrNull()
                main.post {
                    if (destroyed || !shown || !timelineMode || generation != timelineGeneration) {
                        decoded?.recycle()
                        return@post
                    }
                    if (decoded == null) {
                        advanceTimeline(generation)
                        return@post
                    }
                    val currentHolder = surface
                    if (currentHolder == null || !currentHolder.surface.isValid) {
                        decoded.recycle()
                        return@post
                    }
                    val previous = activeStillBitmap
                    activeStillBitmap = decoded
                    drawStillFrame(currentHolder, decoded)
                    previous?.recycle()
                    if (timelineClips.size > 1) {
                        scheduleAdvance(spec.durationMs, generation)
                    }
                }
            }
        }

        private fun playTimelineVideoClip(
            holder: SurfaceHolder,
            spec: WallpaperClipSpec,
            file: File,
            generation: Int,
        ) {
            releaseStillBitmap()
            releasePlayer()
            val context = this@WowPaperVideoService
            val singleClipLoop = timelineClips.size == 1
            try {
                val engine = ExoPlayer.Builder(context).build()
                player = engine
                engine.volume = if (spec.muted) 0f else 1f
                engine.videoScalingMode = if (spec.fitMode == "contain") {
                    C.VIDEO_SCALING_MODE_SCALE_TO_FIT
                } else {
                    C.VIDEO_SCALING_MODE_SCALE_TO_FIT_WITH_CROPPING
                }
                engine.repeatMode = if (singleClipLoop) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
                engine.playbackParameters = PlaybackParameters(spec.playbackSpeed)
                engine.setVideoSurfaceHolder(holder)
                applyVideoEffectsSafely(engine, spec)

                val mediaItem = MediaItem.Builder()
                    .setUri(Uri.fromFile(file))
                    .setClippingConfiguration(
                        MediaItem.ClippingConfiguration.Builder()
                            .setStartPositionMs(spec.startMs.coerceAtLeast(0L))
                            .setEndPositionMs(spec.endMs.coerceAtLeast(spec.startMs + 500L))
                            .build(),
                    )
                    .build()

                engine.addListener(object : Player.Listener {
                    override fun onPlaybackStateChanged(playbackState: Int) {
                        if (!singleClipLoop && playbackState == Player.STATE_ENDED) {
                            advanceTimeline(generation)
                        }
                    }

                    override fun onPlayerError(error: PlaybackException) {
                        if (!singleClipLoop) {
                            advanceTimeline(generation)
                        }
                    }
                })
                engine.setMediaSource(
                    ProgressiveMediaSource.Factory(FileDataSource.Factory())
                        .createMediaSource(mediaItem),
                )
                engine.prepare()
                engine.play()

                if (!singleClipLoop) {
                    val expectedMs = (spec.durationMs / spec.playbackSpeed.coerceAtLeast(0.25f))
                        .roundToLong()
                        .coerceAtLeast(500L) + 450L
                    scheduleAdvance(expectedMs, generation)
                }
            } catch (_: Exception) {
                releasePlayer()
                if (!singleClipLoop) advanceTimeline(generation)
            }
        }

        private fun scheduleAdvance(delayMs: Long, generation: Int) {
            cancelAdvance()
            val runnable = Runnable { advanceTimeline(generation) }
            pendingAdvance = runnable
            main.postDelayed(runnable, delayMs.coerceAtLeast(500L))
        }

        private fun advanceTimeline(generation: Int) {
            if (destroyed || !shown || !timelineMode || generation != timelineGeneration) return
            val holder = surface ?: return
            if (!holder.surface.isValid || timelineClips.isEmpty()) return
            timelineIndex = (timelineIndex + 1) % timelineClips.size
            playTimelineClip(holder, timelineIndex, generation)
        }

        private fun drawStillFrame(holder: SurfaceHolder, bitmap: Bitmap) {
            val canvas = runCatching {
                if (Build.VERSION.SDK_INT >= 26) holder.lockHardwareCanvas() else holder.lockCanvas()
            }.getOrNull() ?: runCatching { holder.lockCanvas() }.getOrNull() ?: return
            try {
                canvas.drawColor(Color.BLACK)
                val cw = canvas.width.toFloat()
                val ch = canvas.height.toFloat()
                val bw = bitmap.width.toFloat()
                val bh = bitmap.height.toFloat()
                val extraX = (bw - cw).coerceAtLeast(0f)
                val dx = if (scrollWithPages && extraX > 1f) {
                    -(extraX * lastXOffset.coerceIn(0f, 1f))
                } else {
                    (cw - bw) / 2f
                }
                val dy = (ch - bh) / 2f
                canvas.drawBitmap(bitmap, dx, dy, Paint(Paint.FILTER_BITMAP_FLAG))
            } finally {
                runCatching { holder.unlockCanvasAndPost(canvas) }
            }
        }

        private fun drawEmptySurface(holder: SurfaceHolder) {
            val canvas = runCatching { holder.lockCanvas() }.getOrNull() ?: return
            try {
                canvas.drawColor(Color.BLACK)
            } finally {
                runCatching { holder.unlockCanvasAndPost(canvas) }
            }
        }

        private fun cancelAdvance() {
            pendingAdvance?.let(main::removeCallbacks)
            pendingAdvance = null
        }

        private fun stopTimeline() {
            timelineGeneration++
            cancelAdvance()
            releaseStillBitmap()
        }

        private fun stopAllPlayback() {
            stopTimeline()
            releasePlayer()
            releaseWebRenderer()
        }

        private fun releaseStillBitmap() {
            activeStillBitmap?.recycle()
            activeStillBitmap = null
        }

        private fun releasePlayer() {
            val active = player
            player = null
            if (active != null) {
                runCatching { active.clearVideoSurface() }
                runCatching { active.release() }
            }
            playingSingleId?.let { VideoWallpaperStore.release(this@WowPaperVideoService, it) }
            playingSingleId = null
            playingSingleSpec = null
        }
    }
}
