package com.pokke.music.ui.player

import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import coil.compose.AsyncImage
import com.pokke.music.data.model.Song

@Composable
internal fun NaliCustomPlayer(
    song: Song, cover: String?, accent: Color, background: Color, coverStyle: String,
    isPlaying: Boolean, positionMs: Long, durationMs: Long, preview: Boolean,
    onClose: () -> Unit, onPlayPause: () -> Unit, onPrevious: () -> Unit, onNext: () -> Unit,
    onSeek: (Long) -> Unit, onOpenThemes: () -> Unit, onOpenQueue: () -> Unit, onOpenLyrics: () -> Unit,
) {
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences("nali_player_layout", android.content.Context.MODE_PRIVATE) }
    var editing by remember { mutableStateOf(false) }
    var corner by remember { mutableFloatStateOf(prefs.getFloat("corner", if (coverStyle == "circle") 140f else if (coverStyle == "square") 0f else 24f)) }
    var blur by remember { mutableFloatStateOf(prefs.getFloat("blur", 30f)) }
    var version by remember { mutableIntStateOf(0) }

    // Bloque que en modo edición se arrastra y se agranda con dos dedos.
    @Composable
    fun Piece(id: String, x: Float, y: Float, content: @Composable () -> Unit) {
        var pos by remember(version) { mutableStateOf(Offset(prefs.getFloat(id + "x", x), prefs.getFloat(id + "y", y))) }
        var scale by remember(version) { mutableFloatStateOf(prefs.getFloat(id + "s", 1f)) }
        Box(Modifier.offset(pos.x.dp, pos.y.dp).graphicsLayer { scaleX = scale; scaleY = scale }) {
            content()
            if (editing) Box(Modifier.matchParentSize().border(1.dp, accent).pointerInput(version) {
                detectTransformGestures { _, pan, zoom, _ ->
                    pos += Offset(pan.x.toDp().value, pan.y.toDp().value) * scale
                    scale = (scale * zoom).coerceIn(.4f, 2.2f)
                    prefs.edit().putFloat(id + "x", pos.x).putFloat(id + "y", pos.y).putFloat(id + "s", scale).apply()
                }
            })
        }
    }

    Box(Modifier.fillMaxSize().background(background)) {
        AsyncImage(cover, null, Modifier.fillMaxSize().blur(blur.dp).alpha(.35f), contentScale = ContentScale.Crop)
        Piece("cover", 40f, 80f) { AsyncImage(cover, null, Modifier.size(280.dp).clip(RoundedCornerShape(corner.dp)), contentScale = ContentScale.Crop) }
        Piece("title", 32f, 390f) {
            Column(Modifier.width(296.dp)) {
                Text(song.title, color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(song.artist, color = Color.LightGray, maxLines = 1)
            }
        }
        Piece("progress", 32f, 460f) {
            Slider(if (durationMs > 0) (positionMs.toFloat() / durationMs).coerceIn(0f, 1f) else 0f, { onSeek((durationMs * it).toLong()) },
                Modifier.width(296.dp), colors = SliderDefaults.colors(thumbColor = accent, activeTrackColor = accent))
        }
        Piece("controls", 70f, 530f) {
            Row(horizontalArrangement = Arrangement.spacedBy(24.dp), verticalAlignment = Alignment.CenterVertically) {
                TextButton(onPrevious) { Text("⏮", color = Color.White, fontSize = 28.sp) }
                FilledIconButton(onPlayPause, Modifier.size(68.dp), colors = IconButtonDefaults.filledIconButtonColors(containerColor = accent)) { Text(if (isPlaying) "❚❚" else "▶", color = Color.Black, fontSize = 22.sp) }
                TextButton(onNext) { Text("⏭", color = Color.White, fontSize = 28.sp) }
            }
        }
        Row(Modifier.fillMaxWidth().padding(8.dp), horizontalArrangement = Arrangement.SpaceBetween) {
            TextButton(onClose) { Text("Cerrar", color = Color.White) }
            TextButton({ editing = !editing }) { Text(if (editing) "Listo" else "Editar", color = accent) }
            TextButton(onOpenThemes) { Text("Temas", color = Color.White) }
        }
        Column(Modifier.align(Alignment.BottomCenter).padding(16.dp)) {
            if (editing) {
                Text("Esquinas de portada", color = Color.White, fontSize = 11.sp)
                Slider(corner, { corner = it; prefs.edit().putFloat("corner", it).apply() }, valueRange = 0f..140f)
                Text("Difuminado (Android 12+)", color = Color.White, fontSize = 11.sp)
                Slider(blur, { blur = it; prefs.edit().putFloat("blur", it).apply() }, valueRange = 0f..80f)
                TextButton({ prefs.edit().clear().apply(); corner = 24f; blur = 30f; version++ }) { Text("Restablecer", color = accent) }
            } else Row {
                TextButton(onOpenLyrics) { Text("Letras", color = Color.White) }
                TextButton(onOpenQueue) { Text("Cola", color = Color.White) }
            }
        }
    }
}
