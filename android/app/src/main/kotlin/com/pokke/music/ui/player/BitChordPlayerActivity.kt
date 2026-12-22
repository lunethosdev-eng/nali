package com.pokke.music.ui.player

import android.content.Context
import android.content.res.Configuration
import android.os.Bundle
import android.os.Build
import android.app.PictureInPictureParams
import android.app.PendingIntent
import android.app.RemoteAction
import android.content.Intent
import android.graphics.drawable.Icon
import android.util.Rational
import android.view.WindowManager
import android.view.Window
import android.widget.ImageView
import androidx.compose.ui.geometry.Rect
import kotlin.math.roundToInt
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.compose.BackHandler
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.core.view.WindowInsetsCompat
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import com.pokke.music.data.repository.AuthRepository
import com.pokke.music.player.PlayerController
import com.pokke.music.ui.queue.QueueScreen
import java.util.Locale

/**
 * Hosts BitChord Now Playing Compose UI.
 *
 * IMPORTANT: Compose Multiplatform resources for bitchord-sharedui ship default
 * English CVR reliably; some locale packs (e.g. values-es) are missing from the
 * release APK and throw MissingResourceException. We force English on this
 * activity's configuration so resource lookup never hits values-es.
 */
class BitChordPlayerActivity : ComponentActivity() {
    private var inCustomPip by mutableStateOf(false)
    private var sharedCoverOverlay: ImageView? = null

    /** Aligns the native transition target to the real artwork bounds measured by Compose. */
    fun updateSharedCoverBounds(bounds: Rect) {
        sharedCoverOverlay?.let { overlay ->
            NativeCoverHandoff.updateTargetBounds(
                overlay,
                bounds.left.roundToInt(),
                bounds.top.roundToInt(),
                bounds.width.roundToInt(),
                bounds.height.roundToInt(),
            )
        }
    }

    private fun setLyraAppVisibility(foreground: Boolean) {
        val prefs = getSharedPreferences(com.pokke.music.player.LyraDynamicService.PREFS, MODE_PRIVATE)
        if (!prefs.getBoolean("enabled", false)) return
        val action = if (foreground) com.pokke.music.player.LyraDynamicService.ACTION_APP_FOREGROUND
            else com.pokke.music.player.LyraDynamicService.ACTION_APP_BACKGROUND
        runCatching { startService(Intent(this, com.pokke.music.player.LyraDynamicService::class.java).setAction(action)) }
    }

    override fun onResume() {
        super.onResume()
        setLyraAppVisibility(true)
    }

    override fun onStop() {
        // PiP is still an in-app surface: keep Lyra hidden while its own PiP UI is visible.
        setLyraAppVisibility(isInPictureInPictureMode)
        super.onStop()
    }

    override fun finish() {
        // Ask Android to blur the Flutter window underneath while BitChord slides
        // away. This is a real window blur on supported Android versions; older
        // devices keep the existing slide transition without a fake overlay.
        val blurDismissEnabled = getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE)
            .getBoolean("flutter.flag_beta_player_blur", true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && blurDismissEnabled) {
            runCatching {
                window.addFlags(WindowManager.LayoutParams.FLAG_BLUR_BEHIND or WindowManager.LayoutParams.FLAG_DIM_BEHIND)
                val params = window.attributes
                params.blurBehindRadius = 26
                params.dimAmount = 0.08f
                window.attributes = params
            }
        }
        super.finish()
        overridePendingTransition(0, com.pokke.music.R.anim.player_exit_down)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        when (intent.action) {
            ACTION_PIP_PLAY_PAUSE -> com.pokke.music.player.PlayerController.togglePlayPause()
            ACTION_PIP_NEXT -> com.pokke.music.player.PlayerController.playNext()
            ACTION_PIP_PREVIOUS -> com.pokke.music.player.PlayerController.playPrevious()
        }
        if (isInPictureInPictureMode) updatePipParams()
    }

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(newBase.withEnglishLocale())
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Enable the Android shared-element pipeline before the Activity is created.
        window.requestFeature(Window.FEATURE_ACTIVITY_TRANSITIONS)
        // Belt-and-suspenders: also mutate activity resources.
        forceEnglishResources()
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.setBackgroundDrawable(android.graphics.drawable.ColorDrawable(android.graphics.Color.TRANSPARENT))
        window.decorView.setBackgroundColor(android.graphics.Color.TRANSPARENT)
        window.statusBarColor = android.graphics.Color.TRANSPARENT
        window.navigationBarColor = android.graphics.Color.TRANSPARENT
        WindowInsetsControllerCompat(window, window.decorView).isAppearanceLightStatusBars = false
        WindowInsetsControllerCompat(window, window.decorView).isAppearanceLightNavigationBars = false
        // True immersive player: remove the black status/navigation strips. Users
        // can reveal system bars temporarily with an edge swipe.
        WindowInsetsControllerCompat(window, window.decorView).apply {
            hide(WindowInsetsCompat.Type.systemBars())
            systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        }
        PlayerController.init(applicationContext)
        val auth = AuthRepository(applicationContext)
        setContent {
            MaterialTheme {
                var showQueue by remember { mutableStateOf(false) }
                var showLyrics by remember { mutableStateOf(false) }
                if (inCustomPip) {
                    NaliPictureInPictureScreen(
                        onPlayPause = { PlayerController.togglePlayPause() },
                        onPrevious = { PlayerController.playPrevious() },
                        onNext = { PlayerController.playNext() },
                    )
                } else {
                BackHandler(enabled = true) {
                    when {
                        showLyrics -> showLyrics = false
                        showQueue -> showQueue = false
                        else -> finish()
                    }
                }
                LaunchedEffect(auth) { auth.restoreSession() }
                when {
                    showQueue -> QueueScreen(onBack = { showQueue = false })
                    showLyrics -> LyricsScreen(onBack = { showLyrics = false })
                    else -> BitChordNowPlayingHost(
                        authRepository = auth,
                        onClose = { finish() },
                        onOpenQueue = { showQueue = true },
                        onOpenLyrics = { showLyrics = true },
                        onRequireLogin = { toast("Inicia sesión en Nali para usar esta función") },
                        onOpenArtist = { name -> toast(name) },
                    )
                }
                }
            }
        }
        // The transition overlay sits above the unchanged Compose player and fades
        // away once the shared-element motion has landed on the artwork.
        if (intent.hasExtra(NativeCoverHandoff.EXTRA_COVER_URL)) {
            sharedCoverOverlay = NativeCoverHandoff.installTarget(this)
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        inCustomPip = isInPictureInPictureMode
        if (isInPictureInPictureMode) updatePipParams()
    }

    private fun pipAction(action: String, requestCode: Int, iconRes: Int, title: String): RemoteAction {
        val intent = Intent(this, BitChordPlayerActivity::class.java).setAction(action).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val pending = PendingIntent.getActivity(
            this, requestCode, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return RemoteAction(Icon.createWithResource(this, iconRes), title, title, pending)
    }

    private fun updatePipParams() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val actions = listOf(
            pipAction(ACTION_PIP_PREVIOUS, 41, android.R.drawable.ic_media_previous, "Anterior"),
            pipAction(ACTION_PIP_PLAY_PAUSE, 42,
                if (PlayerController.isPlaying.value) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
                if (PlayerController.isPlaying.value) "Pausar" else "Reproducir"),
            pipAction(ACTION_PIP_NEXT, 43, android.R.drawable.ic_media_next, "Siguiente"),
        )
        runCatching {
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(16, 9))
                .setActions(actions)
                .build()
            setPictureInPictureParams(params)
        }.onFailure { android.util.Log.w("NaliPiP", "Could not update PiP actions", it) }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val enabled = getSharedPreferences("nali_player", MODE_PRIVATE)
            .getBoolean("pip_enabled", false)
        if (!enabled || PlayerController.currentSong.value == null || isInPictureInPictureMode) return
        runCatching {
            updatePipParams()
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(16, 9))
                .setActions(listOf(
                    pipAction(ACTION_PIP_PREVIOUS, 41, android.R.drawable.ic_media_previous, "Anterior"),
                    pipAction(ACTION_PIP_PLAY_PAUSE, 42,
                        if (PlayerController.isPlaying.value) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
                        if (PlayerController.isPlaying.value) "Pausar" else "Reproducir"),
                    pipAction(ACTION_PIP_NEXT, 43, android.R.drawable.ic_media_next, "Siguiente"),
                ))
                .build()
            enterPictureInPictureMode(params)
        }.onFailure { android.util.Log.w("NaliPiP", "Could not enter PiP", it) }
    }

    private fun forceEnglishResources() {
        val config = Configuration(resources.configuration)
        val locale = Locale.ENGLISH
        Locale.setDefault(locale)
        config.setLocale(locale)
        @Suppress("DEPRECATION")
        resources.updateConfiguration(config, resources.displayMetrics)
    }

    private fun toast(message: String) =
        Toast.makeText(this, message, Toast.LENGTH_SHORT).show()

    companion object {
        private const val ACTION_PIP_PLAY_PAUSE = "com.pokke.music.player.PIP_PLAY_PAUSE"
        private const val ACTION_PIP_NEXT = "com.pokke.music.player.PIP_NEXT"
        private const val ACTION_PIP_PREVIOUS = "com.pokke.music.player.PIP_PREVIOUS"

        fun Context.withEnglishLocale(): Context {
            val config = Configuration(resources.configuration)
            val locale = Locale.ENGLISH
            config.setLocale(locale)
            return createConfigurationContext(config)
        }
    }
}
