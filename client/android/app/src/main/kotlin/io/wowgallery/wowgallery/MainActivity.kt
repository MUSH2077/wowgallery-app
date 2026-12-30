package io.wowgallery.wowgallery

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.net.ConnectivityManager
import android.os.Build
import android.os.CancellationSignal
import android.os.StatFs
import android.view.KeyEvent
import android.view.WindowManager
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.webkit.ProxyConfig
import androidx.webkit.ProxyController
import androidx.webkit.WebViewFeature
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.BinaryMessenger
import io.wowgallery.wowgallery.wallpaper.WallpaperChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.lang.ref.WeakReference
import java.util.WeakHashMap

class MainActivity : FlutterActivity() {
    private var videoPlayback: VideoPlaybackChannel? = null
    private var wallpaper: WallpaperChannel? = null
    private var pictureInPicture: VideoPictureInPicture? = null
    private val mediaWriter by lazy { MediaSaveWriter(this) }
    private val boundedOutput by lazy { BoundedVideoOutputChannel(applicationContext) }
    override fun onStop() {
        if (!ListeningService.listening && (Build.VERSION.SDK_INT < 26 || !isInPictureInPictureMode)) videoPlayback?.pause()
        super.onStop()
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (wallpaper?.isPreviewing != true) pictureInPicture?.onUserLeaveHint()
    }

    override fun onPictureInPictureModeChanged(active: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(active, newConfig)
        pictureInPicture?.onModeChanged(active)
    }
    private val sourcePlatform by lazy { SourcePlatformChannel(this) }
    private var pendingExport: Pair<String, MethodChannel.Result>? = null
    private var pendingImport: MethodChannel.Result? = null
    private var pendingPrivacyAuth: MethodChannel.Result? = null
    private var viewerChannel: MethodChannel? = null
    private var viewerVolumeKeyPaging: Boolean = false

    override fun onPause() {
        viewerVolumeKeyPaging = false
        super.onPause()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (viewerVolumeKeyPaging &&
            (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP ||
                event.keyCode == KeyEvent.KEYCODE_VOLUME_DOWN)
        ) {
            if (event.action == KeyEvent.ACTION_DOWN) {
                val direction =
                    if (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP) "up" else "down"
                viewerChannel?.invokeMethod("volumeKey", direction)
            }
            return true
        }
        return super.dispatchKeyEvent(event)
    }

    private var retainedOnDetach = false
    private var ownsReattachedEngine = false
    private var resumedPlayback: VideoPlaybackChannel? = null

    override fun provideFlutterEngine(context: Context): FlutterEngine? {
        val retained = detachedPlayback ?: return super.provideFlutterEngine(context)
        detachedPlayback = null
        ownsReattachedEngine = true
        resumedPlayback = retained.second
        return retained.first
    }

    // A cached engine supplied by another owner retains its original lifetime.
    // Only a player we detached ourselves transfers ownership to a new window.
    override fun shouldDestroyEngineWithHost(): Boolean =
        !retainedOnDetach && (ownsReattachedEngine || super.shouldDestroyEngineWithHost())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        CreatorUpdates.attach(this, flutterEngine)
        wallpaper = WallpaperChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        activityBindings[flutterEngine.dartExecutor.binaryMessenger] = WeakReference(this)
        if (!flutterEngine.plugins.has(VideoResourcePlugin::class.java)) {
            flutterEngine.plugins.add(VideoResourcePlugin())
        }
        videoPlayback = resumedPlayback?.also { it.attach(this) }
            ?: VideoPlaybackChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        resumedPlayback = null
        ListeningService.onIntent(intent)
        pictureInPicture = VideoPictureInPicture(this, flutterEngine.dartExecutor.binaryMessenger)
        val viewer = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "io.wowgallery.wowgallery/viewer",
        )
        viewerChannel = viewer
        viewer.setMethodCallHandler { call, result ->
            when {
                call.method == "fullscreen" && call.arguments is Boolean -> {
                    val controller = WindowCompat.getInsetsController(window, window.decorView)
                    controller.systemBarsBehavior =
                        WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                    if (call.arguments == true) controller.hide(WindowInsetsCompat.Type.systemBars())
                    else controller.show(WindowInsetsCompat.Type.systemBars())
                    result.success(null)
                }
                call.method == "keepScreenOn" && call.arguments is Boolean -> {
                    if (call.arguments == true) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    result.success(null)
                }
                call.method == "volumeKeyPaging" && call.arguments is Boolean -> {
                    viewerVolumeKeyPaging = call.arguments == true
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "io.wowgallery.wowgallery/privacy",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setSecureScreen" -> {
                    val enabled = call.arguments == true
                    if (enabled) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(null)
                }
                "canAuthenticate" -> result.success(canAuthenticateDevice())
                "authenticate" -> {
                    val args = call.arguments as? Map<*, *>
                    val title = args?.get("title") as? String ?: "Verify identity"
                    val subtitle = args?.get("subtitle") as? String ?: ""
                    authenticateDevice(title, subtitle, result)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "io.wowgallery.wowgallery/source_platform").setMethodCallHandler(sourcePlatform::handle)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "io.wowgallery.wowgallery/host_updates").setMethodCallHandler(sourcePlatform.hostUpdates::handle)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "io.wowgallery.wowgallery/network",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getActiveHttpProxy" -> readActiveHttpProxy(this, result)
                "setWebViewProxy" -> applyWebViewProxy(call.arguments as? Map<*, *>, result)
                "isUnmeteredNetwork" -> result.success(isUnmeteredNetwork())
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "io.wowgallery.wowgallery/local_storage",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getHostProcessIdentity" -> {
                    if (call.arguments != null) result.error("invalid_request", "Process identity accepts no arguments", null)
                    else result.success(HostNativeProcessIdentity.read(null))
                }
                "executeVideoSaveProbe" -> VideoSaveProbeChannel.execute(call.arguments, result)
                "saveMedia" -> mediaWriter.save(call.arguments as? Map<*, *>, result)
                "allocateBoundedVideoOutput", "discoverBoundedVideoOutput", "queryBoundedVideoOutput",
                "armBoundedVideoOutput", "revokeBoundedVideoOutput", "closeBoundedVideoOutput" ->
                    boundedOutput.handle(call.method, call.arguments as? Map<*, *>, result)
                "videoPublicationRoot", "prepareVideoPublication", "readVideoPublication", "readExactVideoPublication", "publishVideoPublication",
                "ackVideoPublication", "cancelVideoPublication", "cancelExactVideoPublication" -> mediaWriter.videoPublication(call.method, call.arguments as? Map<*, *>, result)
                "videoSaveStorage" -> {
                    if (call.arguments != null) result.error("invalid_request", "Storage query accepts no arguments", null)
                    else readVideoSaveStorage(result)
                }
                "cancelMediaSave" -> { mediaWriter.cancel(call.argument<String>("id") ?: ""); result.success(null) }
                "finishMediaSave" -> { mediaWriter.finish(call.argument<String>("id") ?: ""); result.success(null) }
                "startDownloadForeground" -> {
                    val count = call.argument<Int>("count") ?: 1
                    DownloadForegroundService.start(this, count)
                    result.success(null)
                }
                "stopDownloadForeground" -> {
                    DownloadForegroundService.stop(this)
                    result.success(null)
                }
                "exportSettings" -> {
                    if (pendingExport != null) {
                        result.error("export_busy", "An export is already open", null)
                    } else {
                        val json = call.argument<String>("json") ?: "{}"
                        val name = call.argument<String>("name") ?: "wowgallery-settings.json"
                        pendingExport = json to result
                        startActivityForResult(
                            Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "application/json"
                                putExtra(Intent.EXTRA_TITLE, name)
                            },
                            REQUEST_EXPORT,
                        )
                    }
                }
                "importSettings", "importLocalPlugins" -> {
                    if (pendingImport != null) {
                        result.error("import_busy", "An import is already open", null)
                    } else {
                        pendingImport = result
                        startActivityForResult(
                            Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "application/json"
                                putExtra(
                                    Intent.EXTRA_MIME_TYPES,
                                    arrayOf("application/json", "text/json", "text/plain"),
                                )
                            },
                            if (call.method == "importLocalPlugins") REQUEST_LOCAL_PLUGINS else REQUEST_IMPORT,
                        )
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "io.wowgallery.wowgallery/theme",
        ).setMethodCallHandler { call, result ->
            if (call.method != "getDynamicAccent") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val resourceId = resources.getIdentifier("system_accent1_500", "color", "android")
            if (resourceId == 0) {
                result.success(null)
            } else {
                val color = resources.getColor(resourceId, theme)
                result.success(color.toLong() and 0xffffffffL)
            }
        }
    }

    /** Staging volume only. No path input, file listing or saving permission. */
    private fun readVideoSaveStorage(result: MethodChannel.Result) {
        try {
            val stats = StatFs(filesDir.absolutePath)
            val available = stats.availableBytes
            val total = stats.totalBytes
            if (available < 0L || total <= 0L || available > total || total > 9007199254740991L) {
                result.error("storage_unavailable", "Application storage capacity is unavailable", null)
            } else {
                result.success(mapOf("availableBytes" to available, "totalBytes" to total))
            }
        } catch (_: IllegalArgumentException) {
            result.error("storage_unavailable", "Application storage capacity is unavailable", null)
        } catch (_: SecurityException) {
            result.error("storage_unavailable", "Application storage capacity is unavailable", null)
        }
    }

    private fun applyWebViewProxy(arguments: Map<*, *>?, result: MethodChannel.Result) {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE)) {
            result.error("proxy_unsupported", "WebView proxy override is unavailable", null)
            return
        }
        val controller = ProxyController.getInstance()
        val executor = mainExecutor
        when (arguments?.get("mode") as? String ?: "system") {
            "system" -> controller.clearProxyOverride(executor) { result.success(null) }
            "direct" -> {
                val config = ProxyConfig.Builder().addDirect().build()
                controller.setProxyOverride(config, executor) { result.success(null) }
            }
            "manual" -> {
                val host = arguments?.get("host") as? String
                val port = (arguments?.get("port") as? Number)?.toInt() ?: 0
                if (host.isNullOrBlank() || port !in 1..65535) {
                    result.error("invalid_proxy", "Manual proxy host or port is invalid", null)
                    return
                }
                val builder = ProxyConfig.Builder().addProxyRule("$host:$port")
                @Suppress("UNCHECKED_CAST")
                val exclusions = arguments["exclusionList"] as? List<String> ?: emptyList()
                exclusions.filter { it.isNotBlank() }.forEach(builder::addBypassRule)
                controller.setProxyOverride(builder.build(), executor) { result.success(null) }
            }
            else -> result.error("invalid_proxy", "Unknown proxy mode", null)
        }
    }

    private fun isUnmeteredNetwork(): Boolean {
        val manager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val network = manager.activeNetwork ?: return false
        return manager.getNetworkCapabilities(network)?.hasCapability(
            android.net.NetworkCapabilities.NET_CAPABILITY_NOT_METERED,
        ) == true
    }

    @Deprecated("Required for the Android document picker callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (wallpaper?.onActivityResult(requestCode, resultCode, data) == true) return
        if (sourcePlatform.onActivityResult(requestCode, resultCode, data)) return
        if (requestCode == REQUEST_EXPORT) {
            val pending = pendingExport
            pendingExport = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null || pending == null) {
                pending?.second?.success(false)
                return
            }
            try {
                contentResolver.openOutputStream(uri, "w")!!.bufferedWriter().use {
                    it.write(pending.first)
                }
                pending.second.success(true)
            } catch (error: Exception) {
                pending.second.error("export_failed", "Cannot export local settings", null)
            }
        } else if (requestCode == REQUEST_IMPORT || requestCode == REQUEST_LOCAL_PLUGINS) {
            val result = pendingImport
            pendingImport = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null || result == null) {
                result?.success(null)
                return
            }
            if (requestCode == REQUEST_LOCAL_PLUGINS) {
                // Bound untrusted documents while reading, before crossing the platform channel.
                Thread {
                    val contents = runCatching {
                        contentResolver.openInputStream(uri)!!.use { input ->
                            val output = ByteArrayOutputStream()
                            val buffer = ByteArray(16384)
                            while (true) {
                                val count = input.read(buffer)
                                if (count < 0) break
                                require(count > 0 && output.size() + count <= 8 * 1024 * 1024)
                                output.write(buffer, 0, count)
                            }
                            output.toString("UTF-8")
                        }
                    }
                    runOnUiThread {
                        contents.fold(
                            onSuccess = { result.success(it) },
                            onFailure = { result.error("plugin_file", "Cannot read local plugin file", null) },
                        )
                    }
                }.start()
                return
            }
            try {
                val text = contentResolver.openInputStream(uri)!!.bufferedReader().use { it.readText() }
                result.success(text)
            } catch (error: Exception) {
                result.error("import_failed", "Cannot read local settings", null)
            }
        } else if (requestCode == REQUEST_PRIVACY_AUTH) {
            val result = pendingPrivacyAuth
            pendingPrivacyAuth = null
            result?.success(resultCode == Activity.RESULT_OK)
        }
    }

    private fun canAuthenticateDevice(): Boolean {
        val keyguard = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        return keyguard?.isDeviceSecure == true
    }

    @Suppress("DEPRECATION")
    private fun authenticateDevice(title: String, subtitle: String, result: MethodChannel.Result) {
        if (!canAuthenticateDevice()) {
            result.success(false)
            return
        }
        if (pendingPrivacyAuth != null) {
            result.success(false)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                val builder = BiometricPrompt.Builder(this)
                    .setTitle(title)
                if (subtitle.isNotBlank()) {
                    builder.setSubtitle(subtitle)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    builder.setAllowedAuthenticators(
                        BiometricManager.Authenticators.BIOMETRIC_STRONG or
                            BiometricManager.Authenticators.BIOMETRIC_WEAK or
                            BiometricManager.Authenticators.DEVICE_CREDENTIAL,
                    )
                } else {
                    builder.setDeviceCredentialAllowed(true)
                }
                var finished = false
                fun finish(ok: Boolean) {
                    if (finished) return
                    finished = true
                    runOnUiThread { result.success(ok) }
                }
                builder.build().authenticate(
                    CancellationSignal(),
                    mainExecutor,
                    object : BiometricPrompt.AuthenticationCallback() {
                        override fun onAuthenticationSucceeded(
                            authResult: BiometricPrompt.AuthenticationResult?,
                        ) = finish(true)

                        override fun onAuthenticationError(
                            errorCode: Int,
                            errString: CharSequence?,
                        ) = finish(false)
                    },
                )
                return
            } catch (_: Exception) {
                // Fall back to KeyguardManager below.
            }
        }
        val keyguard = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        val intent = keyguard?.createConfirmDeviceCredentialIntent(
            title,
            subtitle.ifBlank { null },
        )
        if (intent == null) {
            result.success(false)
            return
        }
        pendingPrivacyAuth = result
        startActivityForResult(intent, REQUEST_PRIVACY_AUTH)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        CreatorUpdates.onIntent(intent)
        ListeningService.onIntent(intent)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        CreatorUpdates.permissionResult(this, requestCode)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        CreatorUpdates.detach(this)
        viewerVolumeKeyPaging = false
        viewerChannel = null
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val owned = activityBindings[messenger]?.get() === this
        if (owned) {
            for (name in listOf("viewer", "privacy", "source_platform", "network", "local_storage", "theme")) {
                MethodChannel(messenger, "io.wowgallery.wowgallery/$name").setMethodCallHandler(null)
            }
            activityBindings.remove(messenger)
        }
        val playback = videoPlayback
        if (owned && !isFinishing && shouldDestroyEngineWithHost() &&
            playback != null && playback.ownsSession()) {
            // FlutterActivity consults shouldDestroyEngineWithHost after cleanup.
            // Keep Dart authorization, native transport and the focus owner together.
            playback.detach()
            detachedPlayback = flutterEngine to playback
            retainedOnDetach = true
        } else {
            playback?.close(clearHandler = owned)
        }
        videoPlayback = null
        wallpaper?.close(clearHandler = owned)
        wallpaper = null
        pictureInPicture?.close(clearHandler = owned)
        pictureInPicture = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        super.onDestroy()
        mediaWriter.close()
        wallpaper?.close(clearHandler = false)
        wallpaper = null
        videoPlayback?.close(clearHandler = false)
        videoPlayback = null
        pictureInPicture?.close(clearHandler = false)
        pictureInPicture = null
        sourcePlatform.close()
    }

    companion object {
        private var detachedPlayback: Pair<FlutterEngine, VideoPlaybackChannel>? = null
        fun releaseDetachedPlayback() {
            val (engine, playback) = detachedPlayback ?: return
            if (playback.ownsSession()) return
            detachedPlayback = null
            playback.close()
            engine.destroy()
        }
        private val activityBindings = WeakHashMap<BinaryMessenger, WeakReference<MainActivity>>()
        private const val REQUEST_EXPORT = 4101
        private const val REQUEST_IMPORT = 4102
        private const val REQUEST_LOCAL_PLUGINS = 4198
        private const val REQUEST_PRIVACY_AUTH = 4103
    }
}

internal fun readActiveHttpProxy(context: Context, result: MethodChannel.Result) {
    try {
        val connectivityManager =
            context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val network = connectivityManager.activeNetwork
        val proxy = network?.let { connectivityManager.getLinkProperties(it)?.httpProxy }
        val host = proxy?.host
        val port = proxy?.port ?: 0
        if (host.isNullOrBlank() || port <= 0) {
            result.success(null)
        } else {
            result.success(
                mapOf(
                    "host" to host,
                    "port" to port,
                    "exclusionList" to proxy.exclusionList.toList(),
                ),
            )
        }
    } catch (error: SecurityException) {
        result.error("proxy_unavailable", "Cannot read active network proxy", null)
    }
}
