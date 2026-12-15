package com.pokke.music.player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.RemoteInput
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.GradientDrawable
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.audiofx.Visualizer
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.provider.AlarmClock
import android.provider.CalendarContract
import android.provider.Settings
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.palette.graphics.Palette
import com.pokke.music.data.lyrics.PokkeLyricsRepository
import com.pokke.music.data.model.LyricLine
import com.pokke.music.data.model.Song
import com.pokke.music.player.lyra.LyraAssistantInfo
import com.pokke.music.player.lyra.LyraAssistantPhase
import com.pokke.music.player.lyra.LyraFrame
import com.pokke.music.player.lyra.LyraGeometry
import com.pokke.music.player.lyra.LyraGeometryConfig
import com.pokke.music.player.lyra.LyraIdleStyle
import com.pokke.music.player.lyra.LyraIslandController
import com.pokke.music.player.lyra.LyraIslandListener
import com.pokke.music.player.lyra.LyraIslandView
import com.pokke.music.player.lyra.LyraMedia
import com.pokke.music.player.lyra.LyraNotificationInfo
import com.pokke.music.player.lyra.LyraQueueItem
import com.pokke.music.player.lyra.LyraPainters
import com.pokke.music.player.lyra.LyraSnapshot
import com.pokke.music.player.lyra.LyraState
import com.pokke.music.player.lyra.LyraTimerInfo
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale
import kotlin.math.max
import kotlin.math.min
import java.util.concurrent.TimeUnit

/**
 * Lyra Dynamic — foreground service.
 *
 * The window is now a single full-width, transparent, cutout-aware surface hosting a
 * [LyraIslandView]. All shape, motion and content decisions live in the `lyra` package;
 * this class only feeds it state and forwards its callbacks back into Nali's existing
 * subsystems (player, timers, notifications, assistant, AI router, Fish Audio TTS).
 *
 * The Flutter MethodChannel contract is untouched: every preference key and every
 * action name that `lib/services/lyra_dynamic_service.dart` writes is still honoured.
 */
class LyraDynamicService : Service(), LyraIslandListener {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var wm: WindowManager

    // ---------------------------------------------------------------- island

    private var islandView: LyraIslandView? = null
    private var geometry: LyraGeometry? = null
    private var params: WindowManager.LayoutParams? = null

    /** Last window box actually pushed to WindowManager, so we do not relayout every tick. */
    private var lastBoundsLeft = Int.MIN_VALUE
    private var lastBlurRadiusPx = -1
    private var boundsApplied = false
    private val controller = LyraIslandController()

    private var media: LyraMedia = LyraMedia()
    private var timerInfo: LyraTimerInfo = LyraTimerInfo()
    private var notificationInfo: LyraNotificationInfo = LyraNotificationInfo()
    private var assistantInfo: LyraAssistantInfo = LyraAssistantInfo()
    private var toastTitle = ""
    private var toastText = ""
    private var toastIcon: Bitmap? = null

    private var notificationVisibleUntil = 0L
    private var toastVisibleUntil = 0L
    private var lastStateChangeAt = 0L

    /** Bumped on every user gesture so the sticky expand intent can expire on inactivity. */
    private var lastInteractionAt = 0L

    /**
     * Re-resolves the state once the sticky expand intent has expired. Without it the island
     * would only collapse on the next playback tick, which never comes while paused.
     */
    private val autoCollapseCheck = Runnable { render() }

    private fun noteInteraction() {
        lastInteractionAt = System.currentTimeMillis()
        timerHandler.removeCallbacks(autoCollapseCheck)
        timerHandler.postDelayed(autoCollapseCheck, controller.autoCollapseMs + 250L)
    }

    private var lyricsVisible = false

    private val levels = FloatArray(LyraIslandView.VISUALIZER_BARS) { 0.12f }
    private var artworkBitmap: Bitmap? = null
    private var loadedCoverUrl: String? = null
    private var accentColor = 0xFF7C5CFF.toInt()
    private var accentSecondary = 0xFF38E1C4.toInt()

    // -------------------------------------------------------------- player

    private var currentSong: Song? = null
    private var displayLyrics: List<LyricLine> = emptyList()
    private var lyricsSongId: String? = null
    private var isPlaying = false
    private var positionMs = 0L
    private var durationMs = 0L
    private var queueItems: List<Song> = emptyList()
    private var currentQueueIndex: Int = 0
    private val queueArtwork = LinkedHashMap<String, Bitmap>()
    private val pendingQueueArtwork = HashSet<String>()
    private var queueVisible = false

    // ------------------------------------------------------------- options

    private var alwaysVisible = false
    /** True while the main Nali activity is resumed. Island stays HIDDEN (except assistant). */
    private var appInForeground = false
    private var showRemaining = false
    private var showLiveLyrics = false
    private var visualizerEnabled = false
    private var hapticsEnabled = true
    private var glassEnabled = true
    private var chromaticEnabled = true
    private var hideInLandscape = false
    private var cornerStyle = "pill"
    private var springProfile = "expressive"
    private var overlayHeightDp = 64
    private var idleStyle = "camera"

    /** Extra appearance settings that used to be persisted but never applied. */
    private var reduceMotionPref = false
    private var glassIntensity = 1f
    private var animationStyle = "spectrum"
    private var backgroundPreset = "midnight"
    private var accentOverride = 0

    // ------------------------------------------------------- notifications

    private var replyPendingIntent: PendingIntent? = null
    private var replyRemoteInputs: Array<RemoteInput>? = null
    private var notificationReply: EditText? = null
    private var hasNotification = false

    private val notificationReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val notification = if (Build.VERSION.SDK_INT >= 33) {
                intent?.getParcelableExtra("notification", Notification::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent?.getParcelableExtra("notification") as? Notification
            }
            val pkg = intent?.getStringExtra("package").orEmpty()
            if (notification != null) showIncomingNotification(notification, pkg)
        }
    }

    // ---------------------------------------------------------------- timer

    private var timerEndAt = 0L
    private var timerTotalMs = 0L
    private val timerHandler = Handler(Looper.getMainLooper())
    private val timerTick = object : Runnable { override fun run() { updateTimerDisplay() } }

    // ------------------------------------------------------------ assistant

    /**
     * The assistant is no longer a separate overlay window: it lives inside the
     * island, so all we track is whether it is on screen plus its current phase.
     */
    private var assistantVisible = false
    private var assistantRecognizer: SpeechRecognizer? = null
    private var assistantHistory = JSONArray()
    private var assistantBusy = false
    private val assistantHttp = OkHttpClient.Builder().callTimeout(40, TimeUnit.SECONDS).build()
    private var lyraVoicePlayer: MediaPlayer? = null

    // ------------------------------------------------------------ visualizer

    private var visualizer: Visualizer? = null

    // ----------------------------------------------------------- audio route

    private var headsetConnected = false
    private var headsetName = ""
    private var audioManager: AudioManager? = null
    private val audioDeviceCallback = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>) = updateAudioRoute()
        override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>) = updateAudioRoute()
    }

    // ------------------------------------------------------------ lifecycle

    override fun onCreate() {
        super.onCreate()
        wm = getSystemService(WINDOW_SERVICE) as WindowManager
        createChannel()
        startForeground(NOTIFICATION_ID, notification())
        restorePersistentTimer()
        PlayerController.init(applicationContext)
        observePlayer()
        audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            audioManager?.registerAudioDeviceCallback(audioDeviceCallback, null)
        }
        updateAudioRoute()
        runCatching {
            ContextCompat.registerReceiver(
                this, notificationReceiver,
                IntentFilter("com.pokke.music.lyra.NOTIFICATION"),
                ContextCompat.RECEIVER_NOT_EXPORTED
            )
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                getSharedPreferences(PREFS, MODE_PRIVATE).edit().putBoolean("enabled", false).apply()
                removeOverlay()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_REFRESH -> { readOptions(); rebuildGeometry(); render() }
            ACTION_OPEN_ASSISTANT -> showAssistant()
            ACTION_CLOSE_ASSISTANT -> dismissAssistant()
            ACTION_APP_FOREGROUND -> {
                appInForeground = true
                render()
            }
            ACTION_APP_BACKGROUND -> {
                appInForeground = false
                render()
            }
        }
        if (!Settings.canDrawOverlays(this)) { stopSelf(); return START_NOT_STICKY }
        readOptions()
        ensureOverlay()
        render()
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (::wm.isInitialized && islandView != null) {
            if (!hideInLandscape || newConfig.orientation != Configuration.ORIENTATION_LANDSCAPE) {
                rebuildGeometry()
            }
            render()
        }
    }

    override fun onDestroy() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            runCatching { audioManager?.unregisterAudioDeviceCallback(audioDeviceCallback) }
        }
        runCatching { unregisterReceiver(notificationReceiver) }
        timerHandler.removeCallbacksAndMessages(null)
        releaseVisualizer()
        runCatching { lyraVoicePlayer?.release() }
        lyraVoicePlayer = null
        dismissAssistant()
        removeOverlay()
        scope.cancel()
        super.onDestroy()
    }

    // -------------------------------------------------------------- options

    private fun readOptions() {
        val p = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        alwaysVisible = p.getBoolean("always_visible", false)
        showRemaining = p.getBoolean("show_remaining", false)
        showLiveLyrics = p.getBoolean("show_live_lyrics", false)
        visualizerEnabled = p.getBoolean("visualizer_enabled", false)
        hapticsEnabled = p.getBoolean("haptics_enabled", true)
        glassEnabled = p.getBoolean("glass_enabled", true)
        chromaticEnabled = p.getBoolean("chromatic_enabled", true)
        hideInLandscape = p.getBoolean("hide_in_landscape", false)
        cornerStyle = p.getString("corner_style", "pill") ?: "pill"
        springProfile = p.getString("spring_profile", "expressive") ?: "expressive"
        overlayHeightDp = p.getInt("height_dp", 64).coerceIn(36, 112)
        idleStyle = p.getString("idle_style", "camera") ?: "camera"

        // Appearance settings that the Flutter panel has always written but the overlay
        // previously ignored. Wiring them here is what makes the Lyra Dynamic category real.
        reduceMotionPref = p.getBoolean("reduce_motion", false)
        glassIntensity = p.getFloat("glass_intensity", 1f).coerceIn(0.15f, 1f)
        animationStyle = p.getString("animation_style", "spectrum") ?: "spectrum"
        backgroundPreset = p.getString("background_preset", "midnight") ?: "midnight"
        accentOverride = parseColor(p.getString("accent_color", "").orEmpty())

        applyAppearance()
        configureVisualizer()
    }

    /** Pushes every appearance preference into the view and the painter singleton. */
    private fun applyAppearance() {
        LyraPainters.glassIntensity = glassIntensity
        LyraPainters.backgroundPreset = backgroundPreset
        LyraPainters.visualizerStyle = animationStyle

        islandView?.apply {
            this.glassEnabled = this@LyraDynamicService.glassEnabled
            this.hapticsEnabled = this@LyraDynamicService.hapticsEnabled
            this.glassIntensity = this@LyraDynamicService.glassIntensity
            this.backgroundPreset = this@LyraDynamicService.backgroundPreset
            this.springProfile = this@LyraDynamicService.springProfile
            this.reduceMotion = reduceMotionEnabled() || this@LyraDynamicService.reduceMotionPref
        }
    }

    /** Parses `#RRGGBB` / `#AARRGGBB`; returns 0 when the user has not picked a colour. */
    private fun parseColor(raw: String): Int {
        val hex = raw.trim().removePrefix("#")
        if (hex.isEmpty()) return 0
        return runCatching {
            val value = hex.toLong(16)
            when (hex.length) {
                6 -> (0xFF000000L or value).toInt()
                8 -> value.toInt()
                else -> 0
            }
        }.getOrDefault(0)
    }

    /** Blends [color] towards white by [amount], used to derive the secondary accent. */
    private fun lighten(color: Int, amount: Float): Int {
        val r = (Color.red(color) + (255 - Color.red(color)) * amount).toInt().coerceIn(0, 255)
        val g = (Color.green(color) + (255 - Color.green(color)) * amount).toInt().coerceIn(0, 255)
        val b = (Color.blue(color) + (255 - Color.blue(color)) * amount).toInt().coerceIn(0, 255)
        return Color.argb(255, r, g, b)
    }

    private fun reduceMotionEnabled(): Boolean = runCatching {
        Settings.Global.getFloat(contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
    }.getOrDefault(false)

    private fun buildConfig(): LyraGeometryConfig {
        val p = getSharedPreferences(PREFS, MODE_PRIVATE)
        val heightDp = p.getInt("height_dp", 64).coerceIn(32, 160)
        val widthDp = p.getInt("width_dp", 0).coerceIn(0, 440)
        return LyraGeometryConfig(
            offsetXPx = dp(p.getInt("offset_x_dp", 0).coerceIn(-120, 120)).toFloat(),
            offsetYPx = dp(p.getInt("offset_y_dp", 0).coerceIn(0, 96)).toFloat(),
            cameraPaddingDp = 1.5f,
            idleStyle = when (idleStyle) {
                "pill" -> LyraIdleStyle.PILL
                "hidden" -> LyraIdleStyle.HIDDEN
                else -> LyraIdleStyle.CAMERA
            },
            // 0 = auto. User slider writes real values so the dimensions panel finally works.
            compactHeightDp = if (heightDp > 0) heightDp.toFloat() else 0f,
            compactWidthDp = if (widthDp > 0) widthDp.toFloat() else 0f,
            expandedMaxWidthDp = 0f,
            expandedHeightDp = 168f,
            cornerRoundness = when (cornerStyle) {
                "squircle" -> 1f
                "rounded" -> 0.6f
                "soft" -> 0.3f
                else -> 0f
            },
            touchExtensionDp = 18f,
            edgeMarginDp = 10f
        )
    }

    private fun rebuildGeometry() {
        val view = islandView ?: return
        val nextGeometry = LyraGeometry.fromContext(this, buildConfig())
        geometry = nextGeometry
        // Keep the existing overlay/view alive. Settings changes update its geometry in place,
        // preserving the player, assistant session and the current spring transition.
        view.geometry = nextGeometry
        view.requestLayout()
        view.invalidate()
        boundsApplied = false
        lastBlurRadiusPx = -1
        applyWindowLayout(controller.state, controller.state)
        render()
    }

    // --------------------------------------------------------------- overlay

    private fun ensureOverlay() {
        if (islandView != null) return
        try {
            val geo = LyraGeometry.fromContext(this, buildConfig())
            geometry = geo
            val view = LyraIslandView(this, geo, controller).apply {
                listener = this@LyraDynamicService
            }
            val lp = WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                    WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                    WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED or
                    WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH,
                PixelFormat.TRANSLUCENT
            ).apply {
                gravity = Gravity.TOP or Gravity.START
                x = 0
                y = 0
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    layoutInDisplayCutoutMode =
                        WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
                }
            }
            islandView = view
            params = lp
            applyAppearance()
            wm.addView(view, lp)
            boundsApplied = false
        } catch (error: Throwable) {
            android.util.Log.e("LyraDynamic", "Unable to create overlay", error)
            islandView = null
            params = null
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
    }

    private fun removeOverlay() {
        islandView?.let { runCatching { wm.removeView(it) } }
        islandView = null
        params = null
    }

    private fun frameFor(state: LyraState): LyraFrame {
        val geo = geometry ?: return LyraFrame.Zero
        return when (state) {
            LyraState.HIDDEN -> geo.compactFrame()
            LyraState.IDLE -> geo.idleFrame()
            LyraState.COMPACT -> geo.compactFrame()
            LyraState.EXPANDED -> if (queueVisible) geo.queueFrame((queueItems.size - currentQueueIndex - 1).coerceAtLeast(0)) else geo.expandedFrame()
            LyraState.SPLIT -> geo.splitFrame()
            LyraState.TOAST -> geo.toastFrame()
        }
    }

    /**
     * Sizes the overlay window to the island footprint instead of the whole screen.
     *
     * `WindowManager.LayoutParams.setTouchableRegion` is a @hide API, so the only public way to
     * keep the status bar clickable next to the pill is to make the window itself small. The
     * window therefore tracks the union of the outgoing and incoming frames, which guarantees the
     * shape is never clipped mid-morph, and slides horizontally with the island.
     */
    private fun applyWindowLayout(state: LyraState, previous: LyraState) {
        val lp = params ?: return
        val view = islandView ?: return
        val geo = geometry ?: return

        val next = frameFor(state)
        val prev = frameFor(previous)
        val unionLeft = min(next.left, prev.left)
        val unionRight = max(next.right, prev.right)
        val unionBottom = max(next.bottom, prev.bottom)

        // Room for the ambient shadow and the accent glow, which spill past the shape.
        val pad = geo.dp(30f)

        val left = (unionLeft - pad).toInt().coerceAtLeast(0)
        val right = (unionRight + pad).toInt()
        val width = (right - left).coerceAtLeast(geo.dp(48f).toInt())
        val height = (unionBottom + pad).toInt().coerceAtLeast(geo.dp(60f).toInt())

        // A hidden island must not eat taps: the window keeps its bounds but stops being touchable.
        val wantTouchable = controller.isInteractive()
        val isTouchable = (lp.flags and WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE) == 0
        val flagsChanged = wantTouchable != isTouchable
        // Android 12+ can blur the actual content behind an application overlay.
        // This is the real backdrop blur; the view's restrained tint shader only
        // supplies the lower chromatic glass tint and never substitutes for blur.
        val wantsBackdropBlur = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && glassEnabled &&
            (state == LyraState.EXPANDED || state == LyraState.SPLIT)
        val blurRadiusPx = if (wantsBackdropBlur) geo.dp(30f).toInt().coerceAtLeast(1) else 0
        val blurChanged = blurRadiusPx != lastBlurRadiusPx

        // render() runs on every playback tick; relayout only when geometry, touchability,
        // or the actual system backdrop-blur state changes.
        if (!flagsChanged && !blurChanged && left == lastBoundsLeft && width == lp.width &&
            height == lp.height && boundsApplied
        ) {
            return
        }

        lastBoundsLeft = left
        boundsApplied = true

        lp.flags = if (wantTouchable) {
            lp.flags and WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE.inv()
        } else {
            lp.flags or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            runCatching { lp.setBlurBehindRadius(blurRadiusPx) }
            lastBlurRadiusPx = blurRadiusPx
        }

        view.originX = left.toFloat()
        lp.width = width
        lp.height = height
        lp.x = left
        lp.y = 0

        runCatching { wm.updateViewLayout(view, lp) }
    }

    // ---------------------------------------------------------------- player

    private fun observePlayer() {
        scope.launch {
            PlayerController.currentSong.collectLatest { song ->
                currentSong = song
                if (song == null) {
                    displayLyrics = emptyList(); lyricsSongId = null
                } else if (lyricsSongId != song.id) {
                    lyricsSongId = song.id
                    displayLyrics = song.lyrics
                    if (displayLyrics.isEmpty()) {
                        val loaded = runCatching {
                            PokkeLyricsRepository.load(applicationContext, song)?.lines.orEmpty()
                        }.getOrDefault(emptyList())
                        if (currentSong?.id == song.id) { displayLyrics = loaded; render() }
                    }
                }
                render()
            }
        }
        scope.launch { PlayerController.isPlaying.collectLatest { isPlaying = it; configureVisualizer(); render() } }
        scope.launch {
            PlayerController.positionMs.collectLatest {
                positionMs = it
                if (visualizerEnabled && isPlaying && visualizer == null) configureVisualizer()
                render()
            }
        }
        scope.launch { PlayerController.durationMs.collectLatest { durationMs = it; render() } }
        scope.launch { PlayerController.queue.collectLatest { queueItems = it; render() } }
        scope.launch { PlayerController.currentIndex.collectLatest { currentQueueIndex = it; render() } }
    }

    // ---------------------------------------------------------------- render

    private fun render() {
        val view = islandView ?: return
        val landscape = resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        if (hideInLandscape && landscape) {
            view.visibility = View.GONE
            return
        } else if (view.visibility != View.VISIBLE) {
            view.visibility = View.VISIBLE
        }

        val cover = currentSong?.displayCoverUrl
        if (cover != loadedCoverUrl) {
            loadedCoverUrl = cover
            artworkBitmap = null
            if (!cover.isNullOrBlank()) loadArtwork(cover)
        }

        val lyricLine = if (showLiveLyrics && displayLyrics.isNotEmpty()) {
            val index = displayLyrics.indexOfLast { it.timeMs <= positionMs }
            if (index >= 0) {
                val active = displayLyrics[index]
                val nextAt = displayLyrics.getOrNull(index + 1)?.timeMs
                    ?: (active.timeMs + 3_800L)
                val span = (nextAt - active.timeMs).coerceAtLeast(500L)
                val progress = ((positionMs - active.timeMs).toFloat() / span).coerceIn(0f, 1f)
                val visibleChars = (active.text.length * progress).toInt().coerceIn(1, active.text.length)
                active.text.take(visibleChars)
            } else null
        } else null

        media = LyraMedia(
            title = currentSong?.title.orEmpty(),
            artist = (lyricLine ?: currentSong?.artist.orEmpty()) +
                if (showRemaining && durationMs > 0) " · -${formatTime(durationMs - positionMs)}" else "",
            artwork = artworkBitmap,
            isPlaying = isPlaying,
            positionMs = positionMs,
            durationMs = durationMs,
            accent = if (accentOverride != 0) accentOverride else accentColor,
            accentSecondary = if (accentOverride != 0) lighten(accentOverride, 0.45f) else accentSecondary
        )
        view.media = media
        view.timer = timerInfo
        view.notification = notificationInfo
        view.assistant = assistantInfo
        view.toastTitle = toastTitle
        view.toastText = toastText
        view.toastIcon = toastIcon
        val upcomingSongs = queueItems.drop((currentQueueIndex + 1).coerceAtMost(queueItems.size))
        view.queue = upcomingSongs.map { song ->
            val coverUrl = song.displayCoverUrl
            if (!coverUrl.isNullOrBlank() && !queueArtwork.containsKey(song.id) && pendingQueueArtwork.add(song.id)) {
                loadQueueArtwork(song.id, coverUrl)
            }
            LyraQueueItem(song.title, song.artist, queueArtwork[song.id])
        }

        val now = System.currentTimeMillis()
        val snapshot = LyraSnapshot(
            alwaysVisible = alwaysVisible,
            musicAvailable = currentSong != null,
            musicPlaying = isPlaying,
            timerActive = timerEndAt > now,
            timerRemainingMs = (timerEndAt - now).coerceAtLeast(0L),
            notificationVisible = now < notificationVisibleUntil || hasNotification,
            assistantVisible = assistantVisible,
            queueVisible = queueVisible,
            toastVisible = now < toastVisibleUntil,
            lyricsVisible = lyricsVisible,
            appInForeground = appInForeground,
            lastStateChangeAt = lastStateChangeAt,
            lastInteractionAt = lastInteractionAt
        )
        val transition = controller.resolve(snapshot)
        if (transition.changed) lastStateChangeAt = now
        view.applyTransition(transition)
        applyWindowLayout(transition.next, transition.previous)
    }


    /** Load every queued track cover independently; the player queue remains the source of truth. */
    private fun loadQueueArtwork(songId: String, url: String) {
        val request = coil.request.ImageRequest.Builder(this)
            .data(url)
            .allowHardware(false)
            .size(96, 96)
            .target(
                onSuccess = { drawable ->
                    val bitmap = (drawable as? BitmapDrawable)?.bitmap
                    pendingQueueArtwork.remove(songId)
                    if (bitmap != null) {
                        queueArtwork[songId] = bitmap
                        // Bound the cache so long listening sessions cannot grow it forever.
                        while (queueArtwork.size > 80) queueArtwork.remove(queueArtwork.keys.first())
                        render()
                    }
                },
                onError = { pendingQueueArtwork.remove(songId) }
            )
            .build()
        runCatching { coil.Coil.imageLoader(this).enqueue(request) }
            .onFailure { pendingQueueArtwork.remove(songId) }
    }

    private fun loadArtwork(url: String) {
        val request = coil.request.ImageRequest.Builder(this)
            .data(url)
            .allowHardware(false)
            .size(192, 192)
            .target(
                onSuccess = { drawable ->
                    val bitmap = (drawable as? BitmapDrawable)?.bitmap ?: return@target
                    artworkBitmap = bitmap
                    runCatching {
                        val palette = Palette.from(bitmap).generate()
                        val swatch = palette.darkVibrantSwatch ?: palette.vibrantSwatch ?: palette.mutedSwatch
                        if (swatch != null) {
                            accentColor = swatch.rgb
                            accentSecondary = palette.lightVibrantSwatch?.rgb ?: swatch.titleTextColor
                        }
                    }
                    render()
                },
                onError = { artworkBitmap = null }
            )
            .build()
        runCatching { coil.Coil.imageLoader(this).enqueue(request) }
    }

    // -------------------------------------------------------- island callbacks

    override fun onToggle(expanded: Boolean) {
        noteInteraction()
        if (expanded) controller.requestExpand() else controller.requestCollapse()
        render()
    }

    override fun onPlayPause() {
        noteInteraction()
        PlayerController.togglePlayPause()
    }

    override fun onNext() {
        noteInteraction()
        PlayerController.playNext()
    }

    override fun onPrevious() {
        noteInteraction()
        PlayerController.playPrevious()
    }

    override fun onSeek(fraction: Float) {
        noteInteraction()
        if (durationMs > 0) PlayerController.seekTo((durationMs * fraction).toLong())
    }

    override fun onSwipeUp() {
        noteInteraction()
        if (controller.state == LyraState.EXPANDED && !queueVisible) {
            queueVisible = true
            render()
        }
    }

    override fun onSwipeDown() {
        noteInteraction()
        if (queueVisible) { queueVisible = false; render() }
    }

    override fun onLongPress() {
        noteInteraction()
        val p = getSharedPreferences(PREFS, MODE_PRIVATE)
        when (p.getString("gesture_hold", "collapse")) {
            "assistant" -> showAssistant()
            "play_pause" -> PlayerController.togglePlayPause()
            else -> { controller.requestCollapse(); render() }
        }
    }

    override fun onSongTimerTap() {
        noteInteraction()
        controller.requestExpand()
        render()
    }

    override fun onSystemTimerTap() {
        noteInteraction()
        try {
            startActivity(
                Intent(AlarmClock.ACTION_SET_TIMER).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            )
        } catch (_: Exception) {
            // Some Android builds do not provide a clock app; keep the island responsive.
            controller.requestExpand()
            render()
        }
    }

    override fun onAssistantTap() {
        noteInteraction()
        val p = getSharedPreferences(PREFS, MODE_PRIVATE)
        when (p.getString("gesture_double", "assistant")) {
            "play_pause" -> PlayerController.togglePlayPause()
            "expand" -> { controller.requestExpand(); render() }
            else -> showAssistant()
        }
    }

    /**
     * Fired from inside [LyraIslandView.applyTransition]. The window bounds are re-applied by
     * [render] right after, so there is nothing to do here beyond keeping the hook for future use.
     */
    override fun onStateChanged(state: LyraState) = Unit

    override fun onHaptic(kind: Int) = performHaptic()

    // ---------------------------------------------------------------- timer

    private fun restorePersistentTimer() {
        val savedEnd = getSharedPreferences(PREFS, MODE_PRIVATE).getLong("timer_end_at", 0L)
        if (savedEnd <= 0L) return
        timerEndAt = savedEnd
        timerTotalMs = getSharedPreferences(PREFS, MODE_PRIVATE).getLong("timer_total_ms", 0L)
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
        getSharedPreferences(PREFS, MODE_PRIVATE).edit()
            .remove("timer_end_at").remove("timer_total_ms").apply()
        LyraTimerScheduler.cancel(this)
        timerInfo = LyraTimerInfo(0L, 0L, "Timer")
        toastTitle = "Temporizador terminado"
        toastText = "Tu temporizador ha terminado."
        toastVisibleUntil = System.currentTimeMillis() + 5_000L
        hasNotification = true
        performHaptic()
        render()
        val manager = getSystemService(NotificationManager::class.java)
        manager.notify(
            TIMER_NOTIFICATION_ID,
            NotificationCompat.Builder(this, TIMER_CHANNEL_ID)
                .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
                .setContentTitle("Lyra · Temporizador terminado")
                .setContentText("Tu temporizador ha terminado.")
                .setAutoCancel(true)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .build()
        )
    }

    private fun updateTimerDisplay() {
        if (timerEndAt <= 0L) return
        val remainingMs = (timerEndAt - System.currentTimeMillis()).coerceAtLeast(0L)
        timerInfo = LyraTimerInfo(
            remainingMs = remainingMs,
            totalMs = if (timerTotalMs > 0) timerTotalMs else remainingMs,
            label = "Temporizador del sistema"
        )
        render()
        if (remainingMs <= 0L) {
            finishPersistentTimer()
            return
        }
        timerHandler.postDelayed(timerTick, 1000L)
    }

    // --------------------------------------------------------- notifications

    private fun showIncomingNotification(notification: Notification, sourcePackage: String = "") {
        val extras = notification.extras ?: return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        val text = extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()
            ?: extras.getCharSequence(Notification.EXTRA_TEXT)?.toString().orEmpty()
        if (title.isBlank() && text.isBlank()) return

        val appLabel = runCatching {
            if (sourcePackage.isBlank()) return@runCatching ""
            packageManager.getApplicationLabel(packageManager.getApplicationInfo(sourcePackage, 0)).toString()
        }.getOrDefault("")

        notificationInfo = LyraNotificationInfo(appLabel = appLabel, title = title, text = text)
        notificationVisibleUntil = System.currentTimeMillis() + 7_000L
        hasNotification = true

        val action = notification.actions?.firstOrNull { it.remoteInputs?.isNotEmpty() == true }
        replyPendingIntent = action?.actionIntent
        replyRemoteInputs = action?.remoteInputs

        render()
        performHaptic()
    }

    private fun sendNotificationReply(message: String) {
        val pending = replyPendingIntent ?: return
        val inputs = replyRemoteInputs ?: return
        if (message.isBlank()) return
        val fillIn = Intent()
        val results = Bundle().apply { inputs.forEach { putCharSequence(it.resultKey, message) } }
        RemoteInput.addResultsToIntent(inputs, fillIn, results)
        runCatching { pending.send(this, 0, fillIn) }
            .onSuccess {
                notificationInfo = notificationInfo.copy(text = "Respuesta enviada")
                replyPendingIntent = null
                replyRemoteInputs = null
                render()
            }
            .onFailure {
                notificationInfo = notificationInfo.copy(text = "Esta aplicación no permitió enviar la respuesta.")
                render()
            }
    }

    // ------------------------------------------------------------ assistant

    /**
     * Brings the in-island assistant on screen.
     *
     * There is deliberately **no second window** here. Setting [assistantVisible]
     * makes the controller promote the island to EXPANDED with ASSISTANT content,
     * so the orb grows out of the same surface that shows the music — exactly how
     * Siri behaves inside the Dynamic Island. The whole thing is one continuous
     * morph instead of a dialog appearing on top of the screen.
     */
    private fun showAssistant() {
        if (assistantVisible) {
            // Already on screen: a second trigger simply re-opens the microphone.
            startAssistantListening()
            return
        }
        assistantVisible = true
        assistantInfo = LyraAssistantInfo(phase = LyraAssistantPhase.IDLE)
        noteInteraction()
        render()
        performHaptic()
        startAssistantListening()
    }

    /** Collapses the assistant back into the island without leaving a window behind. */
    private fun dismissAssistant() {
        assistantRecognizer?.cancel()
        assistantRecognizer?.destroy()
        assistantRecognizer = null
        assistantVisible = false
        assistantBusy = false
        assistantInfo = LyraAssistantInfo(phase = LyraAssistantPhase.IDLE)
        noteInteraction()
        render()
    }

    /**
     * Opens the microphone and streams the recognition state straight into the
     * island's particle orb. Every callback maps to a [LyraAssistantPhase], so the
     * orb's arrangement always tells the user what is happening.
     */
    private fun startAssistantListening() {
        if (assistantBusy) return
        if (ContextCompat.checkSelfPermission(this, android.Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            assistantInfo = LyraAssistantInfo(
                phase = LyraAssistantPhase.ANSWER,
                statusLabel = "Sin micrófono",
                reply = "Concede el permiso del micrófono desde Nali."
            )
            render()
            return
        }
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            assistantInfo = LyraAssistantInfo(
                phase = LyraAssistantPhase.ANSWER,
                statusLabel = "Sin voz",
                reply = "El reconocimiento de voz no está disponible."
            )
            render()
            return
        }
        runCatching {
            assistantInfo = LyraAssistantInfo(phase = LyraAssistantPhase.LISTENING, level = 0f)
            render()
            assistantRecognizer?.destroy()
            assistantRecognizer = SpeechRecognizer.createSpeechRecognizer(applicationContext).also { recognizer ->
                recognizer.setRecognitionListener(object : RecognitionListener {
                    override fun onReadyForSpeech(params: Bundle?) {
                        assistantInfo = assistantInfo.copy(
                            phase = LyraAssistantPhase.LISTENING,
                            statusLabel = "Te escucho…"
                        )
                        render()
                    }

                    override fun onBeginningOfSpeech() {
                        assistantInfo = assistantInfo.copy(statusLabel = "Escuchando…")
                        render()
                    }

                    override fun onRmsChanged(rmsdB: Float) {
                        // rmsdB is roughly -2..10; normalise into 0..1 for the orb.
                        val level = ((rmsdB + 2f) / 12f).coerceIn(0f, 1f)
                        assistantInfo = assistantInfo.copy(level = level)
                        // Push straight to the view: re-resolving the whole state on every
                        // audio frame would be wasteful, the orb only needs the level.
                        islandView?.assistant = assistantInfo
                    }

                    override fun onBufferReceived(buffer: ByteArray?) {}

                    override fun onEndOfSpeech() {
                        assistantInfo = assistantInfo.copy(
                            phase = LyraAssistantPhase.THINKING,
                            statusLabel = "Pensando…",
                            level = 0f
                        )
                        render()
                    }

                    override fun onError(error: Int) {
                        assistantRecognizer?.destroy()
                        assistantRecognizer = null
                        assistantInfo = LyraAssistantInfo(
                            phase = LyraAssistantPhase.ANSWER,
                            statusLabel = "No te escuché",
                            reply = "Toca el orbe para intentarlo otra vez."
                        )
                        render()
                        // Do not leave the assistant overlay stuck after a recognition failure.
                        timerHandler.postDelayed({
                            if (assistantVisible && assistantInfo.statusLabel == "No te escuché") dismissAssistant()
                        }, 2_800L)
                    }

                    override fun onResults(results: Bundle?) {
                        val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                            ?.firstOrNull().orEmpty().trim()
                        assistantRecognizer?.destroy()
                        assistantRecognizer = null
                        if (text.isBlank()) {
                            assistantInfo = LyraAssistantInfo(
                                phase = LyraAssistantPhase.ANSWER,
                                statusLabel = "No entendí",
                                reply = "Toca el orbe para intentarlo otra vez."
                            )
                            render()
                            timerHandler.postDelayed({
                                if (assistantVisible && assistantInfo.statusLabel == "No entendí") dismissAssistant()
                            }, 2_800L)
                            return
                        }
                        assistantInfo = assistantInfo.copy(
                            transcript = text,
                            phase = LyraAssistantPhase.THINKING,
                            statusLabel = "Pensando…"
                        )
                        render()
                        handleAssistantUtterance(text)
                    }

                    override fun onPartialResults(partialResults: Bundle?) {
                        val text = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                            ?.firstOrNull().orEmpty()
                        if (text.isNotBlank()) {
                            assistantInfo = assistantInfo.copy(transcript = text)
                            render()
                        }
                    }

                    override fun onEvent(eventType: Int, params: Bundle?) {}
                })
                recognizer.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.getDefault().toLanguageTag())
                    putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                    putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
                })
            }
        }.onFailure {
            assistantInfo = LyraAssistantInfo(
                phase = LyraAssistantPhase.ANSWER,
                statusLabel = "Error de micrófono",
                reply = it.localizedMessage ?: "No se pudo iniciar el micrófono."
            )
            render()
        }
    }

    private fun handleAssistantUtterance(utterance: String) {
        val lower = utterance.lowercase(Locale.ROOT)
        val minutes = Regex("(\\d{1,3})\\s*(minutos?|mins?)").find(lower)?.groupValues?.get(1)?.toIntOrNull()
        val seconds = Regex("(\\d{1,4})\\s*(segundos?|secs?)").find(lower)?.groupValues?.get(1)?.toIntOrNull()

        if (("temporizador" in lower || "timer" in lower || "alarma" in lower) && (minutes != null || seconds != null)) {
            val total = ((minutes ?: 0) * 60 + (seconds ?: 0)).coerceIn(1, 86400)
            timerEndAt = System.currentTimeMillis() + total * 1000L
            timerTotalMs = total * 1000L
            getSharedPreferences(PREFS, MODE_PRIVATE).edit()
                .putLong("timer_end_at", timerEndAt)
                .putLong("timer_total_ms", timerTotalMs)
                .apply()
            LyraTimerScheduler.schedule(this, timerEndAt)
            timerHandler.removeCallbacks(timerTick)
            updateTimerDisplay()
            assistantInfo = LyraAssistantInfo(
                phase = LyraAssistantPhase.ANSWER,
                statusLabel = "Temporizador activo",
                reply = "Listo. Te aviso cuando termine. Puedes seguir usando tu teléfono."
            )
            render()
            return
        }

        if (listOf("evento", "calendario", "reunión", "cita").any { it in lower }) {
            val eventTitle = utterance
                .replaceFirst(Regex("(?i)^(crea|agrega|añade|programa|agenda)\\s+"), "")
                .take(100)
            val eventCalendar = java.util.Calendar.getInstance()
            if ("mañana" in lower || "tomorrow" in lower) {
                eventCalendar.add(java.util.Calendar.DAY_OF_YEAR, 1)
            }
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
            runCatching {
                startActivity(intent)
                assistantInfo = LyraAssistantInfo(
                    phase = LyraAssistantPhase.ANSWER,
                    statusLabel = "Abriendo calendario",
                    reply = "Te preparé el evento. Revisa la fecha y guárdalo en tu calendario."
                )
            }.onFailure {
                assistantInfo = LyraAssistantInfo(
                    phase = LyraAssistantPhase.ANSWER,
                    statusLabel = "Sin calendario",
                    reply = "No encontré una aplicación de calendario."
                )
            }
            render()
            return
        }

        askNativeAi(utterance)
    }

    private fun askNativeAi(utterance: String) {
        val token = getSharedPreferences(PREFS, MODE_PRIVATE).getString("assistant_access_token", null)
        if (token.isNullOrBlank()) {
            assistantInfo = LyraAssistantInfo(
                phase = LyraAssistantPhase.ANSWER,
                statusLabel = "Sin sesión",
                reply = "Necesito que inicies sesión en Nali para conectar con la IA."
            )
            render()
            return
        }
        assistantBusy = true
        assistantInfo = LyraAssistantInfo(
            phase = LyraAssistantPhase.THINKING,
            transcript = utterance,
            statusLabel = "Buscando…"
        )
        render()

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
                messages.put(JSONObject().put("role", "system").put(
                    "content",
                    "Eres Lyra, asistente de Nali. Responde en el idioma del usuario, con personalidad " +
                        "$personalityText. Preferencias adicionales del usuario: $customPersonality. " +
                        "Responde solo con texto, breve y natural. No afirmes ejecutar acciones que no estén disponibles."
                ))
                for (i in 0 until assistantHistory.length()) messages.put(assistantHistory.getJSONObject(i))
                messages.put(JSONObject().put("role", "user").put("content", utterance))
                val body = JSONObject()
                    .put("messages", messages)
                    .put("profile", "balanced")
                    .put("operation", "lyra_overlay_chat")
                    .put("temperature", 0.78)
                    .put("max_tokens", 500)
                    .toString()
                val request = Request.Builder()
                    .url("${com.pokke.music.data.remote.KokoroConfig.SUPABASE_URL}/functions/v1/nali-ai-router")
                    .addHeader("apikey", com.pokke.music.data.remote.KokoroConfig.SUPABASE_PUBLISHABLE_KEY)
                    .addHeader("Authorization", "Bearer $token")
                    .post(body.toRequestBody("application/json".toMediaType()))
                    .build()
                assistantHttp.newCall(request).execute().use { response ->
                    val payload = JSONObject(response.body?.string().orEmpty())
                    if (!response.isSuccessful) {
                        val code = payload.optString("code", "")
                        val missing = payload.optJSONArray("missing_secrets")
                        val failures = payload.optJSONArray("failures")
                        val detail = when {
                            code == "AI_PROVIDER_SECRETS_MISSING" -> "Falta configurar en Supabase: " +
                                (0 until (missing?.length() ?: 0)).joinToString(", ") { missing!!.optString(it) }
                            code == "AI_PROVIDER_REQUEST_FAILED" -> buildString {
                                append("Los proveedores de IA rechazaron la solicitud. ")
                                if (failures != null) for (i in 0 until minOf(failures.length(), 3)) {
                                    val item = failures.optJSONObject(i) ?: continue
                                    append(item.optString("provider"))
                                    append("/")
                                    append(item.optString("model"))
                                    append(": ")
                                    append(item.optString("message", "error"))
                                    if (i < minOf(failures.length(), 3) - 1) append(" · ")
                                }
                            }
                            else -> payload.optString("details", payload.optString("error", "Error de IA (${response.code})"))
                        }
                        throw IllegalStateException(detail.ifBlank { "Error de IA (${response.code})" })
                    }
                    val content = payload.optJSONArray("choices")
                        ?.optJSONObject(0)?.optJSONObject("message")?.optString("content").orEmpty()
                    if (content.isBlank()) throw IllegalStateException("Lyra no recibió una respuesta.")
                    assistantHistory.put(JSONObject().put("role", "user").put("content", utterance))
                    assistantHistory.put(JSONObject().put("role", "assistant").put("content", content))
                    while (assistantHistory.length() > 12) assistantHistory.remove(0)
                    Handler(Looper.getMainLooper()).post {
                        assistantBusy = false
                        assistantInfo = LyraAssistantInfo(
                            phase = LyraAssistantPhase.SPEAKING,
                            transcript = utterance,
                            reply = content
                        )
                        render()
                    }
                    speakWithFishAudio(content)
                }
            } catch (error: Throwable) {
                Handler(Looper.getMainLooper()).post {
                    assistantInfo = LyraAssistantInfo(
                        phase = LyraAssistantPhase.ANSWER,
                        statusLabel = "No pude completarlo",
                        reply = error.localizedMessage ?: "Inténtalo de nuevo."
                    )
                    assistantBusy = false
                    render()
                }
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
                        val raw = response.body?.string().orEmpty()
                        val details = runCatching { JSONObject(raw) }.getOrNull()
                        val providerMessage = details?.optString("error").orEmpty()
                        val hint = details?.optString("hint").orEmpty()
                        val message = buildString {
                            append(providerMessage.ifBlank { "Fish Audio rechazó la generación" })
                            if (hint.isNotBlank()) append(". ").append(hint)
                            else if (raw.isNotBlank() && providerMessage.isBlank()) append(": ").append(raw.take(180))
                        }
                        throw IllegalStateException("Fish Audio (${response.code}): $message")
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
                            // Speech finished: settle the orb into the ANSWER arrangement.
                            assistantInfo = assistantInfo.copy(
                                phase = LyraAssistantPhase.ANSWER,
                                statusLabel = "Lyra"
                            )
                            render()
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
            } catch (error: Throwable) {
                audioFile?.delete()
                // Keep the written answer visible, but expose why optional speech failed.
                Handler(Looper.getMainLooper()).post {
                    assistantInfo = assistantInfo.copy(
                        phase = LyraAssistantPhase.ANSWER,
                        statusLabel = "Voz no disponible",
                        reply = error.localizedMessage?.take(180) ?: "Fish Audio no pudo generar la voz. Revisa FISH_AUDIO_API_KEY y la sesión."
                    )
                    render()
                }
            }
        }.start()
    }

    // ----------------------------------------------------------- audio route

    private fun updateAudioRoute() {
        val devices = audioManager?.getDevices(AudioManager.GET_DEVICES_OUTPUTS).orEmpty()
        val headset = devices.firstOrNull { device ->
            device.type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
                device.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
                device.type == AudioDeviceInfo.TYPE_USB_HEADSET ||
                device.type == AudioDeviceInfo.TYPE_USB_DEVICE ||
                device.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                device.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                (Build.VERSION.SDK_INT >= 31 &&
                    (device.type == AudioDeviceInfo.TYPE_BLE_HEADSET || device.type == AudioDeviceInfo.TYPE_BLE_SPEAKER))
        }
        val connected = headset != null
        val changed = connected != headsetConnected ||
            (headset?.productName?.toString().orEmpty() != headsetName)
        headsetConnected = connected
        headsetName = headset?.productName?.toString()?.takeIf { it.isNotBlank() }
            ?: if (connected) "Auriculares conectados" else ""
        if (changed && islandView != null) {
            if (connected) {
                val kind = when (headset?.type) {
                    AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "Bluetooth · audio"
                    AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "Auriculares cableados"
                    AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_DEVICE -> "Audio USB"
                    else -> when {
                        Build.VERSION.SDK_INT >= 31 && headset?.type == AudioDeviceInfo.TYPE_BLE_HEADSET -> "Bluetooth · TWS"
                        Build.VERSION.SDK_INT >= 31 && headset?.type == AudioDeviceInfo.TYPE_BLE_SPEAKER -> "Bluetooth · altavoz"
                        else -> "Dispositivo de audio"
                    }
                }
                toastTitle = "${headsetName.ifBlank { "Dispositivo conectado" }}"
                toastText = kind
                toastVisibleUntil = System.currentTimeMillis() + 3_500L
            }
            render()
            performHaptic()
        }
    }

    // ----------------------------------------------------------- visualizer

    private fun configureVisualizer() {
        releaseVisualizer()
        if (!visualizerEnabled || !isPlaying || PlaybackService.audioSessionId <= 0) return
        if (ContextCompat.checkSelfPermission(this, android.Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) return
        runCatching {
            val effect = Visualizer(PlaybackService.audioSessionId)
            effect.captureSize = Visualizer.getCaptureSizeRange()[1].coerceAtMost(1024)
            effect.setDataCaptureListener(object : Visualizer.OnDataCaptureListener {
                override fun onWaveFormDataCapture(v: Visualizer, waveform: ByteArray, samplingRate: Int) {
                    LyraPainters.levelsFromWaveform(waveform, levels)
                    islandView?.setLevels(levels)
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

    // -------------------------------------------------------------- helpers

    private fun performHaptic() {
        if (!hapticsEnabled) return
        val vibrator = getSystemService(VIBRATOR_SERVICE) as? Vibrator ?: return
        if (Build.VERSION.SDK_INT >= 26) {
            vibrator.vibrate(VibrationEffect.createOneShot(18, VibrationEffect.DEFAULT_AMPLITUDE))
        } else {
            @Suppress("DEPRECATION")
            vibrator.vibrate(18L)
        }
    }

    private fun formatTime(ms: Long): String = "%d:%02d".format(ms / 60000, (ms / 1000) % 60)

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Lyra Dynamic", NotificationManager.IMPORTANCE_LOW)
            )
            manager.createNotificationChannel(
                NotificationChannel(TIMER_CHANNEL_ID, "Lyra timers", NotificationManager.IMPORTANCE_HIGH)
            )
        }
    }

    private fun notification(): Notification = NotificationCompat.Builder(this, CHANNEL_ID)
        .setSmallIcon(android.R.drawable.ic_media_play)
        .setContentTitle("Lyra Dynamic está activo")
        .setContentText("Controles flotantes de Nali")
        .setOngoing(true)
        .setPriority(NotificationCompat.PRIORITY_LOW)
        .build()

    companion object {
        const val ACTION_STOP = "com.pokke.music.lyra.STOP"
        const val ACTION_REFRESH = "com.pokke.music.lyra.REFRESH"
        const val ACTION_OPEN_ASSISTANT = "com.pokke.music.lyra.OPEN_ASSISTANT"
        const val ACTION_CLOSE_ASSISTANT = "com.pokke.music.lyra.CLOSE_ASSISTANT"
        /** Sent by MainActivity / Flutter when the app resumes (island must hide). */
        const val ACTION_APP_FOREGROUND = "com.pokke.music.lyra.APP_FOREGROUND"
        /** Sent when the app goes to background (island can appear with music). */
        const val ACTION_APP_BACKGROUND = "com.pokke.music.lyra.APP_BACKGROUND"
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
