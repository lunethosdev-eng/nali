package com.pokke.music.player

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.net.Uri
import java.io.File
import java.util.UUID
import androidx.media3.common.MediaItem
import androidx.media3.common.DeviceInfo
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.FutureCallback
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.MoreExecutors
import com.pokke.music.data.model.Song
import com.pokke.music.data.repository.LocalLibraryStore
import com.pokke.music.data.youtube.YouTubeStreamResolver
import com.pokke.music.data.youtube.AndroidInnerTubeBootstrap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** UI-facing controller. Actual playback is owned by [PlaybackService]. */
object PlayerController {
    private var controller: MediaController? = null
    private var controllerFuture: ListenableFuture<MediaController>? = null
    private var pendingQueue: Pair<List<Song>, Int>? = null
    private var pendingShuffle: Boolean? = null
    private var libraryStore: LocalLibraryStore? = null
    private var sleepTimerJob: Job? = null
    private var playQueueJob: Job? = null
    private var playRequestId: Long = 0L
    private val _sleepTimerRemainingMs = MutableStateFlow<Long?>(null)
    val sleepTimerRemainingMs: StateFlow<Long?> = _sleepTimerRemainingMs.asStateFlow()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private val _currentSong = MutableStateFlow<Song?>(null)
    val currentSong: StateFlow<Song?> = _currentSong.asStateFlow()
    private val _isPlaying = MutableStateFlow(false)
    val isPlaying: StateFlow<Boolean> = _isPlaying.asStateFlow()
    private val _isRemotePlayback = MutableStateFlow(false)
    val isRemotePlayback: StateFlow<Boolean> = _isRemotePlayback.asStateFlow()
    private val _positionMs = MutableStateFlow(0L)
    val positionMs: StateFlow<Long> = _positionMs.asStateFlow()
    private val _durationMs = MutableStateFlow(0L)
    val durationMs: StateFlow<Long> = _durationMs.asStateFlow()
    private val _queue = MutableStateFlow<List<Song>>(emptyList())
    val queue: StateFlow<List<Song>> = _queue.asStateFlow()
    private val _currentIndex = MutableStateFlow(0)
    val currentIndex: StateFlow<Int> = _currentIndex.asStateFlow()
    private val _repeatMode = MutableStateFlow(Player.REPEAT_MODE_OFF)
    val repeatMode: StateFlow<Int> = _repeatMode.asStateFlow()
    private val _shuffleEnabled = MutableStateFlow(false)
    val shuffleEnabled: StateFlow<Boolean> = _shuffleEnabled.asStateFlow()
    private val _playbackError = MutableStateFlow<String?>(null)
    private val _gaplessEnabled = MutableStateFlow(true)
    val gaplessEnabled: StateFlow<Boolean> = _gaplessEnabled.asStateFlow()
    val playbackError: StateFlow<String?> = _playbackError.asStateFlow()

    private val listener = object : Player.Listener {
        override fun onIsPlayingChanged(isPlaying: Boolean) {
            _isPlaying.value = isPlaying
        }

        override fun onRepeatModeChanged(repeatMode: Int) {
            _repeatMode.value = repeatMode
        }

        override fun onDeviceInfoChanged(deviceInfo: DeviceInfo) {
            _isRemotePlayback.value = deviceInfo.playbackType == DeviceInfo.PLAYBACK_TYPE_REMOTE
        }

        override fun onShuffleModeEnabledChanged(shuffleModeEnabled: Boolean) {
            _shuffleEnabled.value = shuffleModeEnabled
        }

        override fun onPlaybackStateChanged(playbackState: Int) {
            syncPlaybackState()
            if (playbackState == Player.STATE_ENDED) playNext()
        }

        override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
            syncCurrentItem()
            _currentSong.value?.let { song -> scope.launch { libraryStore?.recordPlayed(song) } }
            syncPlaybackState()
        }

        override fun onTimelineChanged(timeline: androidx.media3.common.Timeline, reason: Int) {
            syncQueue()
            syncCurrentItem()
        }

        override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
            _playbackError.value = error.localizedMessage ?: "No se pudo reproducir este audio"
            _isPlaying.value = false
        }

        override fun onPositionDiscontinuity(
            oldPosition: Player.PositionInfo,
            newPosition: Player.PositionInfo,
            reason: Int
        ) {
            syncPlaybackState()
        }
    }

    fun init(context: Context) {
        appContext = context.applicationContext
        AndroidInnerTubeBootstrap.install(context.applicationContext)
        if (libraryStore == null) libraryStore = LocalLibraryStore(context.applicationContext)
        if (controller != null || controllerFuture != null) return
        val token = SessionToken(context.applicationContext, ComponentName(context, PlaybackService::class.java))
        val future = MediaController.Builder(context.applicationContext, token).buildAsync()
        controllerFuture = future
        restoreSleepTimer(context.applicationContext)
        Futures.addCallback(future, object : FutureCallback<MediaController> {
            override fun onSuccess(mediaController: MediaController?) {
                if (mediaController == null) return
                controller = mediaController
                mediaController.addListener(listener)
                syncQueue()
                syncCurrentItem()
                syncPlaybackState()
                _repeatMode.value = mediaController.repeatMode
                _shuffleEnabled.value = mediaController.shuffleModeEnabled
                pendingShuffle?.let { enabled ->
                    mediaController.shuffleModeEnabled = enabled
                    _shuffleEnabled.value = enabled
                    pendingShuffle = null
                }
                startPositionTicker()
                pendingQueue?.let { (songs, index) ->
                    pendingQueue = null
                    playQueue(songs, index)
                }
            }

            override fun onFailure(t: Throwable) {
                _playbackError.value = t.localizedMessage ?: "No se pudo iniciar el reproductor"
                controllerFuture = null
            }
        }, MoreExecutors.directExecutor())
    }

    private fun startPositionTicker() {
        scope.launch {
            while (isActive && controller != null) {
                syncPlaybackState()
                delay(400)
            }
        }
    }

    /**
     * Media3 mediaIds identify queue entries, not catalogue tracks. A track may
     * occur more than once (or exist in more than one server), so using Song.id
     * here caused entries to collapse when the timeline was synchronized.
     * Keep the original catalogue fields in metadata extras so the unified queue
     * can be rebuilt after timeline callbacks or external MediaSession changes.
     */
    private fun toMediaItem(song: Song): MediaItem {
        val extras = Bundle().apply {
            putString("pokke.song.id", song.id)
            putString("pokke.song.title", song.title)
            putString("pokke.song.artist", song.artist)
            putString("pokke.song.album", song.album)
            putString("pokke.song.cover", song.coverUrl)
            putString("pokke.song.animated_cover", song.animatedCoverUrl)
            putString("pokke.song.audio", song.audioUrl)
            putString("pokke.song.audio_mime", song.audioMimeType)
            putInt("pokke.song.duration", song.durationSeconds)
            putString("pokke.song.lyrics_text", song.lyricsText)
            putString("pokke.song.lyrics_url", song.lyricsUrl)
            putStringArrayList("pokke.song.lyrics_lines", ArrayList(song.lyrics.map { "${it.timeMs}\t${it.text}" }))
            putString("pokke.song.genre", song.genre)
            putString("pokke.song.youtube_id", song.youtubeId)
        }
        val metadata = MediaMetadata.Builder()
            .setTitle(song.title)
            .setArtist(song.artist)
            .setAlbumTitle(song.album)
            .setMediaType(MediaMetadata.MEDIA_TYPE_MUSIC)
            .setDurationMs(song.durationSeconds.coerceAtLeast(0).toLong() * 1000L)
            .setArtworkUri((song.coverUrl ?: song.displayCoverUrl)?.takeIf { it.isNotBlank() }?.let(Uri::parse))
            .setExtras(extras)
            .build()
        val audioUri = song.audioUrl?.let { raw -> if (raw.startsWith("http://") || raw.startsWith("https://") || raw.startsWith("file://") || raw.startsWith("content://")) Uri.parse(raw) else Uri.fromFile(File(raw)) }
        val mimeType = song.audioMimeType ?: inferAudioMimeType(audioUri)
        return MediaItem.Builder()
            .setMediaId("pokke:${UUID.randomUUID()}")
            .setUri(audioUri ?: Uri.EMPTY)
            .setMimeType(mimeType)
            .setMediaMetadata(metadata)
            .build()
    }

    private fun inferAudioMimeType(uri: Uri?): String? {
        val path = uri?.lastPathSegment?.substringBefore('?')?.lowercase() ?: return null
        return when {
            path.endsWith(".m4a") || path.endsWith(".mp4") -> "audio/mp4"
            path.endsWith(".mp3") -> "audio/mpeg"
            path.endsWith(".aac") -> "audio/aac"
            path.endsWith(".ogg") || path.endsWith(".oga") -> "audio/ogg"
            path.endsWith(".opus") || path.endsWith(".webm") -> "audio/webm"
            path.endsWith(".flac") -> "audio/flac"
            path.endsWith(".wav") -> "audio/wav"
            else -> null
        }
    }

    private fun songFromMediaItem(mediaItem: MediaItem): Song {
        val metadata = mediaItem.mediaMetadata
        val extras = metadata.extras
        val audio = extras?.getString("pokke.song.audio")
            ?: mediaItem.localConfiguration?.uri?.toString()
        return Song(
            id = extras?.getString("pokke.song.id")?.takeIf(String::isNotBlank) ?: mediaItem.mediaId,
            title = extras?.getString("pokke.song.title") ?: metadata.title?.toString().orEmpty(),
            artist = extras?.getString("pokke.song.artist") ?: metadata.artist?.toString().orEmpty(),
            album = extras?.getString("pokke.song.album") ?: metadata.albumTitle?.toString(),
            coverUrl = extras?.getString("pokke.song.cover") ?: metadata.artworkUri?.toString(),
            animatedCoverUrl = extras?.getString("pokke.song.animated_cover"),
            audioUrl = audio,
            audioMimeType = extras?.getString("pokke.song.audio_mime") ?: mediaItem.localConfiguration?.mimeType,
            durationSeconds = extras?.getInt("pokke.song.duration") ?: 0,
            lyricsText = extras?.getString("pokke.song.lyrics_text"),
            lyricsUrl = extras?.getString("pokke.song.lyrics_url"),
            genre = extras?.getString("pokke.song.genre"),
            youtubeId = extras?.getString("pokke.song.youtube_id"),
            lyrics = extras?.getStringArrayList("pokke.song.lyrics_lines")?.mapNotNull { raw ->
                val parts = raw.split('\t', limit = 2)
                val time = parts.firstOrNull()?.toLongOrNull()
                val text = parts.getOrNull(1)
                if (time == null || text.isNullOrBlank()) null else com.pokke.music.data.model.LyricLine(time, text)
            } ?: emptyList()
        )
    }

    fun playSong(song: Song) = playQueue(listOf(song), 0)

    private suspend fun appendRelated(seed: Song, requestId: Long, player: MediaController) {
        val artist = seed.artist.removeSuffix(" - Topic").trim()
        if (artist.isBlank()) return
        val found = com.pokke.music.data.repository.MultiMusicRepository().searchAll(artist, 25)
            .getOrNull().orEmpty()
        val related = found
            .filter { it.id != seed.id && !it.title.equals(seed.title, ignoreCase = true) }
            .distinctBy { it.title.lowercase() }
            .take(15)
        for (song in related) {
            val resolved = try {
                resolveSongForPlayback(song)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Throwable) {
                continue
            }
            if (requestId != playRequestId) return
            if (resolved.audioUrl.isNullOrBlank()) continue
            player.addMediaItem(toMediaItem(resolved))
            _queue.value = _queue.value + resolved
        }
    }

    /** Insert and blend an incoming track into the active native queue. */
    fun crossfadeToSong(song: Song, fadeMs: Long) {
        val player = controller ?: run { playSong(song); return }
        val requestId = ++playRequestId
        scope.launch {
            try {
                val resolved = resolveSongForPlayback(song)
                if (requestId != playRequestId || resolved.audioUrl.isNullOrBlank()) return@launch
                val insertionIndex = (player.currentMediaItemIndex + 1).coerceIn(0, player.mediaItemCount)
                player.addMediaItem(insertionIndex, toMediaItem(resolved))
                syncQueue()
                if (!PlaybackService.crossfadeToQueueIndex(insertionIndex, fadeMs)) {
                    player.seekTo(insertionIndex, 0L)
                    player.play()
                }
            } catch (error: Throwable) {
                _playbackError.value = error.localizedMessage ?: "No se pudo preparar el crossfade"
            }
        }
    }

    /** Reproduce y, si la cola queda en 1, intenta rellenar con resultados relacionados (mismo artista). */
    fun playSongWithAutoplay(song: Song, related: List<Song> = emptyList()) {
        val extras = related.filter { it.id != song.id }.take(25)
        if (extras.isEmpty()) playSong(song)
        else playQueue(listOf(song) + extras, 0)
    }

    private suspend fun resolveSongForPlayback(song: Song): Song {
        val localAudio = song.audioUrl?.let { raw ->
            raw.startsWith("file://") || raw.startsWith("content://") || File(raw).isFile
        } == true
        if (localAudio) return song

        val ytId = song.youtubeId?.takeIf { it.isNotBlank() }
            ?: song.id.removePrefix("yt_").takeIf { it.matches(Regex("[A-Za-z0-9_-]{11}")) }
        if (ytId.isNullOrBlank()) return song

        // Ignore a pre-existing URL for YouTube catalogue items: it may be a
        // 30-second third-party preview or a stale signed stream.
        val resolved = YouTubeStreamResolver.resolveDetailed(ytId)
        return song.copy(
            youtubeId = ytId,
            audioUrl = resolved.url,
            audioMimeType = resolved.mimeType,
            coverUrl = song.coverUrl ?: "https://i.ytimg.com/vi/$ytId/hqdefault.jpg"
        )
    }

    fun playQueue(songs: List<Song>, startIndex: Int = 0) {
        PlaybackService.cancelCrossfade()
        if (songs.isEmpty()) return
        val safeStart = startIndex.coerceIn(0, songs.lastIndex)
        val ordered = songs.drop(safeStart) + songs.take(safeStart)
        val selected = ordered.first()
        val requestId = ++playRequestId
        playQueueJob?.cancel()
        _playbackError.value = null
        _currentSong.value = selected
        _isPlaying.value = false
        _positionMs.value = 0L
        _durationMs.value = selected.durationMs
        _queue.value = emptyList()

        val player = controller
        if (player == null) {
            pendingQueue = songs to safeStart
            return
        }

        // Stop the previous preview before resolving the newly selected song.
        runCatching {
            player.stop()
            player.clearMediaItems()
        }

        playQueueJob = scope.launch {
            try {
                val first = resolveSongForPlayback(selected)
                if (requestId != playRequestId) return@launch
                if (first.audioUrl.isNullOrBlank()) {
                    throw IllegalStateException("InnerTube no devolvió un stream reproducible para ${first.title}")
                }

                _queue.value = listOf(first)
                player.setMediaItems(listOf(toMediaItem(first)), 0, 0L)
                player.prepare()
                player.playWhenReady = true
                player.play()
                syncCurrentItem()

                // The selected track starts first. Resolve the rest of the
                // queue afterwards so old requests cannot replace this track.
                for (next in ordered.drop(1)) {
                    val resolvedNext = try {
                        resolveSongForPlayback(next)
                    } catch (cancelled: CancellationException) {
                        throw cancelled
                    } catch (error: Throwable) {
                        _playbackError.value = "No se pudo preparar ${next.title}: ${error.localizedMessage ?: "stream no disponible"}"
                        null
                    }
                    if (requestId != playRequestId) return@launch
                    if (resolvedNext != null && !resolvedNext.audioUrl.isNullOrBlank()) {
                        player.addMediaItem(toMediaItem(resolvedNext))
                        _queue.value = _queue.value + resolvedNext
                    }
                }
                // Una sola canción: rellena la cola con similares, venga de donde venga.
                if (songs.size == 1) appendRelated(first, requestId, player)
                if (requestId == playRequestId) syncQueue()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Throwable) {
                if (requestId == playRequestId) {
                    runCatching {
                        player.stop()
                        player.clearMediaItems()
                    }
                    _queue.value = emptyList()
                    _currentSong.value = selected
                    _isPlaying.value = false
                    _positionMs.value = 0L
                    _playbackError.value =
                        "No se pudo reproducir ${selected.title}: ${error.localizedMessage ?: "InnerTube no disponible"}"
                }
            }
        }
    }
    fun addToQueue(song: Song, playNext: Boolean = false) {
        PlaybackService.cancelCrossfade()
        scope.launch {
            val rawAudio = song.audioUrl.orEmpty()
            val localAudio = rawAudio.startsWith("file://") ||
                rawAudio.startsWith("content://") || File(rawAudio).isFile
            val ytId = song.youtubeId?.takeIf { it.isNotBlank() }
                ?: song.id.removePrefix("yt_").takeIf { it.matches(Regex("[A-Za-z0-9_-]{11}")) }
            val resolved = if (ytId != null && !localAudio) {
                try {
                    song.copy(
                        youtubeId = ytId,
                        audioUrl = YouTubeStreamResolver.resolve(ytId),
                        coverUrl = song.coverUrl ?: "https://i.ytimg.com/vi/$ytId/hqdefault.jpg",
                    )
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (error: Throwable) {
                    _playbackError.value =
                        "No se pudo resolver el audio: ${error.localizedMessage ?: "error desconocido"}"
                    return@launch
                }
            } else song
            val player = controller ?: return@launch
            if (resolved.audioUrl.isNullOrBlank()) return@launch
            val insertAt = if (playNext) {
                (player.currentMediaItemIndex + 1).coerceIn(0, player.mediaItemCount)
            } else player.mediaItemCount
            player.addMediaItem(insertAt, toMediaItem(resolved))
            syncQueue()
            syncCurrentItem()
        }
    }

    fun playQueueItem(index: Int) {
        PlaybackService.cancelCrossfade()
        val player = controller ?: return
        if (index in 0 until player.mediaItemCount) {
            player.seekToDefaultPosition(index)
            player.playWhenReady = true
            player.play()
        }
    }

    fun removeQueueItem(index: Int) {
        PlaybackService.cancelCrossfade()
        val player = controller ?: return
        if (index !in 0 until player.mediaItemCount) return
        player.removeMediaItem(index)
        syncQueue()
        syncCurrentItem()
    }

    fun moveQueueItem(from: Int, to: Int) {
        PlaybackService.cancelCrossfade()
        val player = controller ?: return
        if (from !in 0 until player.mediaItemCount || to !in 0 until player.mediaItemCount) return
        player.moveMediaItem(from, to)
        syncQueue()
        syncCurrentItem()
    }

    fun clearQueue() {
        PlaybackService.cancelCrossfade()
        playQueueJob?.cancel()
        playQueueJob = null
        playRequestId++
        pendingQueue = null
        controller?.stop()
        controller?.clearMediaItems()
        _queue.value = emptyList()
        _currentSong.value = null
        _positionMs.value = 0L
        _durationMs.value = 0L
        _isPlaying.value = false
        _currentIndex.value = 0
    }

    fun playNext() {
        PlaybackService.cancelCrossfade()
        val player = controller ?: return
        if (player.hasNextMediaItem()) player.seekToNextMediaItem()
    }

    fun playPrevious() {
        PlaybackService.cancelCrossfade()
        val player = controller ?: return
        if (player.currentPosition > 3_000L) player.seekTo(0L)
        else if (player.hasPreviousMediaItem()) player.seekToPreviousMediaItem()
        else player.seekTo(0L)
    }

    fun togglePlayPause() {
        val player = controller ?: return
        if (player.isPlaying) player.pause() else player.play()
    }

    fun pause() { PlaybackService.cancelCrossfade(); controller?.pause() }

    fun resume() { controller?.play() }

    fun seekTo(positionMs: Long) {
        PlaybackService.cancelCrossfade()
        val player = controller ?: return
        val target = positionMs.coerceIn(0L, player.duration.takeIf { it > 0 } ?: Long.MAX_VALUE)
        player.seekTo(target)
        _positionMs.value = target
    }

    fun seekToFraction(fraction: Float) {
        val duration = _durationMs.value
        if (duration > 0L) seekTo((fraction.coerceIn(0f, 1f) * duration).toLong())
    }

    fun cycleRepeatMode() {
        val player = controller ?: return
        val next = when (player.repeatMode) {
            Player.REPEAT_MODE_OFF -> Player.REPEAT_MODE_ONE
            Player.REPEAT_MODE_ONE -> Player.REPEAT_MODE_ALL
            else -> Player.REPEAT_MODE_OFF
        }
        player.repeatMode = next
        _repeatMode.value = next
    }

    fun setRepeatMode(mode: Int) {
        PlaybackService.cancelCrossfade()
        val player = controller ?: return
        val safe = mode.coerceIn(Player.REPEAT_MODE_OFF, Player.REPEAT_MODE_ALL)
        player.repeatMode = safe
        _repeatMode.value = safe
    }

    fun toggleShuffle() {
        PlaybackService.cancelCrossfade()
        val player = controller ?: return
        player.shuffleModeEnabled = !player.shuffleModeEnabled
        _shuffleEnabled.value = player.shuffleModeEnabled
    }

    fun setShuffleEnabled(enabled: Boolean) {
        val player = controller
        if (player == null) {
            pendingShuffle = enabled
            return
        }
        player.shuffleModeEnabled = enabled
        _shuffleEnabled.value = enabled
    }

    fun setGapless(enabled: Boolean) {
        _gaplessEnabled.value = enabled
        // Media3 gapless is handled by consecutive MediaItems without pause when enabled
    }

    fun setVolume(volume: Float) {
        controller?.volume = volume.coerceIn(0f, 1f)
    }

    fun pollPosition() = syncPlaybackState()

    private fun syncQueue() {
        val player = controller ?: return
        val previous = _queue.value
        val items = (0 until player.mediaItemCount).map { index ->
            val mediaItem = player.getMediaItemAt(index)
            val restored = songFromMediaItem(mediaItem)
            // Preserve fields not represented in MediaMetadata extras (for
            // example timed lyric lines) when this is an entry we already own.
            val known = previous.firstOrNull { it.id == restored.id && it.title == restored.title && it.artist == restored.artist }
            if (known != null) restored.copy(lyrics = known.lyrics) else restored
        }
        _queue.value = items
    }

    private fun syncCurrentItem() {
        val player = controller ?: return
        val index = player.currentMediaItemIndex.coerceAtLeast(0)
        _currentIndex.value = index
        val mediaItem = player.currentMediaItem
        if (mediaItem == null) {
            _currentSong.value = null
            return
        }
        _currentSong.value = _queue.value.getOrNull(index) ?: songFromMediaItem(mediaItem)
    }

    private fun syncPlaybackState() {
        val player = controller ?: return
        _isPlaying.value = player.isPlaying
        _isRemotePlayback.value = player.deviceInfo.playbackType == DeviceInfo.PLAYBACK_TYPE_REMOTE
        _positionMs.value = player.currentPosition.coerceAtLeast(0L)
        val actualDuration = player.duration
        _durationMs.value = if (actualDuration > 0L) actualDuration
            else _currentSong.value?.durationMs?.coerceAtLeast(0L) ?: 0L
        _currentIndex.value = player.currentMediaItemIndex.coerceAtLeast(0)
        // Trigger the native dual-deck blend shortly before the current item ends.
        // The service rejects remote Cast playback and repeat-one itself.
        val duration = player.duration
        val currentIndex = player.currentMediaItemIndex
        val fadeMs = (appContext?.getSharedPreferences("nali_player", Context.MODE_PRIVATE)
            ?.getInt("crossfade_seconds", 4)?.toLong() ?: 4L) * 1000L
        if (player.isPlaying && player.repeatMode != Player.REPEAT_MODE_ONE &&
            player.deviceInfo.playbackType != DeviceInfo.PLAYBACK_TYPE_REMOTE &&
            duration > 0L && player.hasNextMediaItem() &&
            duration - player.currentPosition in 1L..fadeMs) {
            val remainingMs = (duration - player.currentPosition).coerceAtLeast(1_000L)
            PlaybackService.crossfadeToQueueIndex(currentIndex + 1, minOf(fadeMs, remainingMs))
        }
    }


    private const val SLEEP_PREFS = "nali_player_sleep_timer"
    private const val SLEEP_END_AT = "end_at"
    private const val SLEEP_ACTION = "com.pokke.music.player.SLEEP_TIMER_COMPLETE"
    private const val SLEEP_REQUEST_CODE = 7392

    private fun sleepPendingIntent(context: Context): PendingIntent {
        val intent = Intent(context, LyraTimerReceiver::class.java).setAction(SLEEP_ACTION)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        return PendingIntent.getBroadcast(context, SLEEP_REQUEST_CODE, intent, flags)
    }

    private fun scheduleSleepAlarm(context: Context, endAt: Long) {
        val alarm = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val pending = sleepPendingIntent(context)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, endAt, pending)
        } else {
            alarm.set(AlarmManager.RTC_WAKEUP, endAt, pending)
        }
    }

    fun startSleepTimer(minutes: Int) {
        cancelSleepTimer()
        if (minutes <= 0) return
        val context = appContext ?: return
        val endAt = System.currentTimeMillis() + minutes.coerceAtMost(24 * 60) * 60_000L
        context.getSharedPreferences(SLEEP_PREFS, Context.MODE_PRIVATE).edit()
            .putLong(SLEEP_END_AT, endAt).apply()
        scheduleSleepAlarm(context, endAt)
        runSleepCountdown(endAt)
    }

    private var appContext: Context? = null

    private fun runSleepCountdown(endAt: Long) {
        sleepTimerJob?.cancel()
        sleepTimerJob = scope.launch {
            while (true) {
                val remaining = (endAt - System.currentTimeMillis()).coerceAtLeast(0L)
                _sleepTimerRemainingMs.value = remaining
                if (remaining <= 0L) break
                delay(minOf(1_000L, remaining))
            }
            appContext?.getSharedPreferences(SLEEP_PREFS, Context.MODE_PRIVATE)?.edit()?.remove(SLEEP_END_AT)?.apply()
            appContext?.let { cancelSleepAlarm(it) }
            appContext?.let { pauseWhenConnected(it) }
            _sleepTimerRemainingMs.value = null
            sleepTimerJob = null
        }
    }

    private fun cancelSleepAlarm(context: Context) {
        val alarm = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        alarm.cancel(sleepPendingIntent(context))
    }

    fun restoreSleepTimer(context: Context) {
        appContext = context.applicationContext
        val prefs = appContext!!.getSharedPreferences(SLEEP_PREFS, Context.MODE_PRIVATE)
        val endAt = prefs.getLong(SLEEP_END_AT, 0L)
        if (endAt <= 0L) return
        if (endAt <= System.currentTimeMillis()) {
            prefs.edit().remove(SLEEP_END_AT).apply()
            cancelSleepAlarm(appContext!!)
            pauseWhenConnected(appContext!!)
        } else {
            scheduleSleepAlarm(appContext!!, endAt)
            runSleepCountdown(endAt)
        }
    }

    /** Called by the alarm receiver even if the UI process was reclaimed. */
    fun pauseWhenConnected(context: Context) {
        appContext = context.applicationContext
        if (controller != null) { controller?.pause(); return }
        init(context.applicationContext)
        val future = controllerFuture ?: return
        Futures.addCallback(future, object : FutureCallback<MediaController> {
            override fun onSuccess(mediaController: MediaController?) { mediaController?.pause() }
            override fun onFailure(t: Throwable) { _playbackError.value = "No se pudo pausar al terminar el temporizador: ${t.localizedMessage}" }
        }, MoreExecutors.directExecutor())
    }

    fun cancelSleepTimer() {
        sleepTimerJob?.cancel()
        sleepTimerJob = null
        _sleepTimerRemainingMs.value = null
        appContext?.getSharedPreferences(SLEEP_PREFS, Context.MODE_PRIVATE)?.edit()?.remove(SLEEP_END_AT)?.apply()
        appContext?.let { cancelSleepAlarm(it) }
    }

    /** Keep the MediaSession alive when the Activity is closed. */
    fun release() {
        // Deliberately do not release the MediaController here: playback must outlive the UI.
    }
}
