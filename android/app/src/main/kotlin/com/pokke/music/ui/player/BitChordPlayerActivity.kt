package com.pokke.music.ui.player

import android.content.Context
import android.content.res.Configuration
import android.os.Bundle
import android.os.Build
import android.app.PictureInPictureParams
import android.util.Rational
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

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(newBase.withEnglishLocale())
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Belt-and-suspenders: also mutate activity resources.
        forceEnglishResources()
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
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

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val enabled = getSharedPreferences("nali_player", MODE_PRIVATE)
            .getBoolean("pip_enabled", false)
        if (!enabled || PlayerController.currentSong.value == null || isInPictureInPictureMode) return
        runCatching {
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(16, 9))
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
        fun Context.withEnglishLocale(): Context {
            val config = Configuration(resources.configuration)
            val locale = Locale.ENGLISH
            config.setLocale(locale)
            return createConfigurationContext(config)
        }
    }
}
