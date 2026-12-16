package com.pokke.music.player

import android.os.Handler
import android.os.Looper
import androidx.media3.common.AudioAttributes
import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import androidx.media3.cast.CastPlayer
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import com.music.bitchord.data.Http
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService

/** Owns playback independently from the Activity and exposes a system MediaSession. */
@OptIn(UnstableApi::class)
class PlaybackService : MediaSessionService() {
    companion object {
        @Volatile var audioSessionId: Int = 0
        @Volatile private var runningService: PlaybackService? = null

        fun crossfadeToQueueIndex(index: Int, durationMs: Long): Boolean =
            runningService?.startCrossfadeToQueueIndex(index, durationMs) ?: false

        fun cancelCrossfade() { runningService?.cancelCrossfade(restoreVolume = true) }
        val isCrossfading: Boolean get() = runningService?.crossfadePlayer != null
    }

    private var mediaSession: MediaSession? = null
    private var localPlayer: ExoPlayer? = null
    private var routedPlayer: CastPlayer? = null
    private var sharedMediaSourceFactory: DefaultMediaSourceFactory? = null
    private var crossfadePlayer: ExoPlayer? = null
    private val crossfadeHandler = Handler(Looper.getMainLooper())
    private var crossfadeRunnable: Runnable? = null
    private var crossfadeTargetIndex: Int = -1
    private var primaryVolumeBeforeFade: Float = 1f

    override fun onCreate() {
        super.onCreate()
        val httpDataSource = OkHttpDataSource.Factory(Http.client)
            .setUserAgent("Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36")
        val mediaSourceFactory = DefaultMediaSourceFactory(DefaultDataSource.Factory(this, httpDataSource))
        sharedMediaSourceFactory = mediaSourceFactory
        val player = ExoPlayer.Builder(this)
            .setMediaSourceFactory(mediaSourceFactory)
            .setHandleAudioBecomingNoisy(true)
            .build()
        player.setAudioAttributes(AudioAttributes.DEFAULT, true)
        localPlayer = player
        player.addListener(object : Player.Listener {
            @androidx.media3.common.util.UnstableApi
            override fun onAudioSessionIdChanged(audioSessionId: Int) {
                PlaybackService.audioSessionId = audioSessionId
            }
        })
        // CastPlayer delegates to the same local ExoPlayer until a Cast session is
        // selected, then transfers the current item, queue, position and play state.
        val routedPlayer = CastPlayer.Builder(this)
            .setLocalPlayer(player)
            .build()
        this.routedPlayer = routedPlayer
        runningService = this
        mediaSession = MediaSession.Builder(this, routedPlayer).build()
        audioSessionId = player.audioSessionId
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = mediaSession

    /**
     * Play the next queued item on an independent local ExoPlayer deck, blend
     * both outputs, then hand the queue position back to the MediaSession player.
     * This deliberately refuses remote Cast playback: a local second deck cannot
     * be mixed with audio rendered by a Cast receiver.
     */
    private fun startCrossfadeToQueueIndex(index: Int, durationMs: Long): Boolean {
        val primary = localPlayer ?: return false
        val routed = routedPlayer ?: return false
        if (routed.deviceInfo.playbackType == androidx.media3.common.DeviceInfo.PLAYBACK_TYPE_REMOTE) return false
        if (index !in 0 until primary.mediaItemCount || index == primary.currentMediaItemIndex) return false
        if (crossfadeTargetIndex == index && crossfadePlayer != null) return true
        if (!getSharedPreferences("nali_player", MODE_PRIVATE).getBoolean("crossfade_enabled", true)) return false
        if (!primary.isPlaying || primary.currentMediaItem == null) return false
        val sourceIndex = primary.currentMediaItemIndex
        val item = primary.getMediaItemAt(index)
        val uri = item.localConfiguration?.uri ?: return false
        if (uri == android.net.Uri.EMPTY) return false

        cancelCrossfade(restoreVolume = true)
        val duration = durationMs.coerceIn(1_000L, 12_000L)
        val secondaryBuilder = ExoPlayer.Builder(this)
        sharedMediaSourceFactory?.let(secondaryBuilder::setMediaSourceFactory)
        val secondary = secondaryBuilder.build()
        crossfadePlayer = secondary
        crossfadeTargetIndex = index
        primaryVolumeBeforeFade = primary.volume.coerceIn(0f, 1f)
        secondary.setAudioAttributes(AudioAttributes.DEFAULT, false)
        secondary.volume = 0f
        secondary.setMediaItem(item)
        secondary.prepare()
        secondary.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) {
                if (state != Player.STATE_READY || crossfadePlayer !== secondary) return
                // If the outgoing item ended while the incoming deck was buffering,
                // don't blend the same track over itself after the queue advanced.
                if (primary.currentMediaItemIndex != sourceIndex) {
                    cancelCrossfade(restoreVolume = true)
                    return
                }
                secondary.playWhenReady = true
                beginVolumeRamp(primary, secondary, index, duration)
            }
            override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
                if (crossfadePlayer === secondary) cancelCrossfade(restoreVolume = true)
            }
        })
        return true
    }

    private fun beginVolumeRamp(primary: ExoPlayer, secondary: ExoPlayer, index: Int, durationMs: Long) {
        val steps = 40
        val interval = (durationMs / steps).coerceAtLeast(20L)
        var step = 0
        val task = object : Runnable {
            override fun run() {
                if (crossfadePlayer !== secondary || localPlayer !== primary ||
                    routedPlayer?.deviceInfo?.playbackType == androidx.media3.common.DeviceInfo.PLAYBACK_TYPE_REMOTE ||
                    !primary.isPlaying) {
                    cancelCrossfade(restoreVolume = true)
                    return
                }
                step++
                val progress = (step.toFloat() / steps).coerceIn(0f, 1f)
                // Equal-power curves avoid the perceived dip of a linear blend.
                val angle = progress * (Math.PI / 2.0)
                primary.volume = (primaryVolumeBeforeFade * kotlin.math.cos(angle)).toFloat()
                secondary.volume = (primaryVolumeBeforeFade * kotlin.math.sin(angle)).toFloat()
                if (step < steps) {
                    crossfadeHandler.postDelayed(this, interval)
                } else {
                    val handoffPosition = secondary.currentPosition.coerceAtLeast(0L)
                    // Keep the existing MediaSession queue and move its active item
                    // to the exact position reached by the incoming deck.
                    primary.volume = primaryVolumeBeforeFade
                    primary.seekTo(index, handoffPosition)
                    primary.playWhenReady = true
                    secondary.stop()
                    secondary.release()
                    if (crossfadePlayer === secondary) crossfadePlayer = null
                    crossfadeRunnable = null
                    crossfadeTargetIndex = -1
                }
            }
        }
        crossfadeRunnable = task
        crossfadeHandler.postDelayed(task, interval)
    }

    private fun cancelCrossfade(restoreVolume: Boolean) {
        crossfadeRunnable?.let(crossfadeHandler::removeCallbacks)
        crossfadeRunnable = null
        val hadActiveDeck = crossfadePlayer != null
        crossfadePlayer?.let { deck ->
            runCatching { deck.stop() }
            runCatching { deck.release() }
        }
        crossfadePlayer = null
        crossfadeTargetIndex = -1
        if (restoreVolume && hadActiveDeck) localPlayer?.volume = primaryVolumeBeforeFade
    }

    override fun onDestroy() {
        cancelCrossfade(restoreVolume = false)
        if (runningService === this) runningService = null
        routedPlayer = null
        localPlayer = null
        sharedMediaSourceFactory = null
        mediaSession?.run {
            player.release()
            release()
        }
        mediaSession = null
        audioSessionId = 0
        super.onDestroy()
    }
}
