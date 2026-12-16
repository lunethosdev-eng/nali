package com.pokke.music.player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.app.NotificationCompat
import kotlin.math.roundToInt

/** User-invoked, independently draggable player window. Playback remains owned by BitChord. */
class NaliFloatingPlayerService : Service() {
    private lateinit var wm: WindowManager
    private var root: LinearLayout? = null
    private var title: TextView? = null
    private var artist: TextView? = null
    private var play: ImageButton? = null
    private var params: WindowManager.LayoutParams? = null
    private val handler = Handler(Looper.getMainLooper())
    private val refresh = object : Runnable {
        override fun run() {
            val song = PlayerController.currentSong.value
            title?.text = song?.title ?: "Nali Player"
            artist?.text = song?.artist ?: "Sin reproducción"
            play?.setImageResource(if (PlayerController.isPlaying.value) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play)
            if (root != null) handler.postDelayed(this, 500L)
        }
    }

    override fun onCreate() {
        super.onCreate()
        wm = getSystemService(WINDOW_SERVICE) as WindowManager
        createChannel()
        startForeground(NOTIFICATION_ID, notification())
        PlayerController.init(applicationContext)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_HIDE -> { removeWindow(); stopForeground(STOP_FOREGROUND_REMOVE); stopSelf(); return START_NOT_STICKY }
            else -> showWindow()
        }
        return START_STICKY
    }

    private fun showWindow() {
        if (!Settings.canDrawOverlays(this)) { stopSelf(); return }
        if (root != null) return
        val density = resources.displayMetrics.density
        fun dp(v: Int) = (v * density).roundToInt()
        val panel = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(12), dp(8), dp(8), dp(8))
            background = GradientDrawable().apply {
                setColor(Color.argb(238, 25, 25, 31))
                cornerRadius = dp(24).toFloat()
                setStroke(dp(1), Color.argb(70, 255, 255, 255))
            }
            elevation = dp(12).toFloat()
        }
        val info = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_VERTICAL }
        title = TextView(this).apply { text = "Nali Player"; setTextColor(Color.WHITE); textSize = 13f; maxLines = 1 }
        artist = TextView(this).apply { text = "Sin reproducción"; setTextColor(0xFFBDBDC7.toInt()); textSize = 11f; maxLines = 1 }
        info.addView(title)
        info.addView(artist)
        panel.addView(info, LinearLayout.LayoutParams(0, dp(44), 1f))
        fun button(icon: Int, description: String, action: () -> Unit): ImageButton = ImageButton(this).apply {
            setImageResource(icon); contentDescription = description
            setColorFilter(Color.WHITE); background = null
            setOnClickListener { action() }
            layoutParams = LinearLayout.LayoutParams(dp(40), dp(44))
        }
        panel.addView(button(android.R.drawable.ic_media_previous, "Anterior") { PlayerController.playPrevious() })
        play = button(android.R.drawable.ic_media_play, "Reproducir o pausar") { PlayerController.togglePlayPause() }
        panel.addView(play)
        panel.addView(button(android.R.drawable.ic_media_next, "Siguiente") { PlayerController.playNext() })
        panel.addView(button(android.R.drawable.ic_menu_close_clear_cancel, "Cerrar ventana") { hide() })

        val windowWidth = dp((resources.configuration.screenWidthDp - 20).coerceIn(260, 340))
        val lp = WindowManager.LayoutParams(
            windowWidth, dp(68), WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = dp(12); y = dp(180)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
        var downX = 0f; var downY = 0f; var startX = 0; var startY = 0
        info.setOnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> { downX = event.rawX; downY = event.rawY; startX = lp.x; startY = lp.y; true }
                MotionEvent.ACTION_MOVE -> {
                    lp.x = (startX + event.rawX - downX).roundToInt().coerceIn(0, (resources.displayMetrics.widthPixels - lp.width).coerceAtLeast(0))
                    lp.y = (startY + event.rawY - downY).roundToInt().coerceIn(0, (resources.displayMetrics.heightPixels - lp.height).coerceAtLeast(0))
                    runCatching { wm.updateViewLayout(panel, lp) }; true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> true
                else -> false
            }
        }
        try {
            wm.addView(panel, lp)
            root = panel
            params = lp
            handler.removeCallbacks(refresh)
            handler.post(refresh)
        } catch (_: Throwable) {
            root = null; params = null
            stopForeground(STOP_FOREGROUND_REMOVE); stopSelf()
        }
    }

    private fun hide() {
        removeWindow()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun removeWindow() {
        handler.removeCallbacks(refresh)
        root?.let { runCatching { wm.removeView(it) } }
        root = null; params = null; title = null; artist = null; play = null
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            val channel = NotificationChannel(CHANNEL, "Reproductor flotante Nali", NotificationManager.IMPORTANCE_LOW)
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }

    private fun notification(): Notification {
        val open = packageManager.getLaunchIntentForPackage(packageName)
        val pending = open?.let { PendingIntent.getActivity(this, 71, it, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE) }
        return NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle("Nali · Reproductor flotante")
            .setContentText("La ventana flotante está activa")
            .setContentIntent(pending).setOngoing(true).setPriority(NotificationCompat.PRIORITY_LOW).build()
    }

    override fun onDestroy() { removeWindow(); super.onDestroy() }
    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        const val ACTION_SHOW = "com.pokke.music.player.FLOATING_SHOW"
        const val ACTION_HIDE = "com.pokke.music.player.FLOATING_HIDE"
        private const val CHANNEL = "nali_floating_player"
        private const val NOTIFICATION_ID = 7314
        fun show(context: Context) {
            val intent = Intent(context, NaliFloatingPlayerService::class.java).setAction(ACTION_SHOW)
            if (Build.VERSION.SDK_INT >= 26) androidx.core.content.ContextCompat.startForegroundService(context, intent) else context.startService(intent)
        }
        fun hide(context: Context) { context.startService(Intent(context, NaliFloatingPlayerService::class.java).setAction(ACTION_HIDE)) }
    }
}
