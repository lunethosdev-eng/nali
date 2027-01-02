package com.pokke.music.ui.player

import android.content.Intent
import android.content.SharedPreferences
import android.widget.Toast
import androidx.compose.material3.AlertDialog
import androidx.compose.ui.window.Dialog
import androidx.compose.material3.TextButton
import androidx.compose.material3.Slider
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import coil.compose.AsyncImage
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
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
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
import com.music.bitchord.data.lyrics.LyricsRepository
import com.music.bitchord.data.model.LikeStatus
import com.music.bitchord.data.model.Song as BitChordSong
import com.music.bitchord.playback.PlaybackPosition
import com.music.bitchord.ui.LyricsProviderState
import com.music.bitchord.ui.player.NowPlayingScreen
import com.pokke.music.data.model.Song
import com.pokke.music.data.remote.MusicMetadataApi
import com.pokke.music.data.remote.CoverResolver
import com.pokke.music.data.remote.CoverUrls
import com.pokke.music.data.model.Playlist
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.unit.sp
import androidx.compose.ui.text.font.FontWeight
import com.pokke.music.data.repository.AuthRepository
import com.pokke.music.data.repository.LocalLibraryStore
import com.pokke.music.player.PlayerController
import com.pokke.music.player.PokkeAndroidPlayerHost
import com.pokke.music.ui.sheets.OverflowMenuSheet
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Bridges Pokke's Media3 controller and data model into BitChord's original NowPlayingScreen. */
@OptIn(ExperimentalMaterial3Api::class)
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
    var activeLyricsSource by remember(current?.id) { mutableStateOf<LyricsSource?>(null) }
    val lyricsProviderStates = remember(current?.id) {
        mutableStateMapOf<LyricsSource, LyricsProviderState>()
    }
    val flutterPrefs = remember(context) {
        context.getSharedPreferences("FlutterSharedPreferences", android.content.Context.MODE_PRIVATE)
    }
    var selectedLyricsProvider by remember(flutterPrefs) {
        mutableStateOf(flutterPrefs.getString("flutter.primary_lyrics_provider", "lrclib") ?: "lrclib")
    }
    var favorite by remember(current?.id) { mutableStateOf(false) }
    var accountName by remember { mutableStateOf<String?>(null) }
    var showMenu by remember { mutableStateOf(false) }
    var menuAnchorRect by remember { mutableStateOf<androidx.compose.ui.geometry.Rect?>(null) }
    var showDownloadPicker by remember { mutableStateOf(false) }
    var showPlaylistPicker by remember { mutableStateOf(false) }
    var showSleepTimer by remember { mutableStateOf(false) }
    var showSongInfo by remember { mutableStateOf(false) }
    var showCastPicker by remember { mutableStateOf(false) }
    var timerMinutes by remember { mutableIntStateOf(30) }
    var playlists by remember { mutableStateOf<List<Playlist>>(emptyList()) }
    var menuMessage by remember { mutableStateOf<String?>(null) }
    var artistInfo by remember { mutableStateOf<MusicMetadataApi.ArtistInfo?>(null) }
    var artistInfoLoading by remember { mutableStateOf(false) }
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
    // Flutter SharedPreferences is the single persisted source of truth for the
    // primary provider. This listener also covers split-screen/settings changes
    // while the native player is still alive.
    DisposableEffect(flutterPrefs) {
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { prefs, key ->
            if (key == "flutter.primary_lyrics_provider") {
                val next = prefs.getString(key, "lrclib") ?: "lrclib"
                if (next != selectedLyricsProvider) selectedLyricsProvider = next
            }
        }
        flutterPrefs.registerOnSharedPreferenceChangeListener(listener)
        onDispose { flutterPrefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }

    LaunchedEffect(current?.id, selectedLyricsProvider) {
        val track = current ?: return@LaunchedEffect
        val sourceById = LyricsSource.offered.associateBy { it.name.lowercase() }
        val primary = sourceById[selectedLyricsProvider] ?: LyricsSource.LRCLIB
        // Read through all to tolerate old/corrupt preference types. getStringSet() throws
        // ClassCastException when a previous app version stored this key as a String.
        val backupKey = "flutter.lyrics_backup_providers"
        val rawBackups = flutterPrefs.all[backupKey]
        val parsedBackups = (rawBackups as? Set<*>)?.mapNotNull { it as? String }?.toSet()
        val savedBackups = parsedBackups ?: setOf("better_lyrics", "lyrics_plus", "lrclib")
        // Repair the stored type as well, so Flutter's getStringList() cannot hit the same
        // legacy value later in Settings.
        if (parsedBackups == null || (rawBackups as? Set<*>)?.size != parsedBackups.size) {
            flutterPrefs.edit().putStringSet(backupKey, savedBackups).apply()
        }
        val orderedSources = (listOf(primary) + savedBackups.mapNotNull(sourceById::get))
            .distinct()
        val sources = orderedSources.toSet()
        lyricsProviderStates.clear()
        orderedSources.forEach { lyricsProviderStates[it] = LyricsProviderState.NOT_FETCHED }
        activeLyricsSource = null
        lyrics = null

        val nativeResult = withContext(Dispatchers.IO) {
            try {
                LyricsRepository.lyrics(
                    videoId = track.youtubeId ?: track.id,
                    title = track.title,
                    artist = track.artist,
                    durationMs = track.durationSeconds.coerceAtLeast(0).toLong() * 1000L,
                    album = track.album,
                    sources = sources,
                    order = orderedSources,
                    prioritizeSyllableSync = true,
                    onSourceStarted = { source ->
                        lyricsProviderStates[source] = LyricsProviderState.FETCHING
                    },
                    onSourceResult = { source, result ->
                        lyricsProviderStates[source] = if (result == null) LyricsProviderState.NOT_FOUND else LyricsProviderState.FOUND
                    },
                    onSourceCancelled = { source ->
                        lyricsProviderStates[source] = LyricsProviderState.NOT_FETCHED
                    },
                )
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                null
            }
        }
        if (nativeResult != null && nativeResult.lines.isNotEmpty()) {
            activeLyricsSource = nativeResult.source
            lyrics = nativeResult.lines
        } else {
            val supplied = track.lyrics.map { BitChordLyricLine(timeMs = it.timeMs, text = it.text) }
            lyrics = if (supplied.isNotEmpty()) supplied else withContext(Dispatchers.IO) {
                runCatching {
                    MusicMetadataApi.lyrics(track.title, track.artist, track.album, track.durationSeconds).lines
                        .map { BitChordLyricLine(timeMs = it.timeMs, text = it.text) }
                }.getOrNull()
            }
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
    val lyricSource = activeLyricsSource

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
        onMenuAnchorChanged = { menuAnchorRect = it },
        onOpenAlbum = {},
        onOpenArtist = { _, name -> if (name.isNotBlank()) onOpenArtist(name) },
        onOpenPlaybackSource = onClose,
        onListenTogether = {},
        lyrics = lyrics,
        lyricsSource = lyricSource,
        lyricsProviderStates = lyricsProviderStates,
        onSelectLyricsProvider = { source ->
            val providerId = source.name.lowercase()
            // Write the same key used by Flutter's SettingsService, so the
            // selected source is reflected when Flutter resumes.
            flutterPrefs.edit().putString("flutter.primary_lyrics_provider", providerId).apply()
            selectedLyricsProvider = providerId
        },
        lyricsUnavailable = lyrics.isNullOrEmpty(),
        lyricsOffsetOpen = false,
        onDismissLyricsOffset = {},
        windowWidth = configuration.screenWidthDp.dp,
        windowHeight = configuration.screenHeightDp.dp,
        menuOpen = { showMenu },
        onArtworkLongPress = { showThemeGallery = true },
        onArtworkBoundsChanged = { bounds ->
            (context as? BitChordPlayerActivity)?.updateSharedCoverBounds(bounds)
        },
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

    val hostView = androidx.compose.ui.platform.LocalView.current
    // El contenido sigue al dedo y se desvanece con desenfoque progresivo.
    fun follow(offset: Float) {
        val progress = (offset / hostView.height.coerceAtLeast(1)).coerceIn(0f, 1f)
        hostView.translationY = offset
        hostView.alpha = 1f - progress * 0.6f
        if (android.os.Build.VERSION.SDK_INT >= 31) {
            val radius = progress * 60f
            hostView.setRenderEffect(
                if (radius < 1f) null else android.graphics.RenderEffect.createBlurEffect(
                    radius, radius, android.graphics.Shader.TileMode.CLAMP,
                ),
            )
        }
    }
    androidx.compose.runtime.DisposableEffect(hostView) { onDispose { follow(0f) } }

    // Small invisible top-edge drag target: it closes the native player with
    // the familiar pull-down gesture without intercepting lyrics/queue scrolling.
    Box(
        modifier = Modifier.fillMaxSize(),
        contentAlignment = Alignment.TopCenter,
    ) {
        Box(
            modifier = Modifier
                .padding(top = 8.dp)
                .size(width = 240.dp, height = 72.dp)
                .pointerInput(onClose) {
                    var drag = 0f
                    detectVerticalDragGestures(
                        onVerticalDrag = { change, amount ->
                            drag = (drag + amount).coerceAtLeast(0f)
                            follow(drag)
                            change.consume()
                        },
                        onDragEnd = {
                            if (drag > 120.dp.toPx()) {
                                hostView.performHapticFeedback(android.view.HapticFeedbackConstants.LONG_PRESS)
                                onClose()
                            } else {
                                follow(0f)
                            }
                            drag = 0f
                        },
                        onDragCancel = { drag = 0f; follow(0f) },
                    )
                },
        )
    }

    if (showMenu) {
        // Use the measured button bounds from BitChord itself. The header moves
        // when lyrics expand/collapse and on landscape; never guess its position.
        OverflowMenuSheet(
            anchorRect = menuAnchorRect,
            onDismiss = { showMenu = false },
            onShareSong = {
                showMenu = false
                val text = "${song.title} — ${song.artist}"
                context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text), "Compartir canción"))
            },
            onFavorite = { showMenu = false; toggleFavorite() },
            onDownload = { showMenu = false; showDownloadPicker = true },
            onPlayNext = { PlayerController.addToQueue(song, playNext = true); showMenu = false },
            onAddToQueue = { PlayerController.addToQueue(song); showMenu = false },
            onAddToPlaylist = {
                showMenu = false
                if (session == null) onRequireLogin() else scope.launch {
                    authRepository.getPlaylists().onSuccess { playlists = it; showPlaylistPicker = true }
                        .onFailure { menuMessage = it.localizedMessage ?: "No se pudieron cargar tus playlists" }
                }
            },
            onSleepTimer = { showMenu = false; showSleepTimer = true },
            onRemoveFromQueue = { PlayerController.removeQueueItem(queueIndex); showMenu = false },
            onSongInfo = { showMenu = false; showSongInfo = true },
            onCast = { showMenu = false; showCastPicker = true },
            glass = true,
        )
    }

    if (showCastPicker) CastRoutePickerDialog(onDismiss = { showCastPicker = false })

    if (showDownloadPicker) {
        Dialog(onDismissRequest = { showDownloadPicker = false }) {
            Column(
                Modifier.fillMaxWidth()
                    .background(
                        Brush.linearGradient(listOf(Color(0xFF292832), Color(0xFF19191F), Color(0xFF24212B))),
                        RoundedCornerShape(30.dp)
                    )
                    .border(1.dp, Brush.linearGradient(listOf(Color.White.copy(.25f), Color.White.copy(.06f))), RoundedCornerShape(30.dp))
                    .padding(22.dp)
            ) {
                Text("Descargar canción", color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.SemiBold)
                Spacer(Modifier.size(7.dp))
                Text("Elige dónde quieres guardar esta canción.", color = Color.White.copy(.64f), fontSize = 14.sp)
                Spacer(Modifier.size(20.dp))
                DownloadDestinationOption(
                    symbol = "◉",
                    title = "Dentro de Nali",
                    subtitle = "Offline · caché privado de la aplicación",
                    onClick = {
                        showDownloadPicker = false
                        scope.launch {
                            runCatching { library.download(song) }
                                .onSuccess { Toast.makeText(context, "Descarga guardada dentro de Nali", Toast.LENGTH_SHORT).show() }
                                .onFailure { Toast.makeText(context, it.localizedMessage ?: "No se pudo descargar", Toast.LENGTH_LONG).show() }
                        }
                    }
                )
                Spacer(Modifier.size(10.dp))
                DownloadDestinationOption(
                    symbol = "↓",
                    title = "Almacenamiento del dispositivo",
                    subtitle = "Guardar archivo en Música/Nali",
                    onClick = {
                        showDownloadPicker = false
                        scope.launch {
                            runCatching { library.downloadToPublicMusic(song) }
                                .onSuccess { Toast.makeText(context, "Guardada en Music/Nali", Toast.LENGTH_LONG).show() }
                                .onFailure { Toast.makeText(context, it.localizedMessage ?: "No se pudo guardar en Music/Nali", Toast.LENGTH_LONG).show() }
                        }
                    }
                )
                Spacer(Modifier.size(14.dp))
                TextButton(onClick = { showDownloadPicker = false }, modifier = Modifier.align(Alignment.End)) { Text("Cerrar", color = Color(0xFFC4B5FD)) }
            }
        }
    }
    if (showPlaylistPicker) {
        AlertDialog(
            onDismissRequest = { showPlaylistPicker = false },
            title = { Text("Agregar a playlist", color = Color.White) },
            text = {
                if (playlists.isEmpty()) Text("No tienes playlists disponibles. Crea una desde Biblioteca.", color = Color.White.copy(.72f))
                else Column { playlists.forEach { playlist ->
                    TextButton(onClick = { scope.launch {
                        authRepository.addSongToPlaylist(playlist.id, song)
                            .onSuccess { showPlaylistPicker = false; Toast.makeText(context, "Agregada a ${playlist.name}", Toast.LENGTH_SHORT).show() }
                            .onFailure { menuMessage = it.localizedMessage ?: "No se pudo agregar la canción" }
                    } }) { Text("${playlist.name} · ${playlist.songCount}") }
                } }
            },
            confirmButton = { TextButton(onClick = { showPlaylistPicker = false }) { Text("Cerrar") } },
            containerColor = Color(0xFF242328), titleContentColor = Color.White, textContentColor = Color.White,
        )
    }
    if (showSleepTimer) {
        AlertDialog(
            onDismissRequest = { showSleepTimer = false },
            title = { Text("Temporizador de apagado", color = Color.White) },
            text = { Column {
                Text("La reproducción se pausará al terminar el tiempo.", color = Color.White.copy(.72f))
                Slider(value = timerMinutes.toFloat(), onValueChange = { timerMinutes = it.toInt().coerceIn(1, 180) }, valueRange = 1f..180f)
                Text("$timerMinutes minutos", color = Color.White)
            } },
            confirmButton = { TextButton(onClick = { PlayerController.startSleepTimer(timerMinutes); showSleepTimer = false; Toast.makeText(context, "Temporizador activado", Toast.LENGTH_SHORT).show() }) { Text("Iniciar") } },
            dismissButton = { TextButton(onClick = { PlayerController.cancelSleepTimer(); showSleepTimer = false }) { Text("Cancelar") } },
            containerColor = Color(0xFF242328), titleContentColor = Color.White, textContentColor = Color.White,
        )
    }
    LaunchedEffect(showSongInfo, song.artist) {
        if (showSongInfo) {
            artistInfoLoading = true
            artistInfo = withContext(Dispatchers.IO) { runCatching { MusicMetadataApi.artistInfo(song.artist) }.getOrNull() }
            artistInfoLoading = false
        }
    }
    if (showSongInfo) {
        AlertDialog(
            onDismissRequest = { showSongInfo = false },
            title = { Text("Información de la canción", color = Color.White) },
            text = { Column {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    AsyncImage(model = artistInfo?.image ?: resolvedCover, contentDescription = "Portada", modifier = Modifier.size(72.dp).clip(RoundedCornerShape(14.dp)), contentScale = ContentScale.Crop)
                    Spacer(Modifier.width(12.dp))
                    Column {
                        Text(song.title, color = Color.White, fontWeight = FontWeight.Bold)
                        Text(artistInfo?.name ?: song.artist, color = Color.White.copy(.7f), fontSize = 13.sp)
                        Text("${song.album ?: "Álbum desconocido"} · ${song.durationSeconds / 60}:${(song.durationSeconds % 60).toString().padStart(2, '0')}", color = Color.White.copy(.5f), fontSize = 11.sp)
                    }
                }
                Spacer(Modifier.size(10.dp))
                Text("Sobre el artista", color = Color.White, fontWeight = FontWeight.SemiBold)
                Text(if (artistInfoLoading) "Cargando información…" else artistInfo?.description ?: "No hay biografía pública disponible.", color = Color.White.copy(.72f), fontSize = 13.sp)
                artistInfo?.albums?.let { Text("Álbumes publicados: $it", color = Color.White.copy(.55f), fontSize = 12.sp) }
            } },
            confirmButton = { TextButton(onClick = { showSongInfo = false }) { Text("Cerrar") } },
            containerColor = Color(0xFF242328), titleContentColor = Color.White, textContentColor = Color.White,
        )
    }
    if (menuMessage != null) {
        AlertDialog(onDismissRequest = { menuMessage = null }, text = { Text(menuMessage.orEmpty()) }, confirmButton = { TextButton(onClick = { menuMessage = null }) { Text("Aceptar") } })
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


@Composable
private fun DownloadDestinationOption(
    symbol: String,
    title: String,
    subtitle: String,
    onClick: () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth()
            .clip(RoundedCornerShape(20.dp))
            .background(Color.White.copy(.075f))
            .clickable(onClick = onClick)
            .padding(horizontal = 15.dp, vertical = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier.size(42.dp).clip(RoundedCornerShape(14.dp)).background(Color.White.copy(.09f)),
            contentAlignment = Alignment.Center,
        ) { Text(symbol, color = Color.White, fontSize = 21.sp, fontWeight = FontWeight.Medium) }
        Spacer(Modifier.width(13.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
            Spacer(Modifier.size(3.dp))
            Text(subtitle, color = Color.White.copy(.58f), fontSize = 11.sp)
        }
    }
}
