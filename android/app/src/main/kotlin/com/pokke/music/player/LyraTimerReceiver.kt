package com.pokke.music.player

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat

/** Keeps Lyra timers alive when the overlay service process is reclaimed. */
object LyraTimerScheduler {
    private const val ACTION_COMPLETE = "com.pokke.music.lyra.TIMER_COMPLETE"
    private const val REQUEST_CODE = 7391

    fun schedule(context: Context, endAtMillis: Long) {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val pending = completionPendingIntent(context)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, endAtMillis, pending)
        } else {
            alarmManager.set(AlarmManager.RTC_WAKEUP, endAtMillis, pending)
        }
    }

    fun cancel(context: Context) {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        alarmManager.cancel(completionPendingIntent(context))
    }

    private fun completionPendingIntent(context: Context): PendingIntent {
        val intent = Intent(context, LyraTimerReceiver::class.java).setAction(ACTION_COMPLETE)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        return PendingIntent.getBroadcast(context, REQUEST_CODE, intent, flags)
    }

    internal fun restore(context: Context) {
        val prefs = context.getSharedPreferences(LyraDynamicService.PREFS, Context.MODE_PRIVATE)
        val endAt = prefs.getLong("timer_end_at", 0L)
        if (endAt <= 0L) return
        if (endAt > System.currentTimeMillis()) schedule(context, endAt) else complete(context, prefs)
    }

    internal fun complete(context: Context, prefs: android.content.SharedPreferences) {
        val endAt = prefs.getLong("timer_end_at", 0L)
        if (endAt <= 0L) return
        if (endAt > System.currentTimeMillis()) {
            schedule(context, endAt)
            return
        }
        prefs.edit().remove("timer_end_at").apply()
        cancel(context)
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel("lyra_timer_alerts", "Lyra timers", NotificationManager.IMPORTANCE_HIGH))
        }
        manager.notify(7215, NotificationCompat.Builder(context, "lyra_timer_alerts")
            .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            .setContentTitle("Lyra · Temporizador terminado")
            .setContentText("Tu temporizador ha terminado.")
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .build())
    }
}

class LyraTimerReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val prefs = context.getSharedPreferences(LyraDynamicService.PREFS, Context.MODE_PRIVATE)
        when (intent?.action) {
            Intent.ACTION_BOOT_COMPLETED -> {
                LyraTimerScheduler.restore(context)
                PlayerController.restoreSleepTimer(context.applicationContext)
            }
            "com.pokke.music.lyra.TIMER_COMPLETE" -> LyraTimerScheduler.complete(context, prefs)
            "com.pokke.music.player.SLEEP_TIMER_COMPLETE" -> {
                val sleepPrefs = context.getSharedPreferences("nali_player_sleep_timer", Context.MODE_PRIVATE)
                sleepPrefs.edit().remove("end_at").apply()
                PlayerController.pauseWhenConnected(context.applicationContext)
            }
        }
    }
}
