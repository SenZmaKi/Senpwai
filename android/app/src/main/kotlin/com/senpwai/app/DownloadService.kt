package com.senpwai.app

import android.app.ForegroundServiceStartNotAllowedException
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodChannel

/**
 * Keeps the process alive while downloads run. It holds no Dart: the engine
 * tells it what to show and gets the notification's button presses back.
 */
class DownloadService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action
        if (action != null && action in BUTTON_ACTIONS) {
            SenpwaiEngine.get(this)
            SenpwaiEngine.send("notificationAction", action)
            return START_STICKY
        }
        try {
            ensureChannel(this)
            ServiceCompat.startForeground(
                this,
                NOTIFICATION_ID,
                build(this),
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
        } catch (error: Exception) {
            Log.w(TAG, "Could not enter the foreground", error)
            settleStarts(error)
            stopSelf()
            return START_NOT_STICKY
        }
        running = true
        settleStarts(null)
        acquireLocks()
        // A sticky restart after process death brings the engine back so it
        // resumes the saved queue.
        SenpwaiEngine.get(this)
        return START_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        Log.w(TAG, "Reached the dataSync time limit")
        SenpwaiEngine.send("downloadServiceTimeout")
        stopSelf()
    }

    override fun onDestroy() {
        running = false
        wakeLock?.takeIf { it.isHeld }?.release()
        wifiLock?.takeIf { it.isHeld }?.release()
        SenpwaiEngine.send("downloadServiceStopped")
        super.onDestroy()
    }

    private fun acquireLocks() {
        if (wakeLock?.isHeld != true) {
            wakeLock = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Senpwai:Downloads")
                .apply {
                    setReferenceCounted(false)
                    acquire()
                }
        }
        if (wifiLock?.isHeld != true) {
            @Suppress("DEPRECATION")
            wifiLock = applicationContext.getSystemService(WifiManager::class.java)
                .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "Senpwai:Downloads")
                .apply {
                    setReferenceCounted(false)
                    acquire()
                }
        }
    }

    companion object {
        private const val TAG = "SenpwaiDownloads"
        private const val CHANNEL_ID = "senpwai_download_service"
        private const val NOTIFICATION_ID = 2601
        private val BUTTON_ACTIONS = setOf("download.pause", "download.resume", "download.cancel")

        var running = false
            private set

        private val preparing: Map<*, *> = mapOf(
            "title" to "Senpwai downloads",
            "text" to "Preparing downloads...",
            "progress" to mapOf("indeterminate" to true),
        )
        private var content = preparing

        // Answered once the service is in the foreground, which can still
        // fail after Android accepted the start request.
        private val pendingStarts = mutableListOf<MethodChannel.Result>()

        fun start(context: Context, result: MethodChannel.Result) {
            content = preparing
            try {
                ContextCompat.startForegroundService(context, Intent(context, DownloadService::class.java))
                pendingStarts += result
            } catch (error: Exception) {
                fail(result, error)
            }
        }

        private fun settleStarts(error: Exception?) {
            val waiting = pendingStarts.toList()
            pendingStarts.clear()
            for (result in waiting) {
                if (error == null) result.success(null) else fail(result, error)
            }
        }

        private fun fail(result: MethodChannel.Result, error: Exception) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                error is ForegroundServiceStartNotAllowedException
            ) {
                result.error("notAllowed", error.message, null)
            } else {
                result.error("failed", error.toString(), null)
            }
        }

        fun update(context: Context, next: Map<*, *>) {
            content = next
            if (!running) return
            try {
                NotificationManagerCompat.from(context).notify(NOTIFICATION_ID, build(context))
            } catch (error: SecurityException) {
                Log.w(TAG, "Notification permission is missing", error)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, DownloadService::class.java))
        }

        private fun ensureChannel(context: Context) {
            context.getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Download progress", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Ongoing Senpwai download progress."
                    setShowBadge(false)
                    enableVibration(false)
                    setSound(null, null)
                },
            )
        }

        private fun build(context: Context) = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(content["title"] as? String)
            .setContentText(content["text"] as? String)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setContentIntent(
                PendingIntent.getActivity(
                    context,
                    0,
                    Intent(context, MainActivity::class.java)
                        .putExtra(MainActivity.EXTRA_OPEN_DOWNLOADS, true)
                        .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                ),
            )
            .apply {
                (content["progress"] as? Map<*, *>)?.let { progress ->
                    setProgress(
                        (progress["max"] as? Number)?.toInt() ?: 0,
                        (progress["value"] as? Number)?.toInt() ?: 0,
                        progress["indeterminate"] == true,
                    )
                }
                (content["buttons"] as? List<*>)?.forEach { button ->
                    val map = button as? Map<*, *> ?: return@forEach
                    val id = map["id"] as? String ?: return@forEach
                    addAction(0, map["text"] as? String, buttonIntent(context, id))
                }
            }
            .build()

        private fun buttonIntent(context: Context, action: String) = PendingIntent.getService(
            context,
            action.hashCode(),
            Intent(context, DownloadService::class.java).setAction(action),
            PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
