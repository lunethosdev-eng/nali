package com.pokke.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat

/**
 * Keeps an accepted WebRTC call's process alive while Nali is backgrounded.
 * It does not capture media itself; flutter_webrtc owns the active tracks.
 */
class PrivateCallForegroundService : Service() {
    companion object {
        const val ACTION_START = "com.pokke.app.PRIVATE_CALL_START"
        const val ACTION_STOP = "com.pokke.app.PRIVATE_CALL_STOP"
        const val EXTRA_VIDEO = "video"
        private const val CHANNEL_ID = "nali_active_call"
        private const val NOTIFICATION_ID = 42017
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopForeground(true)
            stopSelf()
            return START_NOT_STICKY
        }

        val video = intent?.getBooleanExtra(EXTRA_VIDEO, false) == true
        createChannel()
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)?.apply {
            setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val contentIntent = launchIntent?.let {
            PendingIntent.getActivity(
                this, NOTIFICATION_ID, it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }
        val notification: Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(applicationInfo.icon)
            .setContentIntent(contentIntent)
            .setContentTitle(if (video) "Videollamada en curso" else "Llamada en curso")
            .setContentText("Nali mantiene la llamada activa. Toca para volver.")
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            var type = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            if (video) type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
            startForeground(NOTIFICATION_ID, notification, type)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        return START_NOT_STICKY
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(CHANNEL_ID) == null) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "Llamada activa",
                    NotificationManager.IMPORTANCE_LOW
                ).apply { description = "Mantiene activa una llamada de Nali en segundo plano" }
            )
        }
    }
}
