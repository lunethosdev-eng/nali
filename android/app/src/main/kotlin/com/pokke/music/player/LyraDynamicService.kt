    package com.pokke.music.player
    
    import android.app.Notification
    import android.app.NotificationChannel
    import android.app.NotificationManager
    import android.app.Service
    import android.content.Context
    import android.content.Intent
    import android.graphics.Color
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
    import android.widget.ProgressBar
    import android.widget.SeekBar
    import android.widget.LinearLayout
    import android.widget.FrameLayout
    import android.widget.ScrollView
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
        fun setWaveform(value: ByteArray) { samples = value.copyOf(); postInvalidateOnAnimation() }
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
                val wave = (dp(3) + amplitude * height * 0.44f).coerceAtMost(height * 0.48f)
                val left = i * slot + (slot - barWidth) / 2f
                paint.color = Color.argb((150 + amplitude * 105).toInt().coerceIn(0, 255), 220, 210, 255)
                canvas.drawRoundRect(RectF(left, center - wave, left + barWidth, center + wave), barWidth, barWidth, paint)
            }
        }
        private fun dp(value: Int) = (value * resources.displayMetrics.density).toFloat()
    }
    
    /** Floating Lyra surface. Playback remains owned exclusively by BitChord/PlayerController. */
    class LyraDynamicService : Service() {
        private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        private lateinit var wm: WindowManager
        private var root: LinearLayout? = null
        private var backgroundShape: GradientDrawable? = null
        private var chromaticBackground: LayerDrawable? = null
        private var title: TextView? = null
        private var artwork: ImageView? = null
        private var loadedCoverUrl: String? = null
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
        private var lastTap = 0L
    
        override fun onCreate() {
            super.onCreate()
            wm = getSystemService(WINDOW_SERVICE) as WindowManager
            createChannel()
            startForeground(NOTIFICATION_ID, notification())
            PlayerController.init(applicationContext)
            observePlayer()
            audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) audioManager?.registerAudioDeviceCallback(audioDeviceCallback, null)
            updateAudioRoute()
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
            visualizerEnabled = p.getBoolean("visualizer_enabled", false)
            hapticsEnabled = p.getBoolean("haptics_enabled", true)
            glassEnabled = p.getBoolean("glass_enabled", true)
            chromaticEnabled = p.getBoolean("chromatic_enabled", true)
            cornerStyle = p.getString("corner_style", "pill") ?: "pill"
            springProfile = p.getString("spring_profile", "expressive") ?: "expressive"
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
            val bg = GradientDrawable(
                GradientDrawable.Orientation.TL_BR,
                intArrayOf(Color.argb(if (glassEnabled) 198 else 244, 48, 48, 58), Color.argb(if (glassEnabled) 224 else 248, 12, 12, 18))
            ).apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = cornerRadiusFor(cornerStyle)
                setStroke(dp(1), Color.argb(if (glassEnabled) 110 else 55, 255, 255, 255))
            }
            val cyanEdge = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = cornerRadiusFor(cornerStyle)
                setColor(Color.TRANSPARENT)
                setStroke(dp(1), Color.argb(150, 75, 220, 255))
            }
            val redEdge = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = cornerRadiusFor(cornerStyle)
                setColor(Color.TRANSPARENT)
                setStroke(dp(1), Color.argb(130, 255, 95, 145))
            }
            val layered = LayerDrawable(arrayOf(bg, redEdge, cyanEdge)).apply {
                setLayerInset(1, dp(1), 0, 0, 0)
                setLayerInset(2, 0, 0, dp(1), 0)
            }
            chromaticBackground = layered
            val container = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER
                background = if (chromaticEnabled) layered else bg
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
            visualizerView = LyraVisualizerView(this).apply { visibility = View.GONE }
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
            val safeTop = if (Build.VERSION.SDK_INT >= 30) wm.currentWindowMetrics.windowInsets.displayCutout?.safeInsetTop ?: 0 else dp(24)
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
                        else if (!expanded) { expanded = true; performHaptic(); render() }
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
                                val alpha = if (glassEnabled) 198 else 244
                                backgroundShape?.setColors(intArrayOf(
                                    Color.argb(alpha, Color.red(color), Color.green(color), Color.blue(color)),
                                    Color.argb(235, 12, 12, 18)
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
            visualizerView?.visibility = if (visualizerEnabled && isPlaying) View.VISIBLE else View.GONE
            visualizerView?.invalidate()
            deviceBanner?.apply {
                visibility = if (headsetConnected) View.VISIBLE else View.GONE
                text = if (headsetConnected) "♫  ${headsetName.ifBlank { "Auriculares conectados" }}" else ""
            }
            updateLyricsPanel(song)
            view.minimumHeight = dp(overlayHeightDp)
            view.background = if (chromaticEnabled) chromaticBackground else backgroundShape
            backgroundShape?.cornerRadius = cornerRadiusFor(cornerStyle)
            (chromaticBackground?.getDrawable(1) as? GradientDrawable)?.cornerRadius = cornerRadiusFor(cornerStyle)
            (chromaticBackground?.getDrawable(2) as? GradientDrawable)?.cornerRadius = cornerRadiusFor(cornerStyle)
            backgroundShape?.setStroke(dp(1), Color.argb(if (glassEnabled) 110 else 55, 255, 255, 255))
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
            val safeTop = if (Build.VERSION.SDK_INT >= 30) wm.currentWindowMetrics.windowInsets.displayCutout?.safeInsetTop ?: 0 else dp(24)
            val desiredWidth = if (expanded || headsetConnected) maxOf(320, prefs.getInt("width_dp", 260)) else prefs.getInt("width_dp", 260).coerceIn(190, 340)
            val screenMaxWidth = (resources.displayMetrics.widthPixels - dp(24)).coerceAtLeast(dp(190))
            lp.width = dp(desiredWidth).coerceAtMost(screenMaxWidth)
            lp.height = WindowManager.LayoutParams.WRAP_CONTENT
            if (Build.VERSION.SDK_INT >= 31) {
                lp.flags = if (glassEnabled) lp.flags or WindowManager.LayoutParams.FLAG_BLUR_BEHIND else lp.flags and WindowManager.LayoutParams.FLAG_BLUR_BEHIND.inv()
                lp.blurBehindRadius = if (glassEnabled) dp(28) else 0
            }
            lp.x = dp(prefs.getInt("offset_x_dp", 0).coerceIn(-120, 120))
            lp.y = maxOf(safeTop, dp(8)) + dp(prefs.getInt("offset_y_dp", 0).coerceIn(0, 180))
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
            }
        }
        private fun notification(): Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle("Lyra Dynamic está activo")
            .setContentText("Controles flotantes de Nali")
            .setOngoing(true).setPriority(NotificationCompat.PRIORITY_LOW).build()
    
        override fun onDestroy() {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) runCatching { audioManager?.unregisterAudioDeviceCallback(audioDeviceCallback) }
            releaseVisualizer()
            removeOverlay()
            scope.cancel()
            super.onDestroy()
        }
        override fun onBind(intent: Intent?): IBinder? = null
    
        companion object {
            const val ACTION_STOP = "com.pokke.music.lyra.STOP"
            const val ACTION_REFRESH = "com.pokke.music.lyra.REFRESH"
            const val PREFS = "nali_lyra_dynamic"
            private const val CHANNEL_ID = "lyra_dynamic"
            private const val NOTIFICATION_ID = 7214
        }
    }
