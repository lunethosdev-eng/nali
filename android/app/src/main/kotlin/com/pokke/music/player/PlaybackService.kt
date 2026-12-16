package com.pokke.music.player

import androidx.media3.common.AudioAttributes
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
    }

    private var mediaSession: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        val httpDataSource = OkHttpDataSource.Factory(Http.client)
            .setUserAgent("Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36")
        val mediaSourceFactory = DefaultMediaSourceFactory(DefaultDataSource.Factory(this, httpDataSource))
        val player = ExoPlayer.Builder(this)
            .setMediaSourceFactory(mediaSourceFactory)
            .setHandleAudioBecomingNoisy(true)
            .build()
        player.setAudioAttributes(AudioAttributes.DEFAULT, true)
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
        mediaSession = MediaSession.Builder(this, routedPlayer).build()
        audioSessionId = player.audioSessionId
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = mediaSession

    override fun onDestroy() {
        mediaSession?.run {
            player.release()
            release()
        }
        mediaSession = null
        audioSessionId = 0
        super.onDestroy()
    }
}
