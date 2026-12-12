    package com.pokke.music.player
    
    import android.app.Notification
    import android.app.NotificationChannel
    import android.app.NotificationManager
    import android.app.Service
    import android.content.Context
    import android.content.Intent
    import android.graphics.Color
import android.graphics.BitmapFactory
    import android.graphics.Canvas
    import android.graphics.Paint
    import android.graphics.RectF
    import android.media.AudioDeviceCallback
    import android.media.AudioDeviceInfo
    import android.media.AudioManager
    import android.media.audiofx.Visualizer
    import android.os.VibrationEffect
    import android.os.Vibrator
    import android.content.pm.PackageManager
    import android.graphics.PixelFormat
    import android.graphics.drawable.BitmapDrawable
    import android.graphics.Typeface
    import android.graphics.drawable.GradientDrawable
    import android.graphics.drawable.LayerDrawable
    import android.os.Build
    import android.os.IBinder
    import android.provider.Settings
    import android.view.Gravity
    import android.view.MotionEvent
    import android.view.View
    import android.view.WindowManager
import android.speech.SpeechRecognizer
import android.speech.RecognizerIntent
import android.speech.RecognitionListener
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.media.MediaPlayer
import android.media.AudioAttributes
import android.app.PendingIntent
import android.app.RemoteInput
import android.widget.EditText
import android.content.BroadcastReceiver
import android.content.IntentFilter
import android.provider.AlarmClock
import android.provider.CalendarContract
import android.net.Uri
import android.content.ActivityNotFoundException
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.MediaType.Companion.toMediaType
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale
import java.util.concurrent.TimeUnit
    import android.widget.ProgressBar
    import android.widget.SeekBar
    import android.widget.LinearLayout
    import android.widget.ScrollView
import android.widget.FrameLayout
    import android.widget.ImageView
    import coil.load
    import androidx.palette.graphics.Palette
    import android.widget.TextView
    import android.text.SpannableStringBuilder
    import android.text.Spanned
    import android.text.style.ForegroundColorSpan
    import androidx.core.content.ContextCompat
    import androidx.dynamicanimation.animation.DynamicAnimation
    import androidx.dynamicanimation.animation.SpringAnimation
    import androidx.dynamicanimation.animation.SpringForce
    import androidx.core.app.NotificationCompat
    import com.pokke.app.MainActivity
    import com.pokke.music.data.model.Song
    import com.pokke.music.data.model.LyricLine
    import com.pokke.music.data.lyrics.PokkeLyricsRepository
    import kotlinx.coroutines.CoroutineScope
    import kotlinx.coroutines.Dispatchers
    import kotlinx.coroutines.SupervisorJob
    import kotlinx.coroutines.cancel
    import kotlinx.coroutines.flow.collectLatest
    import kotlinx.coroutines.launch
    import kotlin.math.abs
    
    private class LyraVisualizerView(context: Context) : View(context) {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
        private var samples = ByteArray(0)
        private var animationStyle = "spectrum"
        private var accentColor = Color.rgb(220, 210, 255)
        private var intensity = 1f
        fun setWaveform(value: ByteArray) { samples = value.copyOf(); postInvalidateOnAnimation() }
        fun setAnimationStyle(value: String) { animationStyle = value }
        fun loadAnimationPreset(path: String?) {
            if (path.isNullOrBlank()) return
            runCatching {
                val preset = JSONObject(java.io.File(path).readText())
                val style = preset.optString("style", "spectrum")
                if (style in setOf("spectrum", "wave", "pulse", "dots")) animationStyle = style
                val color = preset.optString("color", "#DCD2FF")
                accentColor = Color.parseColor(color)
                intensity = preset.optDouble("intensity", 1.0).toFloat().coerceIn(0.4f, 1.8f)
            }
            postInvalidateOnAnimation()
        }
        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            if (samples.isEmpty()) return
            val count = 28
            val slot = width.toFloat() / count
            val barWidth = slot * 0.48f
            val center = height / 2f
            for (i in 0 until count) {
                val index = i * samples.size / count
                val amplitude = kotlin.math.abs((samples[index].toInt() and 0xFF) - 128) / 128f
                val boosted = (amplitude * intensity).coerceIn(0f, 1f)
                val wave = (dp(3) + boosted * height * 0.44f).coerceAtMost(height * 0.48f)
                val left = i * slot + (slot - barWidth) / 2f
                paint.color = Color.argb((150 + boosted * 105).toInt().coerceIn(0, 255), Color.red(accentColor), Color.green(accentColor), Color.blue(accentColor))
                when (animationStyle) {
                    "dots" -> canvas.drawCircle(left + barWidth / 2f, center, (dp(2) + amplitude * dp(5)).coerceAtMost(dp(8)), paint)
                    "pulse" -> canvas.drawCircle(left + barWidth / 2f, center, (dp(1) + amplitude * slot * 0.42f).coerceAtMost(slot * 0.46f), paint)
                    "wave" -> canvas.drawRoundRect(RectF(left, center - wave * 0.55f, left + barWidth, center + wave * 0.55f), barWidth, barWidth, paint)
                    else -> canvas.drawRoundRect(RectF(left, center - wave, left + barWidth, center + wave), barWidth, barWidth, paint)
                }
            }
        }
        private fun dp(value: Int) = (value * resources.displayMetrics.density).toFloat()
    }
    
    /** Floating Lyra surface. Playback remains owned exclusively by BitChord/PlayerController. */
    class LyraDynamicService : Service() {
        private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        private lateinit var wm: WindowManager
        private var root: LinearLayout? = null
    private var assistantRoot: LinearLayout? = null
    private var assistantStatus: TextView? = null
    private var assistantResponse: TextView? = null
    private var assistantRecognizer: SpeechRecognizer? = null
    private var assistantHistory = JSONArray()
    private var assistantBusy = false
    private var assistantWindowParams: WindowManager.LayoutParams? = null
    private var notificationPreview: TextView? = null
    private var notificationReply: EditText? = null
    private var notificationReplyButton: TextView? = null
    private var replyPendingIntent: PendingIntent? = null
    private var replyRemoteInputs: Array<RemoteInput>? = null
    private val notificationReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val notification = if (Build.VERSION.SDK_INT >= 33) intent?.getParcelableExtra("notification", Notification::class.java) else @Suppress("DEPRECATION") intent?.getParcelableExtra("notification") as? Notification
            if (notification != null) showIncomingNotification(notification)
        }
    }
    private var timerEndAt = 0L
    private var hasNotification = false
    private val timerHandler = Handler(Looper.getMainLooper())
    private val timerTick = object : Runnable { override fun run() { updateTimerDisplay() } }
    private val assistantHttp = OkHttpClient.Builder().callTimeout(40, TimeUnit.SECONDS).build()
        private var lyraVoicePlayer: MediaPlayer? = null
        private var backgroundShape: GradientDrawable? = null
        private var chromaticBackground: LayerDrawable? = null
        private var title: TextView? = null
        private var artwork: ImageView? = null
        private var loadedCoverUrl: String? = null
    private var loadedCustomBackgroundPath: String? = null
        private var subtitle: TextView? = null
        private var play: TextView? = null
        private var expandedControls: LinearLayout? = null
        private var progress: SeekBar? = null
        private var queuePreview: TextView? = null
        private var lyricPanel: TextView? = null
        private var lyricScroll: ScrollView? = null
        private var lastLyricIndex = -1
        private var visualizerView: LyraVisualizerView? = null
        private var deviceBanner: TextView? = null
        private var visualizer: Visualizer? = null
        private var visualizerEnabled = false
        private var hapticsEnabled = true
        private var glassEnabled = true
        private var chromaticEnabled = true
        private var cornerStyle = "pill"
        private var springProfile = "expressive"
        private var overlayHeightDp = 64
        private var headsetConnected = false
        private var headsetName = ""
        private var audioManager: AudioManager? = null
        private val audioDeviceCallback = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>) = updateAudioRoute()
            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>) = updateAudioRoute()
        }
        private var queueItems: List<Song> = emptyList()
        private var queueVisible = false
        private var params: WindowManager.LayoutParams? = null
        private var expanded = false
        private var currentSong: Song? = null
        private var displayLyrics: List<LyricLine> = emptyList()
        private var lyricsSongId: String? = null
        private var isPlaying = false
        private var positionMs = 0L
        private var durationMs = 0L
        private var alwaysVisible = false
        private var showRemaining = false
        private var showLiveLyrics = false
        private var lastRenderedExpanded = false
        private var downX = 0f
        private var downY = 0f
        private var downAt = 0L
        private var lastTap = 0L
    
        override fun onCreate() {
            super.onCreate()
            wm = getSystemService(WINDOW_SERVICE) as WindowManager
            createChannel()
            startForeground(NOTIFICATION_ID, notification())
            restorePersistentTimer()
            PlayerController.init(applicationContext)
            observePlayer()
            audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) audioManager?.registerAudioDeviceCallback(audioDeviceCallback, null)
            updateAudioRoute()
            runCatching { ContextCompat.registerReceiver(this, notificationReceiver, IntentFilter("com.pokke.music.lyra.NOTIFICATION"), ContextCompat.RECEIVER_NOT_EXPORTED) }
        }
    
        override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
            when (intent?.action) {
                ACTION_STOP -> { getSharedPreferences(PREFS, MODE_PRIVATE).edit().putBoolean("enabled", false).apply(); removeOverlay(); stopForeground(STOP_FOREGROUND_REMOVE); stopSelf(); return START_NOT_STICKY }
                ACTION_REFRESH -> { readOptions(); render() }
                ACTION_OPEN_ASSISTANT -> showAssistantWindow()
                ACTION_CLOSE_ASSISTANT -> removeAssistantWindow()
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
            visualizerEnabled = p.getBoolean("visualizer_enabled", false)
            visualizerView?.setAnimationStyle(p.getString("animation_style", "spectrum") ?: "spectrum")
            visualizerView?.loadAnimationPreset(p.getString("animation_preset_path", null))
            hapticsEnabled = p.getBoolean("haptics_enabled", true)
            glassEnabled = p.getBoolean("glass_enabled", true)
            chromaticEnabled = p.getBoolean("chromatic_enabled", true)
            cornerStyle = p.getString("corner_style", "pill") ?: "pill"
            springProfile = p.getString("spring_profile", "expressive") ?: "expressive"
            cornerStyle = p.getString("corner_style", "pill") ?: "pill"
            overlayHeightDp = p.getInt("height_dp", 64).coerceIn(48, 104)
            configureVisualizer()
        }
    
        private fun observePlayer() {
            scope.launch {
                PlayerController.currentSong.collectLatest { song ->
                    currentSong = song
                    if (song == null) { displayLyrics = emptyList(); lyricsSongId = null }
                    else if (lyricsSongId != song.id) {
                        lyricsSongId = song.id
                        displayLyrics = song.lyrics
                        if (displayLyrics.isEmpty()) {
                            val loaded = runCatching { PokkeLyricsRepository.load(applicationContext, song)?.lines.orEmpty() }.getOrDefault(emptyList())
                            if (currentSong?.id == song.id) { displayLyrics = loaded; render() }
                        }
                    }
                    render()
                }
            }
            scope.launch { PlayerController.isPlaying.collectLatest { isPlaying = it; configureVisualizer(); render() } }
            scope.launch { PlayerController.positionMs.collectLatest { positionMs = it; if (visualizerEnabled && isPlaying && visualizer == null) configureVisualizer(); render() } }
            scope.launch { PlayerController.durationMs.collectLatest { durationMs = it; render() } }
            scope.launch { PlayerController.queue.collectLatest { queueItems = it; render() } }
        }
    
        private fun ensureOverlay() {
            if (root != null) return
            if (headsetConnected) expanded = true
            val backgroundPreset = getSharedPreferences(PREFS, MODE_PRIVATE).getString("background_preset", "midnight") ?: "midnight"
            val backgroundColors = when (backgroundPreset) {
                "aurora" -> intArrayOf(Color.argb(218, 28, 46, 66), Color.argb(242, 11, 13, 24))
                "rose" -> intArrayOf(Color.argb(218, 64, 31, 43), Color.argb(242, 15, 10, 17))
                "violet" -> intArrayOf(Color.argb(218, 48, 35, 72), Color.argb(242, 10, 9, 18))
                else -> intArrayOf(Color.argb(if (glassEnabled) 198 else 244, 24, 24, 29), Color.argb(if (glassEnabled) 224 else 248, 5, 5, 8))
            }
            val bg = GradientDrawable(GradientDrawable.Orientation.TL_BR, backgroundColors).apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = cornerRadiusFor(cornerStyle)
                setStroke(dp(1), Color.argb(if (glassEnabled) 110 else 55, 255, 255, 255))
            }
            // Chromatic dispersion belongs INSIDE the glass, never as an RGB outline.
            // Keep a single dark translucent surface; artwork-derived color is washed into
            // the interior gradient by render() below.
            chromaticBackground = LayerDrawable(arrayOf(bg))
            val customPath = getSharedPreferences(PREFS, MODE_PRIVATE).getString("custom_background_path", null)
            val container = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER
                background = customPath?.let { path -> runCatching {
                    val bitmap = BitmapFactory.decodeFile(path)
                    if (bitmap != null) android.graphics.drawable.BitmapDrawable(resources, bitmap).apply { alpha = 110 } else bg
                }.getOrDefault(bg) } ?: bg
                minimumHeight = dp(overlayHeightDp)
                setPadding(dp(14), dp(8), dp(14), dp(8))
                elevation = dp(12).toFloat()
            }
            backgroundShape = bg
            deviceBanner = TextView(this).apply {
                textSize = 10f; setTextColor(Color.WHITE); gravity = Gravity.CENTER
                setPadding(dp(4), dp(2), dp(4), dp(5)); visibility = View.GONE
            }
            container.addView(deviceBanner)
            notificationPreview = TextView(this).apply { textSize = 11f; setTextColor(Color.WHITE); maxLines = 2; visibility = View.GONE; setPadding(dp(8), dp(6), dp(8), dp(4)) }
            container.addView(notificationPreview)
            notificationReply = EditText(this).apply { hint = "Responder…"; setTextColor(Color.WHITE); setHintTextColor(Color.GRAY); textSize = 12f; visibility = View.GONE; setSingleLine(true) }
            container.addView(notificationReply)
            notificationReplyButton = TextView(this).apply { text = "Enviar respuesta"; textSize = 11f; setTextColor(Color.WHITE); visibility = View.GONE; setPadding(dp(8),dp(5),dp(8),dp(5)); setOnClickListener { sendNotificationReply() } }
            container.addView(notificationReplyButton)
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
            visualizerView = LyraVisualizerView(this).apply {
                val prefs = getSharedPreferences(PREFS, MODE_PRIVATE)
                setAnimationStyle(prefs.getString("animation_style", "spectrum") ?: "spectrum")
                loadAnimationPreset(prefs.getString("animation_preset_path", null))
                visibility = View.GONE
            }
            container.addView(visualizerView, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(18)))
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
            lyricPanel = TextView(this).apply {
                textSize = 12f; setTextColor(Color.LTGRAY); gravity = Gravity.CENTER
                setPadding(dp(8), dp(8), dp(8), dp(8))
                visibility = View.GONE
            }
            lyricScroll = ScrollView(this).apply {
                isFillViewport = false
                visibility = View.GONE
                addView(lyricPanel, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT))
            }
            container.addView(lyricScroll, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(180)))
            queuePreview = TextView(this).apply {
                textSize = 10f; setTextColor(Color.LTGRAY); gravity = Gravity.CENTER
                visibility = View.GONE; setPadding(0, dp(4), 0, dp(2)); maxLines = 3
            }
            container.addView(queuePreview)
            container.setOnTouchListener { _, event -> handleTouch(event) }
            root = container
            val width = getSharedPreferences(PREFS, 0).getInt("width_dp", 260).coerceIn(190, 340)
            val lp = WindowManager.LayoutParams(
                dp(width), WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                PixelFormat.TRANSLUCENT
            ).apply {
                gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
                if (Build.VERSION.SDK_INT >= 31 && glassEnabled) {
                    flags = flags or WindowManager.LayoutParams.FLAG_BLUR_BEHIND
                    blurBehindRadius = dp(28)
                }
                x = dp(getSharedPreferences(PREFS, 0).getInt("offset_x_dp", 0).coerceIn(-120, 120))
                // Overlay is intentionally anchored to the physical top edge so it can
                // align around punch-hole cameras (e.g. Galaxy A71) rather than below them.
                y = dp(getSharedPreferences(PREFS, 0).getInt("offset_y_dp", 0).coerceIn(0, 96))
            }
            params = lp
            runCatching { wm.addView(container, lp) }.onFailure { root = null; params = null; stopSelf() }
        }
    
        private fun handleTouch(event: MotionEvent): Boolean {
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> { downX = event.rawX; downY = event.rawY; downAt = System.currentTimeMillis(); return true }
                MotionEvent.ACTION_UP -> {
                    val dx = event.rawX - downX
                    val dy = event.rawY - downY
                    val heldFor = System.currentTimeMillis() - downAt
                    val gesturePrefs = getSharedPreferences(PREFS, MODE_PRIVATE)
                    val holdAction = gesturePrefs.getString("gesture_hold", "collapse")
                    val singleAction = gesturePrefs.getString("gesture_single", "expand")
                    val doubleAction = gesturePrefs.getString("gesture_double", "assistant")
                    if (abs(dx) < dp(12) && abs(dy) < dp(12) && heldFor >= 550L) {
                        when (holdAction) {
                            "assistant" -> showAssistantWindow()
                            "play_pause" -> PlayerController.togglePlayPause()
                            else -> { if (queueVisible) queueVisible = false; expanded = false; render() }
                        }
                        performHaptic()
                    } else if (abs(dx) < dp(12) && abs(dy) < dp(12)) {
                        val now = System.currentTimeMillis()
                        if (now - lastTap < 330L) {
                            when (doubleAction) { "play_pause" -> PlayerController.togglePlayPause(); "expand" -> { expanded = true; render() }; else -> showAssistantWindow() }
                        } else {
                            when (singleAction) { "play_pause" -> PlayerController.togglePlayPause(); "assistant" -> showAssistantWindow(); "collapse" -> { expanded = false; render() }; else -> { expanded = !expanded; render() } }
                        }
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
    
        private fun restorePersistentTimer() {
            val savedEnd = getSharedPreferences(PREFS, MODE_PRIVATE).getLong("timer_end_at", 0L)
            if (savedEnd <= 0L) return
            timerEndAt = savedEnd
            if (savedEnd <= System.currentTimeMillis()) {
                finishPersistentTimer()
            } else {
                LyraTimerScheduler.schedule(this, savedEnd)
                timerHandler.removeCallbacks(timerTick)
                updateTimerDisplay()
            }
        }

        private fun finishPersistentTimer() {
            timerEndAt = 0L
            getSharedPreferences(PREFS, MODE_PRIVATE).edit().remove("timer_end_at").apply()
            LyraTimerScheduler.cancel(this)
            notificationPreview?.text = "⏱  ¡El temporizador terminó!"
            notificationPreview?.visibility = View.VISIBLE
            hasNotification = true
            root?.visibility = View.VISIBLE
            performHaptic()
            val manager = getSystemService(NotificationManager::class.java)
            manager.notify(TIMER_NOTIFICATION_ID, NotificationCompat.Builder(this, TIMER_CHANNEL_ID)
                .setSmallIcon(android.R.drawable.ic_lock_idle_alarm).setContentTitle("Lyra · Temporizador terminado")
                .setContentText("Tu temporizador ha terminado.").setAutoCancel(true)
                .setPriority(NotificationCompat.PRIORITY_HIGH).build())
        }

        private fun updateTimerDisplay() {
            if (timerEndAt <= 0L) return
            val remaining = ((timerEndAt - System.currentTimeMillis()) / 1000L).coerceAtLeast(0L)
            notificationPreview?.text = "⏱  ${remaining / 60}:${(remaining % 60).toString().padStart(2, '0')}  ·  Temporizador"
            notificationPreview?.visibility = View.VISIBLE
            hasNotification = true
            root?.visibility = View.VISIBLE
            if (remaining <= 0L) {
                finishPersistentTimer()
                return
            }
            timerHandler.postDelayed(timerTick, 1000L)
        }

        private fun showIncomingNotification(notification: Notification) {
            val extras = notification.extras ?: return
            val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
            val text = extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()
                ?: extras.getCharSequence(Notification.EXTRA_TEXT)?.toString().orEmpty()
            if (title.isBlank() && text.isBlank()) return
            notificationPreview?.text = if (title.isBlank()) text else "$title · $text"
            notificationPreview?.visibility = View.VISIBLE
            hasNotification = true
            val action = notification.actions?.firstOrNull { it.remoteInputs?.isNotEmpty() == true }
            replyPendingIntent = action?.actionIntent
            replyRemoteInputs = action?.remoteInputs
            notificationReply?.visibility = if (action != null) View.VISIBLE else View.GONE
            // Reply button is the last child of the overlay's vertical container.
            notificationReplyButton?.visibility = if (action != null) View.VISIBLE else View.GONE
            expanded = true
            render()
        }

        private fun sendNotificationReply() {
            val pending = replyPendingIntent ?: return
            val inputs = replyRemoteInputs ?: return
            val message = notificationReply?.text?.toString()?.trim().orEmpty()
            if (message.isEmpty()) return
            val fillIn = Intent()
            val results = Bundle().apply { inputs.forEach { putCharSequence(it.resultKey, message) } }
            RemoteInput.addResultsToIntent(inputs, fillIn, results)
            runCatching { pending.send(this, 0, fillIn) }
                .onSuccess { notificationReply?.setText(""); notificationReply?.visibility = View.GONE; notificationPreview?.text = "Respuesta enviada"; replyPendingIntent = null; replyRemoteInputs = null }
                .onFailure { notificationPreview?.text = "Esta aplicación no permitió enviar la respuesta." }
        }

        private fun showAssistantWindow() {
            if (assistantRoot != null) { assistantRoot?.visibility = View.VISIBLE; return }
            if (Build.VERSION.SDK_INT >= 23 && !Settings.canDrawOverlays(this)) return
            val panel = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(22), dp(20), dp(22), dp(18))
                background = GradientDrawable(GradientDrawable.Orientation.TL_BR,
                    intArrayOf(Color.rgb(27, 26, 32), Color.rgb(7, 7, 11))).apply {
                    cornerRadius = dp(30).toFloat(); setStroke(dp(1), Color.argb(55,255,255,255))
                }
                elevation = dp(18).toFloat()
            }
            panel.addView(TextView(this).apply { text = "Lyra"; textSize = 23f; setTextColor(Color.WHITE); typeface = Typeface.DEFAULT_BOLD })
            assistantStatus = TextView(this).apply { text = "Toca el micrófono y habla conmigo"; textSize = 13f; setTextColor(Color.LTGRAY); setPadding(0, dp(12), 0, dp(8)) }
            panel.addView(assistantStatus)
            assistantResponse = TextView(this).apply { text = "Estoy aquí. ¿Qué hacemos?"; textSize = 16f; setTextColor(Color.WHITE); setPadding(0, dp(8), 0, dp(18)); maxLines = 7 }
            panel.addView(assistantResponse)
            val buttons = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.END or Gravity.CENTER_VERTICAL }
            val close = TextView(this).apply { text = "Cerrar"; textSize = 14f; setTextColor(Color.LTGRAY); setPadding(dp(14),dp(12),dp(14),dp(12)); setOnClickListener { removeAssistantWindow() } }
            val mic = TextView(this).apply { text = "  ●  Hablar  "; textSize = 15f; typeface = Typeface.DEFAULT_BOLD; setTextColor(Color.WHITE); setPadding(dp(18),dp(13),dp(18),dp(13)); background = GradientDrawable().apply { setColor(Color.rgb(245,55,69)); cornerRadius = dp(28).toFloat() }; setOnClickListener { startAssistantListening() } }
            buttons.addView(close); buttons.addView(mic); panel.addView(buttons)
            assistantRoot = panel
            val lp = WindowManager.LayoutParams(dp(340).coerceAtMost(resources.displayMetrics.widthPixels - dp(24)), WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or WindowManager.LayoutParams.FLAG_DIM_BEHIND,
                PixelFormat.TRANSLUCENT).apply {
                gravity = Gravity.CENTER
                dimAmount = 0.34f
                softInputMode = WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
            }
            assistantWindowParams = lp
            runCatching { wm.addView(panel, lp) }.onFailure { assistantRoot = null; assistantWindowParams = null }
            performHaptic()
        }

        private fun removeAssistantWindow() {
            assistantRecognizer?.cancel(); assistantRecognizer?.destroy(); assistantRecognizer = null
            assistantRoot?.let { runCatching { wm.removeView(it) } }
            assistantRoot = null; assistantWindowParams = null
        }

        private fun startAssistantListening() {
            if (assistantBusy) return
            if (ContextCompat.checkSelfPermission(this, android.Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                assistantStatus?.text = "Concede el permiso del micrófono desde Nali y vuelve a intentarlo."; return
            }
            if (!SpeechRecognizer.isRecognitionAvailable(this)) { assistantStatus?.text = "El reconocimiento de voz no está disponible."; return }
            runCatching {
                assistantStatus?.text = "Escuchando…"
                assistantRecognizer?.destroy()
                assistantRecognizer = SpeechRecognizer.createSpeechRecognizer(applicationContext).also { recognizer ->
                    recognizer.setRecognitionListener(object : RecognitionListener {
                        override fun onReadyForSpeech(params: Bundle?) { assistantStatus?.text = "Te escucho…" }
                        override fun onBeginningOfSpeech() { assistantStatus?.text = "Escuchando" }
                        override fun onRmsChanged(rmsdB: Float) {}
                        override fun onBufferReceived(buffer: ByteArray?) {}
                        override fun onEndOfSpeech() { assistantStatus?.text = "Procesando…" }
                        override fun onError(error: Int) { assistantStatus?.text = "No te escuché bien. Inténtalo otra vez."; assistantRecognizer?.destroy(); assistantRecognizer = null }
                        override fun onResults(results: Bundle?) {
                            val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty().trim()
                            assistantRecognizer?.destroy(); assistantRecognizer = null
                            if (text.isBlank()) { assistantStatus?.text = "No alcancé a entenderte."; return }
                            assistantResponse?.text = "“$text”"
                            handleAssistantUtterance(text)
                        }
                        override fun onPartialResults(partialResults: Bundle?) {}
                        override fun onEvent(eventType: Int, params: Bundle?) {}
                    })
                    recognizer.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                        putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                        putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.getDefault().toLanguageTag())
                        putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, false)
                        putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
                    })
                }
            }.onFailure { assistantStatus?.text = it.localizedMessage ?: "No se pudo iniciar el micrófono." }
        }

        private fun handleAssistantUtterance(utterance: String) {
            val lower = utterance.lowercase(Locale.ROOT)
            val minutes = Regex("(\\d{1,3})\\s*(minutos?|mins?)").find(lower)?.groupValues?.get(1)?.toIntOrNull()
            val seconds = Regex("(\\d{1,4})\\s*(segundos?|secs?)").find(lower)?.groupValues?.get(1)?.toIntOrNull()
            if (("temporizador" in lower || "timer" in lower || "alarma" in lower) && (minutes != null || seconds != null)) {
                val total = ((minutes ?: 0) * 60 + (seconds ?: 0)).coerceIn(1, 86400)
                timerEndAt = System.currentTimeMillis() + total * 1000L
                getSharedPreferences(PREFS, MODE_PRIVATE).edit().putLong("timer_end_at", timerEndAt).apply()
                LyraTimerScheduler.schedule(this, timerEndAt)
                timerHandler.removeCallbacks(timerTick)
                updateTimerDisplay()
                assistantStatus?.text = "Temporizador activo"
                assistantResponse?.text = "Listo. Te aviso cuando termine. Puedes seguir usando tu teléfono."
                return
            }
            if (listOf("evento", "calendario", "reunión", "cita").any { it in lower }) {
                val eventTitle = utterance.replaceFirst(Regex("(?i)^(crea|agrega|añade|programa|agenda)\\s+"), "").take(100)
                val eventCalendar = java.util.Calendar.getInstance()
                if ("mañana" in lower || "tomorrow" in lower) eventCalendar.add(java.util.Calendar.DAY_OF_YEAR, 1)
                val timeMatch = Regex("(?:a las|a la|at)\\s*(\\d{1,2})(?::(\\d{2}))?\\s*(am|pm)?", RegexOption.IGNORE_CASE).find(lower)
                val intent = Intent(Intent.ACTION_INSERT).setData(CalendarContract.Events.CONTENT_URI).apply {
                    putExtra(CalendarContract.Events.TITLE, eventTitle)
                    if (timeMatch != null) {
                        var hour = timeMatch.groupValues[1].toIntOrNull()?.coerceIn(0, 23) ?: 9
                        val minute = timeMatch.groupValues[2].toIntOrNull()?.coerceIn(0, 59) ?: 0
                        val meridiem = timeMatch.groupValues[3].lowercase(Locale.ROOT)
                        if (meridiem == "pm" && hour < 12) hour += 12
                        if (meridiem == "am" && hour == 12) hour = 0
                        eventCalendar.set(java.util.Calendar.HOUR_OF_DAY, hour)
                        eventCalendar.set(java.util.Calendar.MINUTE, minute)
                        eventCalendar.set(java.util.Calendar.SECOND, 0)
                        eventCalendar.set(java.util.Calendar.MILLISECOND, 0)
                        putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, eventCalendar.timeInMillis)
                        putExtra(CalendarContract.EXTRA_EVENT_END_TIME, eventCalendar.timeInMillis + 60L * 60L * 1000L)
                    }
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                runCatching { startActivity(intent); assistantStatus?.text = "Abriendo calendario"; assistantResponse?.text = "Te preparé el evento. Revisa la fecha y guárdalo en tu calendario." }.onFailure { assistantResponse?.text = "No encontré una aplicación de calendario." }
                return
            }
            askNativeAi(utterance)
        }

        private fun askNativeAi(utterance: String) {
            val token = getSharedPreferences(PREFS, MODE_PRIVATE).getString("assistant_access_token", null)
            if (token.isNullOrBlank()) { assistantStatus?.text = "Abre Nali una vez para sincronizar tu sesión segura."; assistantResponse?.text = "Necesito que inicies sesión en Nali para conectar con la IA."; return }
            assistantBusy = true; assistantStatus?.text = "Lyra está pensando…"
            Thread {
                try {
                    val messages = JSONArray()
                    val prefs = getSharedPreferences(PREFS, MODE_PRIVATE)
                    val personality = prefs.getString("personality", "default") ?: "default"
                    val customPersonality = prefs.getString("personality_custom", "").orEmpty().take(500)
                    val personalityText = when (personality) {
                        "gentle" -> "calmada, dulce, paciente y empática"
                        "tsundere" -> "juguetona, algo tsundere, sarcástica con cariño y nunca cruel"
                        "dandere" -> "reservada, tranquila, amable y reflexiva"
                        "genz" -> "muy expresiva, Gen Z, con humor actual sin exagerar"
                        else -> "divertida, ingeniosa, sarcástica con cariño, Gen Z, bromista y honesta"
                    }
                    messages.put(JSONObject().put("role", "system").put("content", "Eres Lyra, asistente de Nali. Responde en el idioma del usuario, con personalidad $personalityText. Preferencias adicionales del usuario: $customPersonality. Responde solo con texto, breve y natural. No afirmes ejecutar acciones que no estén disponibles."))
                    for (i in 0 until assistantHistory.length()) messages.put(assistantHistory.getJSONObject(i))
                    messages.put(JSONObject().put("role", "user").put("content", utterance))
                    val body = JSONObject().put("messages", messages).put("profile", "balanced").put("operation", "lyra_overlay_chat").put("temperature", 0.78).put("max_tokens", 500).toString()
                    val request = Request.Builder().url("${com.pokke.music.data.remote.KokoroConfig.SUPABASE_URL}/functions/v1/nali-ai-router")
                        .addHeader("apikey", com.pokke.music.data.remote.KokoroConfig.SUPABASE_PUBLISHABLE_KEY)
                        .addHeader("Authorization", "Bearer $token")
                        .post(body.toRequestBody("application/json".toMediaType())).build()
                    assistantHttp.newCall(request).execute().use { response ->
                        val payload = JSONObject(response.body?.string().orEmpty())
                        if (!response.isSuccessful) throw IllegalStateException(payload.optString("error", "Error de IA (${response.code})"))
                        val content = payload.optJSONArray("choices")?.optJSONObject(0)?.optJSONObject("message")?.optString("content").orEmpty()
                        if (content.isBlank()) throw IllegalStateException("Lyra no recibió una respuesta.")
                        assistantHistory.put(JSONObject().put("role", "user").put("content", utterance))
                        assistantHistory.put(JSONObject().put("role", "assistant").put("content", content))
                        while (assistantHistory.length() > 12) assistantHistory.remove(0)
                        Handler(Looper.getMainLooper()).post { assistantStatus?.text = "Lyra"; assistantResponse?.text = content; assistantBusy = false }
                        speakWithFishAudio(content)
                    }
                } catch (error: Throwable) {
                    Handler(Looper.getMainLooper()).post { assistantStatus?.text = "No pude completar la solicitud"; assistantResponse?.text = error.localizedMessage ?: "Inténtalo de nuevo."; assistantBusy = false }
                }
            }.start()
        }

        /**
         * Optional spoken reply. Fish Audio credentials stay inside the Supabase Edge Function.
         * This is assistant speech only; BitChord remains the sole music player.
         */
        private fun speakWithFishAudio(text: String) {
            val prefs = getSharedPreferences(PREFS, MODE_PRIVATE)
            if (!prefs.getBoolean("voice_output_enabled", true)) return
            val voiceId = prefs.getString("voice_id", VOICE_SIRI) ?: VOICE_SIRI
            Thread {
                var audioFile: java.io.File? = null
                try {
                    val token = prefs.getString("assistant_access_token", null) ?: return@Thread
                    val payload = JSONObject()
                        .put("text", text.take(1400))
                        .put("voice_id", voiceId)
                        .toString()
                    val request = Request.Builder()
                        .url("${com.pokke.music.data.remote.KokoroConfig.SUPABASE_URL}/functions/v1/fish-audio-tts")
                        .addHeader("apikey", com.pokke.music.data.remote.KokoroConfig.SUPABASE_PUBLISHABLE_KEY)
                        .addHeader("Authorization", "Bearer $token")
                        .post(payload.toRequestBody("application/json".toMediaType()))
                        .build()
                    assistantHttp.newCall(request).execute().use { response ->
                        if (!response.isSuccessful) {
                            val message = response.body?.string().orEmpty().take(240)
                            throw IllegalStateException("Fish Audio: ${response.code} $message")
                        }
                        val bytes = response.body?.bytes() ?: throw IllegalStateException("Audio vacío")
                        if (bytes.isEmpty() || bytes.size > 12_000_000) throw IllegalStateException("Audio no válido")
                        audioFile = java.io.File(cacheDir, "lyra-reply-${System.currentTimeMillis()}.mp3")
                        audioFile!!.writeBytes(bytes)
                    }
                    val file = audioFile ?: return@Thread
                    Handler(Looper.getMainLooper()).post {
                        runCatching {
                            lyraVoicePlayer?.release()
                            val player = MediaPlayer()
                            lyraVoicePlayer = player
                            player.setAudioAttributes(
                                AudioAttributes.Builder()
                                    .setUsage(AudioAttributes.USAGE_ASSISTANCE_ACCESSIBILITY)
                                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                                    .build()
                            )
                            player.setDataSource(file.absolutePath)
                            player.setOnCompletionListener {
                                runCatching { it.release() }
                                if (lyraVoicePlayer === it) lyraVoicePlayer = null
                                file.delete()
                            }
                            player.setOnErrorListener { mp, _, _ ->
                                runCatching { mp.release() }
                                if (lyraVoicePlayer === mp) lyraVoicePlayer = null
                                file.delete()
                                true
                            }
                            player.setOnPreparedListener { it.start() }
                            player.prepareAsync()
                        }.onFailure { file.delete() }
                    }
                } catch (_: Throwable) {
                    audioFile?.delete()
                    // Keep the written response usable even if Fish Audio is unavailable.
                }
            }.start()
        }

        private fun render() {
            val view = root ?: return
            if (currentSong == null && !alwaysVisible && !hasNotification) { view.visibility = View.GONE; return }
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
                                val alpha = if (glassEnabled) 198 else 244
                                val wash = if (chromaticEnabled) 0.22f else 0.10f
                                val r = (Color.red(color) * wash + 8).toInt().coerceIn(0, 255)
                                val g = (Color.green(color) * wash + 8).toInt().coerceIn(0, 255)
                                val b = (Color.blue(color) * wash + 12).toInt().coerceIn(0, 255)
                                backgroundShape?.setColors(intArrayOf(
                                    Color.argb(alpha, r, g, b),
                                    Color.argb(246, 7, 7, 11)
                                ))
                            }
                        }
                    })
                }
            }
            val remaining = (durationMs - positionMs).coerceAtLeast(0L)
            val time = if (showRemaining && durationMs > 0) " · -${formatTime(remaining)}" else ""
            val lyricLine = if (showLiveLyrics && displayLyrics.isNotEmpty()) {
                displayLyrics.lastOrNull { it.timeMs <= positionMs }?.text
            } else null
            subtitle?.text = if (song == null) "Toca dos veces para Lyra" else lyricLine ?: "${song.artist}$time"
            play?.text = if (isPlaying) "Ⅱ" else "▶"
            visualizerView?.setAnimationStyle(getSharedPreferences(PREFS, MODE_PRIVATE).getString("animation_style", "spectrum") ?: "spectrum")
            visualizerView?.visibility = if (visualizerEnabled && isPlaying) View.VISIBLE else View.GONE
            visualizerView?.invalidate()
            deviceBanner?.apply {
                visibility = if (headsetConnected) View.VISIBLE else View.GONE
                text = if (headsetConnected) "♫  ${headsetName.ifBlank { "Auriculares conectados" }}" else ""
            }
            updateLyricsPanel(song)
            view.minimumHeight = dp(overlayHeightDp)
            val customPath = getSharedPreferences(PREFS, MODE_PRIVATE).getString("custom_background_path", null)
            if (customPath.isNullOrBlank()) view.background = backgroundShape
            backgroundShape?.cornerRadius = cornerRadiusFor(cornerStyle)
            backgroundShape?.setStroke(dp(1), Color.argb(if (glassEnabled) 42 else 24, 255, 255, 255))
            progress?.apply {
                visibility = if (expanded && durationMs > 0) View.VISIBLE else View.GONE
                if (durationMs > 0 && !isPressed) this.progress = ((positionMs.toDouble() / durationMs) * 1000).toInt().coerceIn(0, 1000)
            }
            expandedControls?.visibility = if (expanded) View.VISIBLE else View.GONE
            if (!expanded) {
                if (replyPendingIntent != null) notificationReply?.visibility = View.GONE
                if (replyPendingIntent != null) notificationReplyButton?.visibility = View.GONE
            }
            queuePreview?.apply {
                visibility = if (expanded && queueVisible) View.VISIBLE else View.GONE
                text = queueItems.take(3).mapIndexed { index, item -> "${index + 1}. ${item.title} · ${item.artist}" }.joinToString("\n").ifEmpty { "La cola está vacía" }
            }
            val lp = params ?: return
            val prefs = getSharedPreferences(PREFS, 0)
            val desiredWidth = if (expanded || headsetConnected) maxOf(320, prefs.getInt("width_dp", 260)) else prefs.getInt("width_dp", 260).coerceIn(190, 340)
            val screenMaxWidth = (resources.displayMetrics.widthPixels - dp(24)).coerceAtLeast(dp(190))
            lp.width = dp(desiredWidth).coerceAtMost(screenMaxWidth)
            lp.height = WindowManager.LayoutParams.WRAP_CONTENT
            if (Build.VERSION.SDK_INT >= 31) {
                lp.flags = if (glassEnabled) lp.flags or WindowManager.LayoutParams.FLAG_BLUR_BEHIND else lp.flags and WindowManager.LayoutParams.FLAG_BLUR_BEHIND.inv()
                lp.blurBehindRadius = if (glassEnabled) dp(28) else 0
            }
            lp.x = dp(prefs.getInt("offset_x_dp", 0).coerceIn(-120, 120))
            lp.y = dp(prefs.getInt("offset_y_dp", 0).coerceIn(0, 96))
            runCatching { wm.updateViewLayout(view, lp) }
            if (lastRenderedExpanded != expanded) {
                lastRenderedExpanded = expanded
                val target = if (expanded || headsetConnected) 1.025f else 1f
                val (damping, stiffness) = when (springProfile) {
                    "soft" -> 0.92f to 280f
                    "bouncy" -> 0.58f to 620f
                    else -> 0.78f to 460f
                }
                SpringAnimation(view, DynamicAnimation.SCALE_X, target).apply {
                    spring = SpringForce(target).apply { dampingRatio = damping; this.stiffness = stiffness }
                }.start()
                SpringAnimation(view, DynamicAnimation.SCALE_Y, target).apply {
                    spring = SpringForce(target).apply { dampingRatio = damping; this.stiffness = stiffness }
                }.start()
            }
        }
    
        private fun cornerRadiusFor(style: String): Float = when (style) {
            "rounded" -> dp(20).toFloat()
            "soft" -> dp(14).toFloat()
            "squircle" -> dp(32).toFloat()
            else -> dp(48).toFloat()
        }
    
        private fun performHaptic() {
            if (!hapticsEnabled) return
            val vibrator = getSystemService(VIBRATOR_SERVICE) as? Vibrator ?: return
            if (Build.VERSION.SDK_INT >= 26) {
                vibrator.vibrate(VibrationEffect.createOneShot(18, VibrationEffect.DEFAULT_AMPLITUDE))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(18)
            }
        }
    
        private fun updateLyricsPanel(song: Song?) {
            val panel = lyricPanel ?: return
            val scroll = lyricScroll ?: return
            if (!expanded || song == null || displayLyrics.isEmpty()) {
                scroll.visibility = View.GONE
                lastLyricIndex = -1
                return
            }
            val current = displayLyrics.indexOfLast { it.timeMs <= positionMs }.coerceAtLeast(0)
            if (current != lastLyricIndex) {
                val builder = SpannableStringBuilder()
                displayLyrics.forEachIndexed { index, line ->
                    if (builder.isNotEmpty()) builder.append("\n")
                    val from = builder.length
                    builder.append(line.text)
                    val color = when {
                        index == current -> Color.WHITE
                        index < current -> Color.argb(125, 205, 205, 218)
                        else -> Color.argb(190, 225, 225, 235)
                    }
                    builder.setSpan(ForegroundColorSpan(color), from, builder.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                    if (index == current) builder.setSpan(android.text.style.StyleSpan(Typeface.BOLD), from, builder.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                }
                panel.text = builder
                lastLyricIndex = current
                panel.post {
                    val layout = panel.layout ?: return@post
                    val lineTop = layout.getLineTop(current.coerceIn(0, layout.lineCount - 1))
                    scroll.smoothScrollTo(0, (lineTop - dp(58)).coerceAtLeast(0))
                }
            }
            scroll.visibility = View.VISIBLE
        }
    
        private fun updateAudioRoute() {
            val devices = audioManager?.getDevices(AudioManager.GET_DEVICES_OUTPUTS).orEmpty()
            val headset = devices.firstOrNull { device ->
                device.type == AudioDeviceInfo.TYPE_WIRED_HEADSET || device.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
                    device.type == AudioDeviceInfo.TYPE_USB_HEADSET || device.type == AudioDeviceInfo.TYPE_USB_DEVICE ||
                    device.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP || device.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                    (Build.VERSION.SDK_INT >= 31 && (device.type == AudioDeviceInfo.TYPE_BLE_HEADSET || device.type == AudioDeviceInfo.TYPE_BLE_SPEAKER))
            }
            val connected = headset != null
            val changed = connected != headsetConnected || (headset?.productName?.toString().orEmpty() != headsetName)
            headsetConnected = connected
            headsetName = headset?.productName?.toString()?.takeIf { it.isNotBlank() } ?: if (connected) "Auriculares conectados" else ""
            if (changed && root != null) {
                expanded = connected
                render()
                performHaptic()
            }
        }
    
        private fun configureVisualizer() {
            releaseVisualizer()
            if (!visualizerEnabled || !isPlaying || PlaybackService.audioSessionId <= 0) return
            if (ContextCompat.checkSelfPermission(this, android.Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) return
            runCatching {
                val effect = Visualizer(PlaybackService.audioSessionId)
                effect.captureSize = Visualizer.getCaptureSizeRange()[1].coerceAtMost(1024)
                effect.setDataCaptureListener(object : Visualizer.OnDataCaptureListener {
                    override fun onWaveFormDataCapture(v: Visualizer, waveform: ByteArray, samplingRate: Int) {
                        visualizerView?.setWaveform(waveform)
                    }
                    override fun onFftDataCapture(v: Visualizer, fft: ByteArray, samplingRate: Int) = Unit
                }, Visualizer.getMaxCaptureRate() / 2, true, false)
                effect.enabled = true
                visualizer = effect
            }
        }
    
        private fun releaseVisualizer() {
            runCatching { visualizer?.enabled = false }
            runCatching { visualizer?.release() }
            visualizer = null
        }
    
        private fun formatTime(ms: Long): String = "%d:%02d".format(ms / 60000, (ms / 1000) % 60)
        private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()
    
        private fun removeOverlay() { root?.let { runCatching { wm.removeView(it) } }; root = null; params = null }
        private fun createChannel() {
            if (Build.VERSION.SDK_INT >= 26) {
                val channel = NotificationChannel(CHANNEL_ID, "Lyra Dynamic", NotificationManager.IMPORTANCE_LOW)
                getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
                getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel(TIMER_CHANNEL_ID, "Lyra timers", NotificationManager.IMPORTANCE_HIGH)
                )
            }
        }
        private fun notification(): Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle("Lyra Dynamic está activo")
            .setContentText("Controles flotantes de Nali")
            .setOngoing(true).setPriority(NotificationCompat.PRIORITY_LOW).build()
    
        override fun onDestroy() {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) runCatching { audioManager?.unregisterAudioDeviceCallback(audioDeviceCallback) }
            runCatching { unregisterReceiver(notificationReceiver) }
            timerHandler.removeCallbacksAndMessages(null)
            releaseVisualizer()
            runCatching { lyraVoicePlayer?.release() }
            lyraVoicePlayer = null
            removeAssistantWindow()
            removeOverlay()
            scope.cancel()
            super.onDestroy()
        }
        override fun onBind(intent: Intent?): IBinder? = null
    
        companion object {
            const val ACTION_STOP = "com.pokke.music.lyra.STOP"
            const val ACTION_REFRESH = "com.pokke.music.lyra.REFRESH"
            const val ACTION_OPEN_ASSISTANT = "com.pokke.music.lyra.OPEN_ASSISTANT"
            const val ACTION_CLOSE_ASSISTANT = "com.pokke.music.lyra.CLOSE_ASSISTANT"
            const val VOICE_MIKU = "0941b46c8e654b4e8f2d67e2cad9e17b"
            const val VOICE_TETO = "0118a35dcb604837abe7961a43e13ba8"
            const val VOICE_IRUMA = "7a99b10146774a3093447380613ac87f"
            const val VOICE_RAPHTALIA = "d140545476384b3e9385f700bc797ce5"
            const val VOICE_HOSHINO = "9cc3fd9eaf7b4523a46183e2a165aaf4"
            const val VOICE_SIRI = "d4efcc49bf3b4e4da060b23f6d9e5a83"
            const val PREFS = "nali_lyra_dynamic"
            private const val CHANNEL_ID = "lyra_dynamic"
            private const val NOTIFICATION_ID = 7214
            private const val TIMER_NOTIFICATION_ID = 7215
            private const val TIMER_CHANNEL_ID = "lyra_timer_alerts"
        }
    }
