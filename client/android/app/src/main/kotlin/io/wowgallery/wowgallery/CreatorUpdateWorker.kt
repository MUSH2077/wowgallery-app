package io.wowgallery.wowgallery

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.UserManager
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.work.*
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.sync.withLock

class CreatorUpdateWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result = withContext(Dispatchers.Main.immediate) {
        val context = applicationContext
        if (!context.getSystemService(UserManager::class.java).isUserUnlocked) return@withContext Result.retry()
        if (context.packageName == "io.wowgallery.wowgallery.qa" && inputData.getBoolean("probe", false)) {
            return@withContext if (CreatorUpdates.run(context, probe = true)) Result.success() else Result.failure()
        }
        if (!CreatorUpdates.allowed(context)) return@withContext Result.success()
        try {
            val batch = inputData.getLong("batch", System.currentTimeMillis())
            val more = CreatorUpdates.run(context, batch = batch)
            if (more) CreatorUpdates.continueBatch(context, inputData.getInt("page", 0), batch)
            Result.success()
        } catch (cancel: CancellationException) {
            throw cancel
        } catch (_: Exception) {
            if (runAttemptCount < 2) Result.retry() else Result.success()
        }
    }
}

/** All engine ownership changes happen on the main thread, including cancellation.
 * A foreground registry must not read credentials until a cold worker has drained. */
object CreatorUpdates {
    private const val channel = "io.wowgallery.wowgallery/creator_updates"
    private const val work = "creator-updates-v1"
    private const val followUp = "creator-updates-continuation"
    private const val alerts = "wowgallery_creator_updates"
    private const val notificationId = 2402
    private const val permissionCode = 7214
    private const val openAction = "io.wowgallery.wowgallery.OPEN_CREATOR_UPDATES"
    private val mutex = Mutex()
    private var ui: MethodChannel? = null
    private var owner: WeakReference<MainActivity>? = null
    private var cold: MethodChannel? = null
    private var pendingOpen = false
    private var permission: MethodChannel.Result? = null
    private var startup: WorkStartup? = null
    private val waiting = mutableListOf<MethodChannel.Result>()

    fun attach(activity: MainActivity, engine: FlutterEngine) {
        owner = WeakReference(activity)
        val bridge = MethodChannel(engine.dartExecutor.binaryMessenger, channel)
        ui = bridge
        cold?.invokeMethod("cancel", null)
        bridge.setMethodCallHandler { call, result ->
            when (call.method) {
                "probe" -> {
                    if (activity.packageName != "io.wowgallery.wowgallery.qa") {
                        result.notImplemented()
                    } else {
                        if (!activity.getSystemService(UserManager::class.java).isUserUnlocked) {
                            return@setMethodCallHandler result.success(false)
                        }
                        // Only the isolated smoke entry point defines the synthetic callback.
                        val request = OneTimeWorkRequestBuilder<CreatorUpdateWorker>()
                            .setInputData(workDataOf("probe" to true)).build()
                        val manager = WorkManager.getInstance(activity)
                        manager.enqueue(request)
                        CoroutineScope(Dispatchers.Main).launch {
                            val ended = withTimeoutOrNull(60000) {
                                manager.getWorkInfoByIdFlow(request.id).first { it?.state?.isFinished == true }
                            }
                            result.success(ended?.state == WorkInfo.State.SUCCEEDED)
                        }
                    }
                }
                "join" -> if (cold != null) waiting.add(result) else result.success(null)
                "consumeOpen" -> {
                    val open = pendingOpen
                    pendingOpen = false
                    result.success(open)
                }
                "request" -> {
                    ensureChannel(activity)
                    if (Build.VERSION.SDK_INT >= 33 && activity.checkSelfPermission(
                            Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                        if (permission != null) return@setMethodCallHandler result.success(false)
                        permission = result
                        activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), permissionCode)
                    } else result.success(allowed(activity))
                }
                "settings" -> {
                    ensureChannel(activity)
                    val intent = if (Build.VERSION.SDK_INT >= 26) {
                        Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                            .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, activity.packageName)
                    } else Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        android.net.Uri.parse("package:" + activity.packageName))
                    activity.startActivity(intent)
                    result.success(null)
                }
                "schedule" -> {
                    val app = activity.applicationContext
                    val gate = startup ?: app.creatorWorkStartup { schedule(app, it) }
                        .also { startup = it }
                    gate.request(call.argument<Int>("hours") ?: 0)
                    result.success(null)
                }
                else -> common(activity, call, result)
            }
        }
        onIntent(activity.intent)
    }

    fun onIntent(intent: Intent?) {
        if (intent?.action != openAction) return
        intent.action = null
        pendingOpen = true
        ui?.invokeMethod("open", null)
    }

    fun permissionResult(activity: MainActivity, code: Int) {
        if (code != permissionCode || owner?.get() !== activity) return
        permission?.success(allowed(activity))
        permission = null
    }

    fun detach(activity: MainActivity) {
        if (owner?.get() !== activity) return
        permission?.success(false)
        permission = null
        ui?.setMethodCallHandler(null)
        ui = null
        owner = null
        waiting.clear()
    }

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT >= 26) {
            context.getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(alerts, HostNativeStrings.text("作者更新", "Creator updates"),
                    NotificationManager.IMPORTANCE_DEFAULT))
        }
    }

    fun allowed(context: Context): Boolean {
        if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return false
        return Build.VERSION.SDK_INT < 26 ||
            context.getSystemService(NotificationManager::class.java)
                .getNotificationChannel(alerts)?.importance != NotificationManager.IMPORTANCE_NONE
    }

    private fun common(context: Context, call: io.flutter.plugin.common.MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "allowed" -> result.success(allowed(context))
            "wifi" -> {
                val cm = context.getSystemService(ConnectivityManager::class.java)
                result.success(cm.getNetworkCapabilities(cm.activeNetwork)
                    ?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true)
            }
            "clear" -> {
                context.getSystemService(NotificationManager::class.java).cancel(notificationId)
                result.success(null)
            }
            "post" -> {
                if (!allowed(context)) return result.success(false)
                ensureChannel(context)
                val title = call.argument<String>("title") ?: return result.success(false)
                val intent = Intent(context, MainActivity::class.java).setAction(openAction)
                val click = PendingIntent.getActivity(context, notificationId, intent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                val privacy = NotificationCompat.Builder(context, alerts)
                    .setSmallIcon(R.drawable.ic_creator_updates).setContentTitle("WowGallery").build()
                val summary = NotificationCompat.Builder(context, alerts)
                    .setSmallIcon(R.drawable.ic_creator_updates).setContentTitle(title)
                    .setContentText(call.argument<String>("text"))
                    .setContentIntent(click).setAutoCancel(true)
                    .setVisibility(NotificationCompat.VISIBILITY_PRIVATE).setPublicVersion(privacy)
                    .setSilent(call.argument<Boolean>("silent") == true)
                    .build()
                try {
                    context.getSystemService(NotificationManager::class.java).notify(notificationId, summary)
                    result.success(true)
                } catch (_: SecurityException) {
                    result.success(false)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun constraints() = Constraints.Builder()
        .setRequiredNetworkType(NetworkType.CONNECTED).setRequiresBatteryNotLow(true).build()

    private fun schedule(context: Context, hours: Int) {
        val manager = WorkManager.getInstance(context)
        if (hours !in setOf(1, 3, 6, 12, 24) || !allowed(context)) {
            manager.cancelUniqueWork(work)
            manager.cancelUniqueWork(followUp)
            return
        }
        val request = PeriodicWorkRequestBuilder<CreatorUpdateWorker>(hours.toLong(), TimeUnit.HOURS)
            .setConstraints(constraints()).setInitialDelay(hours.toLong(), TimeUnit.HOURS).build()
        manager.enqueueUniquePeriodicWork(work, ExistingPeriodicWorkPolicy.UPDATE, request)
    }

    fun continueBatch(context: Context, page: Int, batch: Long) {
        if (page >= 2) return
        val next = OneTimeWorkRequestBuilder<CreatorUpdateWorker>()
            .setConstraints(constraints()).setInitialDelay(15, TimeUnit.MINUTES)
            .setInputData(workDataOf("page" to page + 1, "batch" to batch)).build()
        WorkManager.getInstance(context).enqueueUniqueWork(followUp,
            if (page == 0) ExistingWorkPolicy.KEEP else ExistingWorkPolicy.APPEND_OR_REPLACE, next)
    }

    suspend fun run(context: Context, probe: Boolean = false, batch: Long = 0L): Boolean = mutex.withLock {
        val live = if (probe) null else ui
        val done = CompletableDeferred<Boolean>()
        val ready = CompletableDeferred<Unit>()
        var engine: FlutterEngine? = null
        var active = live
        try {
            if (live == null) {
                val loader = FlutterInjector.instance().flutterLoader()
                loader.startInitialization(context)
                loader.ensureInitializationComplete(context, null)
                val worker = FlutterEngine(context, null, false)
                engine = worker
                worker.plugins.add(io.flutter.plugins.sharedpreferences.SharedPreferencesPlugin())
                worker.plugins.add(com.it_nomads.fluttersecurestorage.FlutterSecureStoragePlugin())
                worker.plugins.add(eu.simonbinder.sqlite3_flutter_libs.Sqlite3FlutterLibsPlugin())
                val messenger = worker.dartExecutor.binaryMessenger
                val compute = SourceComputeClient(context)
                MethodChannel(messenger, "io.wowgallery.wowgallery/source_platform").setMethodCallHandler { call, result ->
                    when (call.method) {
                        "getApplicationId" -> result.success(context.packageName)
                        "computeWasm" -> compute.run(call, result)
                        "cancelComputeWasm" -> { compute.cancel(call.argument<String>("id") ?: ""); result.success(null) }
                        else -> result.notImplemented()
                    }
                }
                MethodChannel(messenger, "io.wowgallery.wowgallery/network").setMethodCallHandler { call, result ->
                    if (call.method == "getActiveHttpProxy") readActiveHttpProxy(context, result)
                    else result.notImplemented()
                }
                active = MethodChannel(messenger, channel)
                cold = active
                active.setMethodCallHandler { call, result ->
                    if (call.method == "ready") {
                        ready.complete(Unit)
                        result.success(null)
                    } else common(context, call, result)
                }
                worker.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint(loader.findAppBundlePath(), if (probe) "creatorUpdateProbe" else "creatorUpdateMain"))
                withTimeout(20000) { ready.await() }
                if (ui != null && !probe) return@withLock false
            }
            active.invokeMethod("check", batch, object : MethodChannel.Result {
                override fun success(result: Any?) { done.complete(result == true) }
                override fun error(code: String, message: String?, details: Any?) {
                    done.completeExceptionally(IllegalStateException(code))
                }
                override fun notImplemented() { done.complete(false) }
            })
            withTimeout(150000) { done.await() }
        } finally {
            if (!done.isCompleted && (live != null || ready.isCompleted)) {
                active?.invokeMethod("cancel", null)
                withContext(NonCancellable) { withTimeoutOrNull(15000) { runCatching { done.await() } } }
            }
            if (engine != null) {
                cold = null
                engine.destroy()
                waiting.forEach { it.success(null) }
                waiting.clear()
            }
        }
    }
}
