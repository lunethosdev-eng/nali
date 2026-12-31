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
import android.content.Context
import android.media.AudioManager
import android.view.HapticFeedbackConstants
import kotlin.math.*

@Composable
internal fun NaliIPodPlayer(
    song: Song, cover: String?, isPlaying: Boolean, positionMs: Long, durationMs: Long, preview: Boolean,
    onClose: () -> Unit, onPlayPause: () -> Unit, onPrevious: () -> Unit, onNext: () -> Unit,
    onSeek: (Long) -> Unit, onOpenThemes: () -> Unit, onOpenLyrics: () -> Unit,
) {
    val view = LocalView.current
    val audio = LocalContext.current.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    val queue by com.pokke.music.player.PlayerController.queue.collectAsState()
    var screen by remember { mutableStateOf("now") } // now, menu, songs
    var index by remember { mutableIntStateOf(0) }
    var volume by remember { mutableIntStateOf(audio.getStreamVolume(AudioManager.STREAM_MUSIC)) }
    val menu = listOf("Ahora suena", "Canciones", "Letras", "Temas", "Salir")
    val items = if (screen == "songs") queue.map { it.title } else menu
    fun tick() { view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK) }

    fun turn(step: Int) {
        if (screen == "now") {
            audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, if (step > 0) AudioManager.ADJUST_RAISE else AudioManager.ADJUST_LOWER, 0)
            volume = audio.getStreamVolume(AudioManager.STREAM_MUSIC)
        } else index = (index + step).coerceIn(0, (items.size - 1).coerceAtLeast(0))
        tick()
    }
    fun select() {
        tick()
        if (screen == "songs") { com.pokke.music.player.PlayerController.playQueueItem(index); screen = "now" }
        else if (screen == "menu") when (index) {
            0 -> screen = "now"
            1 -> { screen = "songs"; index = 0 }
            2 -> onOpenLyrics()
            3 -> onOpenThemes()
            else -> onClose()
        }
    }
    fun tap(p: Offset, size: Float) {
        val x = p.x - size / 2; val y = p.y - size / 2
        if (hypot(x, y) < size * .19f) select()
        else if (abs(x) > abs(y)) { tick(); if (x > 0) onNext() else onPrevious() }
        else if (y < 0) { tick(); screen = if (screen == "menu") "now" else "menu"; index = 0 }
        else { tick(); onPlayPause() }
    }
    val turnNow by rememberUpdatedState(::turn)
    val tapNow by rememberUpdatedState(::tap)
    val positionNow by rememberUpdatedState(positionMs)

    Column(
        Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color(0xFFE9EBEF), Color(0xFFB9BEC8)))).padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.SpaceEvenly,
    ) {
        Column(Modifier.fillMaxWidth().height(260.dp).clip(RoundedCornerShape(12.dp)).border(6.dp, Color(0xFF17181C), RoundedCornerShape(12.dp)).background(Color.White).padding(6.dp)) {
            Text((if (isPlaying) "▶  " else "❚❚  ") + if (screen == "now") "Ahora suena" else if (screen == "songs") "Canciones" else "iPod",
                Modifier.fillMaxWidth().background(Color(0xFFD5D9E0)).padding(6.dp), color = Color.Black, fontSize = 13.sp, fontWeight = FontWeight.Bold)
            if (screen == "now") {
                Row(Modifier.weight(1f).padding(10.dp), verticalAlignment = Alignment.CenterVertically) {
                    AsyncImage(cover, null, Modifier.size(112.dp), contentScale = ContentScale.Crop)
                    Column(Modifier.padding(start = 12.dp)) {
                        Text(song.title, color = Color.Black, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Text(song.artist, color = Color.DarkGray, fontSize = 13.sp, maxLines = 1)
                        Text("Volumen $volume", color = Color.Gray, fontSize = 11.sp)
                    }
                }
                Box(Modifier.fillMaxWidth().padding(12.dp).height(5.dp).background(Color.LightGray)) { Box(Modifier.fillMaxWidth(if (durationMs > 0) (positionMs.toFloat() / durationMs).coerceIn(0f, 1f) else 0f).fillMaxHeight().background(Color(0xFF2F7CF6))) }
            } else {
                val first = (index - 4).coerceAtLeast(0)
                items.drop(first).take(6).forEachIndexed { i, label ->
                    val on = first + i == index
                    Text(label, Modifier.fillMaxWidth().background(if (on) Color(0xFF2F7CF6) else Color.White).padding(7.dp),
                        color = if (on) Color.White else Color.Black, fontSize = 14.sp, maxLines = 1)
                }
            }
        }
        Box(Modifier.size(260.dp).clip(CircleShape).background(Color.White)
            .pointerInput(preview) {
                var last = 0f; var travel = 0f
                fun angle(p: Offset) = Math.toDegrees(atan2(p.y - size.height / 2f, p.x - size.width / 2f).toDouble()).toFloat()
                detectDragGestures(onDragStart = { last = angle(it); travel = 0f }) { change, _ ->
                    change.consume()
                    val now = angle(change.position)
                    travel += (now - last + 540f) % 360f - 180f
                    last = now
                    while (abs(travel) >= 24f) { val step = if (travel > 0) 1 else -1; turnNow(step); travel -= 24f * step }
                }
            }
            .pointerInput(preview) {
                detectTapGestures(
                    onTap = { tapNow(it, size.width.toFloat()) },
                    onLongPress = { onSeek((positionNow + if (it.x > size.width / 2) 10_000L else -10_000L).coerceAtLeast(0L)) },
                )
            }, contentAlignment = Alignment.Center) {
            val ink = Color(0xFF8A909A)
            Text("MENU", Modifier.align(Alignment.TopCenter).padding(top = 20.dp), color = ink, fontWeight = FontWeight.Bold)
            Text("⏮", Modifier.align(Alignment.CenterStart).padding(start = 22.dp), color = ink, fontSize = 20.sp)
            Text("⏭", Modifier.align(Alignment.CenterEnd).padding(end = 22.dp), color = ink, fontSize = 20.sp)
            Text("⏯", Modifier.align(Alignment.BottomCenter).padding(bottom = 18.dp), color = ink, fontSize = 20.sp)
            Box(Modifier.size(98.dp).clip(CircleShape).background(Color(0xFFD5D9E0)))
        }
    }
}
