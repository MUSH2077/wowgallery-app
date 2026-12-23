package io.wowgallery.wowgallery

import android.app.Application
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.UserManager
import androidx.core.content.ContextCompat
import androidx.work.Configuration

/** WorkManager's default startup provider can run before credential storage is ready.
 * Keep its default configuration, but let the first unlocked caller initialize it. */
class WowGalleryApplication : Application(), Configuration.Provider {
    override val workManagerConfiguration: Configuration
        get() = Configuration.Builder().build()
}

/** The platform channel and the unlock broadcast both run on the main thread.
 * Keep only the latest setting (including cancellation), never an Activity. */
internal class WorkStartup(
    private val unlocked: () -> Boolean,
    private val listen: (notify: () -> Unit) -> (() -> Unit),
    private val applyHours: (Int) -> Unit,
) {
    private var pending: Int? = null
    private var unregister: (() -> Unit)? = null

    fun request(hours: Int) {
        pending = hours
        if (!unlocked() && unregister == null) {
            unregister = listen(::drain)
        }
        // Unlock may have occurred between the first check and registration.
        drain()
    }

    private fun drain() {
        val hours = pending ?: return
        if (!unlocked()) return
        pending = null
        unregister?.invoke()
        unregister = null
        applyHours(hours)
    }
}

internal fun Context.creatorWorkStartup(applyHours: (Int) -> Unit) = WorkStartup(
    unlocked = { getSystemService(UserManager::class.java).isUserUnlocked },
    listen = { notify ->
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action == Intent.ACTION_USER_UNLOCKED) notify()
            }
        }
        ContextCompat.registerReceiver(
            this, receiver, IntentFilter(Intent.ACTION_USER_UNLOCKED),
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        val stop: () -> Unit = { unregisterReceiver(receiver) }
        stop
    },
    applyHours = applyHours,
)
