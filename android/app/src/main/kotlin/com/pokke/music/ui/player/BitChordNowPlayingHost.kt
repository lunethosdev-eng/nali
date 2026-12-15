package com.pokke.music.ui.player

import android.content.Intent
import android.widget.Toast
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.music.bitchord.data.lyrics.LyricLine as BitChordLyricLine
import com.music.bitchord.data.lyrics.LyricsSource
import com.music.bitchord.data.model.LikeStatus
import com.music.bitchord.data.model.Song as BitChordSong
import com.music.bitchord.playback.PlaybackPosition
import com.music.bitchord.ui.LyricsProviderState
import com.music.bitchord.ui.player.NowPlayingScreen
import com.pokke.music.data.model.Song
import com.pokke.music.data.remote.MusicMetadataApi
import com.pokke.music.data.remote.CoverResolver
import com.pokke.music.data.remote.CoverUrls
import com.pokke.music.data.repository.AuthRepository
import com.pokke.music.data.repository.LocalLibraryStore
import com.pokke.music.player.PlayerController
import com.pokke.music.player.PokkeAndroidPlayerHost
import com.pokke.music.ui.sheets.OverflowMenuSheet
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Bridges Pokke's Media3 controller and data model into BitChord's original NowPlayingScreen. */
@Composable
fun BitChordNowPlayingHost(
    authRepository: AuthRepository,
    onClose: () -> Unit,
    onOpenQueue: () -> Unit,
    onOpenLyrics: () -> Unit,
    onRequireLogin: () -> Unit,
    onOpenArtist: (artistName: String) -> Unit = {},
) {
    val context = LocalContext.current
    val configuration = LocalConfiguration.current
    val scope = rememberCoroutineScope()
    val current by PlayerController.currentSong.collectAsState()
    val playbackError by PlayerController.playbackError.collectAsState()
    val queue by PlayerController.queue.collectAsState()
    val queueIndex by PlayerController.currentIndex.collectAsState()
    val isPlaying by PlayerController.isPlaying.collectAsState()
    val positionMs by PlayerController.positionMs.collectAsState()
    val durationMs by PlayerController.durationMs.collectAsState()
    val repeatMode by PlayerController.repeatMode.collectAsState()
    val shuffleEnabled by PlayerController.shuffleEnabled.collectAsState()
    val session by authRepository.session.collectAsState()
    val playhead = remember { PlaybackPosition() }
    var lyrics by remember(current?.id) { mutableStateOf<List<BitChordLyricLine>?>(null) }
    var favorite by remember(current?.id) { mutableStateOf(false) }
    var accountName by remember { mutableStateOf<String?>(null) }
    var showMenu by remember { mutableStateOf(false) }
    var showThemeGallery by remember { mutableStateOf(false) }
    val playerPrefs = remember(context) { context.getSharedPreferences("nali_player", android.content.Context.MODE_PRIVATE) }
    var playerTheme by remember { mutableStateOf(playerPrefs.getString("player_theme", "nali") ?: "nali") }
    var playerAccent by remember { mutableIntStateOf(playerPrefs.getInt("player_theme_accent", 0xFFFC3C44.toInt())) }
    var playerBackground by remember { mutableIntStateOf(playerPrefs.getInt("player_theme_background", 0xFF08090D.toInt())) }
    var playerCoverStyle by remember { mutableStateOf(playerPrefs.getString("player_theme_cover_style", "rounded") ?: "rounded") }
    val library = remember(context) { LocalLibraryStore(context.applicationContext) }

    LaunchedEffect(positionMs, isPlaying) {
        playhead.report(positionMs)
        playhead.advancing = isPlaying
    }
    LaunchedEffect(current?.id) {
        val song = current ?: return@LaunchedEffect
        val supplied = song.lyrics.map { BitChordLyricLine(timeMs = it.timeMs, text = it.text) }
        lyrics = if (supplied.isNotEmpty()) supplied else withContext(Dispatchers.IO) {
            runCatching {
                MusicMetadataApi.lyrics(song.title, song.artist, song.album, song.durationSeconds).lines
                    .map { BitChordLyricLine(timeMs = it.timeMs, text = it.text) }
            }.getOrNull()
        }
    }
    LaunchedEffect(current?.id, session?.userId) {
        val songId = current?.id
        favorite = songId != null && session != null && authRepository.isFavorite(songId).getOrDefault(false)
    }
    LaunchedEffect(session?.userId) {
        accountName = if (session == null) null else authRepository.getProfile().getOrNull()?.displayName
    }

    val song = current
    if (song == null) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            if (!playbackError.isNullOrBlank()) Text(playbackError!!)
            else CircularProgressIndicator()
        }
        return
    }
    PokkeAndroidPlayerHost.register(song)
    var resolvedCover by remember(song.id) { mutableStateOf(CoverUrls.absolute(song.displayCoverUrl) ?: CoverResolver.cached(song.id)) }
    LaunchedEffect(song.id) {
        if (resolvedCover.isNullOrBlank()) {
            resolvedCover = withContext(Dispatchers.IO) { CoverResolver.resolve(song) }
        }
    }
    val bitSong = remember(song, resolvedCover) { song.toBitChordSong(resolvedCover) }
    val bitQueue = remember(queue) { queue.map { it.toBitChordSong(CoverUrls.absolute(it.displayCoverUrl) ?: CoverResolver.cached(it.id)) } }
    val lyricSource = if (lyrics.isNullOrEmpty()) null else LyricsSource.LRCLIB

    fun toggleFavorite() {
        if (session == null) {
            onRequireLogin()
            Toast.makeText(context, "Inicia sesión para sincronizar tus favoritos", Toast.LENGTH_SHORT).show()
        } else scope.launch {
            val next = !favorite
            authRepository.setFavorite(song, next)
                .onSuccess { favorite = next }
                .onFailure { Toast.makeText(context, it.localizedMessage ?: "No se pudo actualizar el favorito", Toast.LENGTH_SHORT).show() }
        }
    }

    if (playerTheme == "nali") {
    NowPlayingScreen(
        song = bitSong,
        isPlaying = isPlaying,
        isLoading = false,
        position = playhead,
        durationMs = durationMs,
        audioVersionSwitching = false,
        qualityUpgraded = false,
        queue = bitQueue,
        queueIndex = queueIndex.coerceIn(0, (bitQueue.size - 1).coerceAtLeast(0)),
        hasPrevious = queueIndex > 0 || positionMs > 3_000L,
        hasNext = queueIndex < bitQueue.lastIndex,
        repeatMode = repeatMode,
        shuffleEnabled = shuffleEnabled,
        autoplayEnabled = false,
        signedIn = session != null,
        accountName = accountName,
        likeStatus = if (favorite) LikeStatus.LIKE else LikeStatus.INDIFFERENT,
        onToggleLike = ::toggleFavorite,
        onPlayPause = PlayerController::togglePlayPause,
        onNext = PlayerController::playNext,
        onPrevious = PlayerController::playPrevious,
        onBlockedControl = { Toast.makeText(context, "Este control no está disponible ahora", Toast.LENGTH_SHORT).show() },
        onSeek = PlayerController::seekTo,
        onSeekFraction = PlayerController::seekToFraction,
        onToggleShuffle = PlayerController::toggleShuffle,
        onCycleRepeat = PlayerController::cycleRepeatMode,
        onToggleAutoplay = {},
        onJumpTo = PlayerController::playQueueItem,
        onRemoveFromQueue = PlayerController::removeQueueItem,
        onMoveInQueue = PlayerController::moveQueueItem,
        onClearQueue = PlayerController::clearQueue,
        onOpenMenu = { showMenu = true },
        onOpenAlbum = {},
        onOpenArtist = { _, name -> if (name.isNotBlank()) onOpenArtist(name) },
        onOpenPlaybackSource = onClose,
        onListenTogether = {},
        lyrics = lyrics,
        lyricsSource = lyricSource,
        lyricsProviderStates = if (lyricSource == null) emptyMap() else mapOf(lyricSource to LyricsProviderState.FOUND),
        onSelectLyricsProvider = {},
        lyricsUnavailable = lyrics.isNullOrEmpty(),
        lyricsOffsetOpen = false,
        onDismissLyricsOffset = {},
        windowWidth = configuration.screenWidthDp.dp,
        windowHeight = configuration.screenHeightDp.dp,
        menuOpen = { showMenu },
        onArtworkLongPress = { showThemeGallery = true },
    )
    } else {
        NaliAlternatePlayerScreen(
            themeId = playerTheme,
            accentArgb = playerAccent,
            backgroundArgb = playerBackground,
            coverStyle = playerCoverStyle,
            song = song,
            isPlaying = isPlaying,
            positionMs = positionMs,
            durationMs = durationMs,
            onClose = onClose,
            onPlayPause = PlayerController::togglePlayPause,
            onPrevious = PlayerController::playPrevious,
            onNext = PlayerController::playNext,
            onSeek = PlayerController::seekTo,
            onOpenThemes = { showThemeGallery = true },
            onOpenQueue = onOpenQueue,
            onOpenLyrics = onOpenLyrics,
            onArtworkLongPress = { showThemeGallery = true },
        )
    }

    if (showThemeGallery) {
        NaliPlayerThemeGallery(
            currentTheme = playerTheme,
            currentAccent = playerAccent,
            currentBackground = playerBackground,
            currentCoverStyle = playerCoverStyle,
            onDismiss = { showThemeGallery = false },
            onDone = { themeId, accent, background, coverStyle ->
                playerPrefs.edit().putString("player_theme", themeId)
                    .putInt("player_theme_accent", accent)
                    .putInt("player_theme_background", background)
                    .putString("player_theme_cover_style", coverStyle)
                    .apply()
                playerTheme = themeId
                playerAccent = accent
                playerBackground = background
                playerCoverStyle = coverStyle
                showThemeGallery = false
            },
        )
    }

    // Small invisible top-edge drag target: it closes the native player with
    // the familiar pull-down gesture without intercepting lyrics/queue scrolling.
    Box(
        modifier = Modifier.fillMaxSize(),
        contentAlignment = Alignment.TopCenter,
    ) {
        Box(
            modifier = Modifier
                .padding(top = 8.dp)
                .size(width = 190.dp, height = 42.dp)
                .pointerInput(onClose) {
                    var drag = 0f
                    detectVerticalDragGestures(
                        onVerticalDrag = { change, amount ->
                            if (amount > 0) drag += amount
                            change.consume()
                        },
                        onDragEnd = {
                            if (drag > 64.dp.toPx()) onClose()
                            drag = 0f
                        },
                        onDragCancel = { drag = 0f },
                    )
                },
        )
    }

    if (showMenu) {
        // Approximate ⋯ button (top-right) so the Liquid drop menu anchors under
        // the overflow control. Does NOT change NowPlayingScreen UI layout.
        val density = context.resources.displayMetrics.density
        val screenW = configuration.screenWidthDp * density
        // Anchor under the native ⋯ control so the menu grows like a drop from that button.
        val topInset = 10f * density
        val btn = 44f * density
        val margin = 10f * density
        val overflowAnchor = androidx.compose.ui.geometry.Rect(
            left = screenW - margin - btn,
            top = topInset,
            right = screenW - margin,
            bottom = topInset + btn,
        )
        OverflowMenuSheet(
            anchorRect = overflowAnchor,
            onDismiss = { showMenu = false },
            onShareSong = {
                showMenu = false
                val text = "${song.title} — ${song.artist}"
                context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text), "Compartir canción"))
            },
            onFavorite = { showMenu = false; toggleFavorite() },
            onDownload = {
                showMenu = false
                scope.launch {
                    runCatching { library.download(song) }
                        .onSuccess { Toast.makeText(context, "Descarga añadida a la cola", Toast.LENGTH_SHORT).show() }
                        .onFailure { Toast.makeText(context, it.localizedMessage ?: "No se pudo descargar", Toast.LENGTH_LONG).show() }
                }
            },
            onPlayNext = { PlayerController.addToQueue(song, playNext = true); showMenu = false },
            onAddToQueue = { PlayerController.addToQueue(song); showMenu = false },
            onAddToPlaylist = { showMenu = false; Toast.makeText(context, "Abre Biblioteca para administrar tus playlists", Toast.LENGTH_SHORT).show() },
            onSleepTimer = { PlayerController.startSleepTimer(30); showMenu = false; Toast.makeText(context, "Temporizador de 30 minutos iniciado", Toast.LENGTH_SHORT).show() },
            onRemoveFromQueue = { PlayerController.removeQueueItem(queueIndex); showMenu = false },
            onSongInfo = { showMenu = false },
            glass = true,
        )
    }
}

private fun Song.toBitChordSong(resolvedCover: String? = null) = BitChordSong(
    videoId = youtubeId ?: id,
    title = title,
    artist = artist,
    thumbnailUrl = resolvedCover?.takeIf { it.isNotBlank() }
        ?: coverUrl?.takeIf { it.isNotBlank() }
        ?: displayCoverUrl
        ?: youtubeId?.takeIf { it.isNotBlank() }?.let { "https://i.ytimg.com/vi/$it/hqdefault.jpg" },
    durationText = durationSeconds.takeIf { it > 0 }?.let { seconds -> "%d:%02d".format(seconds / 60, seconds % 60) },
    albumName = album,
)
