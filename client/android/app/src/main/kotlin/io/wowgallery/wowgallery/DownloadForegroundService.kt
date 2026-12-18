package io.wowgallery.wowgallery

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

class DownloadForegroundService : Service() {
    override fun onDestroy() { activeCount = 0; super.onDestroy() }
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, HostNativeStrings.text("WowGallery 下载", "WowGallery downloads"), NotificationManager.IMPORTANCE_LOW),
        )
        val count = intent?.getIntExtra("count", 1) ?: 1
        activeCount = count
        val notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(HostNativeStrings.text("WowGallery 正在下载", "WowGallery is downloading"))
            .setContentText(HostNativeStrings.text("${HostNativeStrings.number(count)} 个任务正在处理", "${HostNativeStrings.number(count)} tasks in progress"))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setProgress(0, 0, true)
            .build()
        startForeground(NOTIFICATION_ID, notification)
        return START_NOT_STICKY
    }

    companion object {
        private const val CHANNEL_ID = "wowgallery_downloads"
        private const val NOTIFICATION_ID = 2401
        private var activeCount = 0
        fun refresh(context: Context) { if (activeCount > 0) start(context, activeCount) }

        fun start(context: Context, count: Int) {
            val intent = Intent(context, DownloadForegroundService::class.java)
                .putExtra("count", count)
            ContextCompat.startForegroundService(context, intent)
        }

        fun stop(context: Context) {
            activeCount = 0
            context.stopService(Intent(context, DownloadForegroundService::class.java))
        }
    }
}
