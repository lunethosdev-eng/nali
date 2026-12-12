package com.pokke.music.player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.BitmapDrawable
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.IBinder
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.ProgressBar
import android.widget.SeekBar
import android.widget.LinearLayout
import android.widget.ImageView
import coil.load
import androidx.palette.graphics.Palette
import android.widget.TextView
import androidx.dynamicanimation.animation.DynamicAnimation
import androidx.dynamicanimation.animation.SpringAnimation
import androidx.dynamicanimation.animation.SpringForce
import androidx.core.app.NotificationCompat
import com.pokke.app.MainActivity
import com.pokke.music.data.model.Song
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlin.math.abs

/** Floating Lyra surface. Playback remains owned exclusively by BitChord/PlayerController. */
class LyraDynamicService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var wm: WindowManager
    private var root: LinearLayout? = null
    private var backgroundShape: GradientDrawable? = null
    private var title: TextView? = null
    private var artwork: ImageView? = null
    private var loadedCoverUrl: String? = null
    private var subtitle: TextView? = null
    private var play: TextView? = null
    private var expandedControls: LinearLayout? = null
    private var progress: SeekBar? = null
    private var queuePreview: TextView? = null
    private var queueItems: List<Song> = emptyList()
    private var queueVisible = false
    private var params: WindowManager.LayoutParams? = null
    private var expanded = false
    private var currentSong: Song? = null
    private var isPlaying = false
    private var positionMs = 0L
    private var durationMs = 0L
    private var alwaysVisible = false
    private var showRemaining = false
    private var showLiveLyrics = false
    private var lastRenderedExpanded = false
    private var downX = 0f
    private var downY = 0f
    private var lastTap = 0L

    override fun onCreate() {
        super.onCreate()
        wm = getSystemService(WINDOW_SERVICE) as WindowManager
        createChannel()
        startForeground(NOTIFICATION_ID, notification())
        PlayerController.init(applicationContext)
        observePlayer()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> { getSharedPreferences(PREFS, MODE_PRIVATE).edit().putBoolean("enabled", false).apply(); removeOverlay(); stopForeground(STOP_FOREGROUND_REMOVE); stopSelf(); return START_NOT_STICKY }
            ACTION_REFRESH -> { readOptions(); render() }
        }
        if (!Settings.canDrawOverlays(this)) { stopSelf(); return START_NOT_STICKY }
        readOptions()
        ensureOverlay()
        render()
        return START_STICKY
    }

    private fun readOptions() {
        val p = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        alwaysVisible = p.getBoolean("always_visible", false)
        showRemaining = p.getBoolean("show_remaining", false)
        showLiveLyrics = p.getBoolean("show_live_lyrics", false)
    }

    private fun observePlayer() {
        scope.launch { PlayerController.currentSong.collectLatest { currentSong = it; render() } }
        scope.launch { PlayerController.isPlaying.collectLatest { isPlaying = it; render() } }
        scope.launch { PlayerController.positionMs.collectLatest { positionMs = it; render() } }
        scope.launch { PlayerController.durationMs.collectLatest { durationMs = it; render() } }
        scope.launch { PlayerController.queue.collectLatest { queueItems = it; render() } }
    }

    private fun ensureOverlay() {
        if (root != null) return
        val bg = GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = dp(28).toFloat()
            setColor(Color.argb(238, 20, 20, 24))
            setStroke(dp(1), Color.argb(55, 255, 255, 255))
        }
        val container = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            background = bg
            setPadding(dp(14), dp(8), dp(14), dp(8))
            elevation = dp(12).toFloat()
        }
        backgroundShape = bg
        val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        artwork = ImageView(this).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            clipToOutline = true
            background = GradientDrawable().apply { cornerRadius = dp(10).toFloat(); setColor(Color.argb(255, 58, 48, 76)) }
        }
        row.addView(artwork, LinearLayout.LayoutParams(dp(38), dp(38)))
        val labels = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(10), 0, dp(8), 0) }
        title = TextView(this).apply { text = "Nali · Lyra"; textSize = 12f; setTextColor(Color.WHITE); typeface = Typeface.DEFAULT_BOLD; maxLines = 1 }
        subtitle = TextView(this).apply { text = "Toca dos veces para Lyra"; textSize = 10f; setTextColor(Color.LTGRAY); maxLines = 1 }
        labels.addView(title); labels.addView(subtitle)
        row.addView(labels, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        play = TextView(this).apply { text = "▶"; textSize = 18f; gravity = Gravity.CENTER; setTextColor(Color.WHITE); setPadding(dp(8), dp(4), dp(4), dp(4)) }
        play?.setOnClickListener { PlayerController.togglePlayPause() }
        row.addView(play)
        container.addView(row)
        progress = SeekBar(this).apply {
            max = 1000
            progressTintList = android.content.res.ColorStateList.valueOf(Color.WHITE)
            thumbTintList = android.content.res.ColorStateList.valueOf(Color.WHITE)
            visibility = View.GONE
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(seekBar: SeekBar?, value: Int, fromUser: Boolean) {
                }
                override fun onStartTrackingTouch(seekBar: SeekBar?) {}
                override fun onStopTrackingTouch(seekBar: SeekBar?) {
                    if (durationMs > 0 && seekBar != null) PlayerController.seekTo((durationMs * seekBar.progress / 1000f).toLong())
                }
            })
        }
        container.addView(progress, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(24)))
        expandedControls = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            visibility = View.GONE
        }
        fun control(label: String, action: () -> Unit): TextView = TextView(this).apply {
            text = label; textSize = 17f; gravity = Gravity.CENTER; setTextColor(Color.WHITE)
            setPadding(dp(18), dp(6), dp(18), dp(6)); setOnClickListener { action() }
        }
        expandedControls?.addView(control("‹‹") { PlayerController.playPrevious() })
        expandedControls?.addView(control("Ⅱ / ▶") { PlayerController.togglePlayPause() })
        expandedControls?.addView(control("››") { PlayerController.playNext() })
        container.addView(expandedControls)
        queuePreview = TextView(this).apply {
            textSize = 10f; setTextColor(Color.LTGRAY); gravity = Gravity.CENTER
            visibility = View.GONE; setPadding(0, dp(4), 0, dp(2)); maxLines = 3
        }
        container.addView(queuePreview)
        container.setOnTouchListener { _, event -> handleTouch(event) }
        root = container
        val safeTop = if (Build.VERSION.SDK_INT >= 30) windowManager.currentWindowMetrics.windowInsets.displayCutout?.safeInsetTop ?: 0 else dp(24)
        val width = getSharedPreferences(PREFS, 0).getInt("width_dp", 260).coerceIn(190, 340)
        val lp = WindowManager.LayoutParams(
            dp(width), WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            x = dp(getSharedPreferences(PREFS, 0).getInt("offset_x_dp", 0).coerceIn(-120, 120))
            y = maxOf(safeTop, dp(8)) + dp(getSharedPreferences(PREFS, 0).getInt("offset_y_dp", 0).coerceIn(0, 180))
        }
        params = lp
        runCatching { wm.addView(container, lp) }.onFailure { root = null; params = null; stopSelf() }
    }

    private fun handleTouch(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> { downX = event.rawX; downY = event.rawY; return true }
            MotionEvent.ACTION_UP -> {
                val dx = event.rawX - downX
                val dy = event.rawY - downY
                if (abs(dx) < dp(12) && abs(dy) < dp(12)) {
                    val now = System.currentTimeMillis()
                    if (now - lastTap < 330L) openAssistant()
                    else if (!expanded) { expanded = true; render() }
                    else PlayerController.togglePlayPause()
                    lastTap = now
                } else if (abs(dx) > abs(dy) && abs(dx) > dp(35)) {
                    if (dx > 0) PlayerController.playNext() else PlayerController.playPrevious()
                } else if (dy > dp(35)) {
                    if (expanded && queueVisible) queueVisible = false
                    else if (!expanded) expanded = true
                    else expanded = false
                    render()
                } else if (dy < -dp(35)) {
                    if (expanded && !queueVisible) { queueVisible = true; render() }
                    else if (queueVisible) { queueVisible = false; render() }
                }
                return true
            }
        }
        return true
    }

    private fun openAssistant() {
        val intent = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            putExtra("nali_open_lyra_assistant", true)
        }
        runCatching { startActivity(intent) }
    }

    private fun render() {
        val view = root ?: return
        if (currentSong == null && !alwaysVisible) { view.visibility = View.GONE; return }
        view.visibility = View.VISIBLE
        val song = currentSong
        title?.text = song?.title ?: "Lyra Dynamic"
        val cover = song?.displayCoverUrl
        if (cover != loadedCoverUrl) {
            loadedCoverUrl = cover
            if (cover.isNullOrBlank()) artwork?.setImageDrawable(null)
            else artwork?.load(cover) {
                crossfade(true)
                target(onSuccess = { drawable ->
                    val bitmap = (drawable as? BitmapDrawable)?.bitmap
                    if (bitmap != null) {
                        val swatch = Palette.from(bitmap).generate().let { it.darkVibrantSwatch ?: it.vibrantSwatch ?: it.mutedSwatch }
                        if (swatch != null) {
                            val color = swatch.rgb
                            backgroundShape?.setColor(Color.argb(238, Color.red(color), Color.green(color), Color.blue(color)))
                        }
                    }
                })
            }
        }
        val remaining = (durationMs - positionMs).coerceAtLeast(0L)
        val time = if (showRemaining && durationMs > 0) " · -${formatTime(remaining)}" else ""
        val lyricLine = if (showLiveLyrics && song?.lyrics?.isNotEmpty() == true) {
            song.lyrics.lastOrNull { it.timeMs <= positionMs }?.text
        } else null
        subtitle?.text = if (song == null) "Toca dos veces para Lyra" else lyricLine ?: "${song.artist}$time"
        play?.text = if (isPlaying) "Ⅱ" else "▶"
        progress?.apply {
            visibility = if (expanded && durationMs > 0) View.VISIBLE else View.GONE
            if (durationMs > 0 && !isPressed) this.progress = ((positionMs.toDouble() / durationMs) * 1000).toInt().coerceIn(0, 1000)
        }
        expandedControls?.visibility = if (expanded) View.VISIBLE else View.GONE
        queuePreview?.apply {
            visibility = if (expanded && queueVisible) View.VISIBLE else View.GONE
            text = queueItems.take(3).mapIndexed { index, item -> "${index + 1}. ${item.title} · ${item.artist}" }.joinToString("\n").ifEmpty { "La cola está vacía" }
        }
        val lp = params ?: return
        val prefs = getSharedPreferences(PREFS, 0)
        val safeTop = if (Build.VERSION.SDK_INT >= 30) windowManager.currentWindowMetrics.windowInsets.displayCutout?.safeInsetTop ?: 0 else dp(24)
        lp.width = dp(if (expanded) 320 else prefs.getInt("width_dp", 260).coerceIn(190, 340))
        lp.x = dp(prefs.getInt("offset_x_dp", 0).coerceIn(-120, 120))
        lp.y = maxOf(safeTop, dp(8)) + dp(prefs.getInt("offset_y_dp", 0).coerceIn(0, 180))
        runCatching { wm.updateViewLayout(view, lp) }
        if (lastRenderedExpanded != expanded) {
            lastRenderedExpanded = expanded
            val target = if (expanded) 1.025f else 1f
            SpringAnimation(view, DynamicAnimation.SCALE_X, target).apply {
                spring = SpringForce(target).apply { dampingRatio = 0.82f; stiffness = 520f }
            }.start()
            SpringAnimation(view, DynamicAnimation.SCALE_Y, target).apply {
                spring = SpringForce(target).apply { dampingRatio = 0.82f; stiffness = 520f }
            }.start()
        }
    }

    private fun formatTime(ms: Long): String = "%d:%02d".format(ms / 60000, (ms / 1000) % 60)
    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()

    private fun removeOverlay() { root?.let { runCatching { wm.removeView(it) } }; root = null; params = null }
    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            val channel = NotificationChannel(CHANNEL_ID, "Lyra Dynamic", NotificationManager.IMPORTANCE_LOW)
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }
    private fun notification(): Notification = NotificationCompat.Builder(this, CHANNEL_ID)
        .setSmallIcon(android.R.drawable.ic_media_play)
        .setContentTitle("Lyra Dynamic está activo")
        .setContentText("Controles flotantes de Nali")
        .setOngoing(true).setPriority(NotificationCompat.PRIORITY_LOW).build()

    override fun onDestroy() { removeOverlay(); scope.cancel(); super.onDestroy() }
    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        const val ACTION_STOP = "com.pokke.music.lyra.STOP"
        const val ACTION_REFRESH = "com.pokke.music.lyra.REFRESH"
        const val PREFS = "nali_lyra_dynamic"
        private const val CHANNEL_ID = "lyra_dynamic"
        private const val NOTIFICATION_ID = 7214
    }
}
