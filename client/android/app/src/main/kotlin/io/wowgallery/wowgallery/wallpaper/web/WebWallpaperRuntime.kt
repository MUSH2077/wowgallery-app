/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.web

import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.webkit.CookieManager
import android.webkit.GeolocationPermissions
import android.webkit.JsPromptResult
import android.webkit.JsResult
import android.webkit.PermissionRequest
import android.webkit.RenderProcessGoneDetail
import android.webkit.ServiceWorkerClient
import android.webkit.ServiceWorkerController
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import org.json.JSONObject
import java.util.concurrent.CopyOnWriteArraySet

@SuppressLint("SetJavaScriptEnabled")
internal class WebWallpaperRuntime(
    context: Context,
    private val id: String,
    private var previewConfig: WebWallpaperConfig? = null,
    private val onPageLoaded: () -> Unit = {},
    private val onRenderProcessGone: () -> Unit = {},
) {
    val view = WebView(context)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val store = WebWallpaperStore(context)
    private val library = WebLibrary(context)
    private val project = runCatching { library.project(id) }.getOrElse { JSONObject() }
    private val entry = library.entryFile(id)
    private val folder = library.workFolder(id)
    private val assets = WebWallpaperAssets(folder, id, entry.relativeTo(folder).invariantSeparatorsPath)
    private val networkPolicy = WebNetworkPolicy((previewConfig ?: store.get(id)).networkMode)
    private val network = WebNetworkClient(networkPolicy, allowFakeIp = {
        val connectivity = context.getSystemService(ConnectivityManager::class.java)
        runCatching {
            connectivity?.getNetworkCapabilities(connectivity.activeNetwork)
                ?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
        }.getOrDefault(false)
    })
    private var paused = true
    private var pageLoaded = false
    private var destroyed = false
    private var removeMedia: (() -> Unit)? = null
    private val removeStore: () -> Unit
    private var interacting = false
    private val inputs = WebWallpaperInputs { script, done -> view.evaluateJavascript(script) { done() } }
    private val gyro = WebGyroParallax(context) { x, y -> queueInput("parallax", "$x,$y") }
    private val spectrum = WebAudioSpectrum(context) { bins -> queueInput("audio", bins.joinToString(",", "[", "]")) }
    private val powerManager = context.applicationContext.getSystemService(PowerManager::class.java)
    private var powerSaveReceiverRegistered = false
    private var visibilityGeneration = 0
    private var viewSuspended = false
    private val powerSaveReceiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context?, intent: Intent?) {
            mainHandler.post { if (!destroyed && !paused) apply() }
        }
    }

    init {
        view.setBackgroundColor(Color.BLACK)
        view.isFocusable = false
        view.isClickable = false
        view.setOnTouchListener { _, _ -> true }
        CookieManager.getInstance().apply {
            setAcceptCookie(false)
            setAcceptThirdPartyCookies(view, false)
        }
        view.settings.apply {
            javaScriptEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            @Suppress("DEPRECATION")
            allowFileAccessFromFileURLs = false
            @Suppress("DEPRECATION")
            allowUniversalAccessFromFileURLs = false
            domStorageEnabled = false
            @Suppress("DEPRECATION")
            databaseEnabled = false
            setSupportMultipleWindows(false)
            javaScriptCanOpenWindowsAutomatically = false
            mediaPlaybackRequiresUserGesture = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            cacheMode = WebSettings.LOAD_NO_CACHE
            setGeolocationEnabled(false)
        }
        runCatching {
            ServiceWorkerController.getInstance().apply {
                serviceWorkerWebSettings.allowFileAccess = false
                serviceWorkerWebSettings.allowContentAccess = false
                serviceWorkerWebSettings.blockNetworkLoads = true
                setServiceWorkerClient(object : ServiceWorkerClient() {
                    override fun shouldInterceptRequest(request: WebResourceRequest) =
                        response(WebWallpaperAssets.denied())
                })
            }
        }
        view.webChromeClient = object : WebChromeClient() {
            override fun onPermissionRequest(request: PermissionRequest) = request.deny()
            override fun onJsAlert(view: WebView, url: String, message: String, result: JsResult): Boolean {
                result.cancel()
                return true
            }
            override fun onJsConfirm(view: WebView, url: String, message: String, result: JsResult): Boolean {
                result.cancel()
                return true
            }
            override fun onJsPrompt(
                view: WebView,
                url: String,
                message: String,
                defaultValue: String,
                result: JsPromptResult,
            ): Boolean {
                result.cancel()
                return true
            }
            @Suppress("DEPRECATION")
            override fun onJsBeforeUnload(view: WebView, url: String, message: String, result: JsResult): Boolean {
                result.cancel()
                return true
            }
            override fun onGeolocationPermissionsShowPrompt(
                origin: String,
                callback: GeolocationPermissions.Callback,
            ) {
                callback.invoke(origin, false, false)
            }
        }
        view.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                !assets.accepts(request.url.toString())

            @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
            override fun shouldOverrideUrlLoading(view: WebView, url: String): Boolean =
                !assets.accepts(url)

            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse {
                val url = request.url.toString()
                if (!assets.accepts(url) && request.isForMainFrame) {
                    return response(WebWallpaperAssets.denied("external-navigation"))
                }
                if (!assets.accepts(url)) {
                    val resource = network.open(url, request.method, request.requestHeaders)
                    return WebResourceResponse(
                        resource.mime,
                        resource.encoding,
                        resource.status,
                        resource.reason,
                        resource.headers,
                        resource.stream,
                    )
                }
                val range = request.requestHeaders.entries.firstOrNull { it.key.equals("Range", true) }?.value
                val asset = when (request.method.uppercase()) {
                    "GET", "HEAD" -> assets.open(
                        url,
                        range,
                        head = request.method.equals("HEAD", true),
                        document = request.isForMainFrame,
                    )
                    else -> WebWallpaperAssets.denied("method-not-GET", 405)
                }
                return response(asset)
            }

            override fun onPageFinished(view: WebView, url: String) {
                if (!destroyed) {
                    pageLoaded = true
                    onPageLoaded()
                    apply()
                    syncMedia()
                    if (!paused) WebMediaBridge.publishCurrent(view.context)
                }
            }

            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                destroy()
                onRenderProcessGone()
                return true
            }
        }
        instances.add(this)
        removeStore = store.observe { changedId ->
            if (changedId == null || changedId == id) mainHandler.post { if (!destroyed && !paused) apply() }
        }
        powerSaveReceiverRegistered = runCatching {
            val filter = IntentFilter(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
            if (Build.VERSION.SDK_INT >= 33) {
                view.context.applicationContext.registerReceiver(
                    powerSaveReceiver,
                    filter,
                    Context.RECEIVER_NOT_EXPORTED,
                )
            } else {
                @Suppress("DEPRECATION")
                view.context.applicationContext.registerReceiver(powerSaveReceiver, filter)
            }
            true
        }.getOrDefault(false)
        view.loadUrl(assets.entryUrl)
    }

    private fun response(asset: WebAsset) = WebResourceResponse(
        asset.mime,
        if (asset.mime.startsWith("text/") || asset.mime in setOf("application/javascript", "application/json")) {
            asset.encoding
        } else null,
        asset.status,
        asset.reasonPhrase,
        WebWallpaperAssets.headers +
            ("Content-Security-Policy" to networkPolicy.contentSecurityPolicy()) + asset.headers,
        asset.stream,
    )

    private fun evaluate(script: String) {
        if (!destroyed) view.evaluateJavascript(script, null)
    }

    private fun effectiveFps(config: WebWallpaperConfig): Int =
        if (powerManager?.isPowerSaveMode == true) 30 else config.fps

    private fun applyState(send: (String) -> Unit) {
        val (saved, values) = store.runtimeState(id)
        val config = currentConfig(saved)
        val properties = runCatching { WebProperties.applied(project, values) }.getOrElse { JSONObject() }
        val state = JSONObject()
            .put("fps", effectiveFps(config))
            .put("muted", config.muted)
            .put("language", "zh-chs")
            .put("paused", paused)
            .put("properties", properties)
        send("window.__wallforge?.apply($state);")
        if (!paused) syncInputs(config)
    }

    private fun apply() {
        if (!pageLoaded) return
        applyState(::evaluate)
    }

    private fun currentConfig(current: WebWallpaperConfig = store.get(id)): WebWallpaperConfig =
        previewConfig?.copy(
            gyroParallax = current.gyroParallax,
            audioSpectrum = current.audioSpectrum,
            gyroSensitivity = current.gyroSensitivity,
            muted = current.muted,
        ) ?: current

    private fun syncInputs(config: WebWallpaperConfig = currentConfig()) {
        val capabilities = webWallpaperRuntimeCapabilities(config, project)
        val active = pageLoaded && !paused && !destroyed
        val audioEnabled = active && config.audioSpectrum && capabilities.audio != false
        gyro.setSensitivity(config.gyroSensitivity)
        gyro.setEnabled(active && config.gyroParallax && capabilities.parallax != false && !interacting)
        spectrum.setEnabled(audioEnabled)
        inputs.setAudioEnabled(audioEnabled)
    }

    private fun queueInput(kind: String, arguments: String) {
        if (destroyed || paused || !pageLoaded) return
        inputs.queue(kind, arguments)
    }

    fun setInteraction(active: Boolean) {
        interacting = active
        if (!active) gyro.reset()
        syncInputs()
    }

    fun setDisplayRotation(rotation: Int) { gyro.setRotation(rotation) }

    fun updatePreviewConfig(config: WebWallpaperConfig) {
        if (destroyed) return
        val previous = previewConfig ?: return
        previewConfig = config
        if (previous.fps != config.fps) apply()
    }

    fun setVisible(visible: Boolean) {
        if (destroyed) return
        if (visible && !paused) return
        if (!visible && paused && viewSuspended) return
        val generation = ++visibilityGeneration
        paused = !visible
        if (visible) {
            viewSuspended = false
            view.resumeTimers()
            view.onResume()
            apply()
            syncMedia()
        } else {
            val clearAudio = inputs.reset()
            removeMedia?.invoke()
            removeMedia = null
            gyro.setEnabled(false)
            spectrum.setEnabled(false)
            if (pageLoaded) {
                applyState { script ->
                    val stop = if (clearAudio) "window.__wallforge?.audio([]);" else ""
                    view.evaluateJavascript(script + stop) { suspendWebView(generation) }
                }
                mainHandler.postDelayed({ suspendWebView(generation) }, 150)
            } else {
                suspendWebView(generation)
            }
        }
    }

    private fun suspendWebView(generation: Int) {
        if (destroyed || !paused || generation != visibilityGeneration || viewSuspended) return
        viewSuspended = true
        view.onPause()
        if (instances.none { !it.paused && !it.destroyed }) view.pauseTimers()
    }

    private fun syncMedia() {
        if (paused || removeMedia != null) return
        removeMedia = WebMediaBridge.observe(view.context) { events ->
            view.post { evaluate("window.__wallforge?.media($events);") }
        }
    }

    fun destroy() {
        if (destroyed) return
        destroyed = true
        visibilityGeneration++
        paused = true
        viewSuspended = true
        mainHandler.removeCallbacksAndMessages(null)
        inputs.reset()
        removeMedia?.invoke()
        removeMedia = null
        gyro.destroy()
        spectrum.destroy()
        network.close()
        if (powerSaveReceiverRegistered) {
            powerSaveReceiverRegistered = false
            runCatching { view.context.applicationContext.unregisterReceiver(powerSaveReceiver) }
        }
        removeStore()
        instances.remove(this)
        runCatching { view.onPause() }
        if (instances.none { !it.paused && !it.destroyed }) runCatching { view.pauseTimers() }
        runCatching { view.stopLoading() }
        runCatching { (view.parent as? android.view.ViewGroup)?.removeView(view) }
        runCatching { view.removeAllViews() }
        runCatching { view.destroy() }
    }

    private companion object {
        val instances = CopyOnWriteArraySet<WebWallpaperRuntime>()
    }
}
