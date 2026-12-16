package com.pokke.music.ui.player

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.gestures.awaitFirstDown
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import coil.compose.AsyncImage
import com.pokke.music.data.model.Song
import kotlin.math.abs

internal data class NaliPlayerThemeOption(
    val id: String,
    val title: String,
    val subtitle: String,
    val accent: Color,
)

private val naliThemes = listOf(
    NaliPlayerThemeOption("nali", "Nali Player", "Diseño predeterminado", Color(0xFFFC3C44)),
    NaliPlayerThemeOption("classic", "iPod Classic", "Rueda táctil inspirada en iPod", Color(0xFFB8C4D4)),
    NaliPlayerThemeOption("retro", "Retro", "Cassette y estética analógica", Color(0xFFFFB45C)),
    NaliPlayerThemeOption("editorial", "Editorial", "Portada y tipografía", Color(0xFFE6D9C6)),
    NaliPlayerThemeOption("pulse", "Pulse", "Contraste y ritmo", Color(0xFF8D7CFF)),
    NaliPlayerThemeOption("kawaii", "Kawaii", "Pasteles, detalles suaves y corazones", Color(0xFFFF9BCB)),
    NaliPlayerThemeOption("material", "Material Expressive", "Superficies tonales y controles expresivos", Color(0xFFB6C8FF)),
    NaliPlayerThemeOption("custom", "+ Crear tu player", "Diseña un reproductor a tu gusto", Color(0xFF55D6C2)),
)

@Composable
fun NaliPlayerThemeGallery(
    currentTheme: String,
    currentAccent: Int,
    currentBackground: Int,
    currentCoverStyle: String,
    onDismiss: () -> Unit,
    onDone: (themeId: String, accent: Int, background: Int, coverStyle: String) -> Unit,
) {
    var selected by remember(currentTheme) { mutableStateOf(currentTheme) }
    var accent by remember(currentAccent) { mutableIntStateOf(currentAccent) }
    var backgroundArgb by remember(currentBackground) { mutableIntStateOf(currentBackground) }
    var coverStyle by remember(currentCoverStyle) { mutableStateOf(currentCoverStyle) }
    var showCustomizer by remember { mutableStateOf(false) }
    val accentOptions = listOf(
        0xFFFC3C44.toInt(), 0xFF8D7CFF.toInt(), 0xFF55D6C2.toInt(),
        0xFFFFB45C.toInt(), 0xFF62A8FF.toInt(), 0xFFE6D9C6.toInt(),
    )
    val backgroundOptions = listOf(
        0xFF08090D.toInt(), 0xFF171322.toInt(), 0xFF1B2528.toInt(),
        0xFF2A1D18.toInt(), 0xFF20202A.toInt(), 0xFF121C31.toInt(),
    )

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Box(
            Modifier.fillMaxSize().background(Color(0xFF050507))
        ) {
            Column(Modifier.fillMaxSize().padding(top = 26.dp, bottom = 24.dp)) {
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 20.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    IconButton(onClick = onDismiss) { Icon(Icons.Default.Close, null, tint = Color.White) }
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Text("ESTILO DEL REPRODUCTOR", color = Color.White.copy(alpha = .55f), fontSize = 10.sp, letterSpacing = 1.6.sp)
                        Text("Elige tu experiencia", color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.Bold)
                    }
                    IconButton(onClick = { if (selected == "custom") showCustomizer = true else onDone(selected, accent, backgroundArgb, coverStyle) }) {
                        Icon(if (selected == "custom") Icons.Default.Tune else Icons.Default.Check, null, tint = Color.White)
                    }
                }
                Spacer(Modifier.height(24.dp))
                LazyRow(
                    modifier = Modifier.weight(1f).fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                    contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 34.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    itemsIndexed(naliThemes, key = { _, item -> item.id }) { _, theme ->
                        val chosen = selected == theme.id
                        val scale by animateFloatAsState(if (chosen) 1f else .88f, label = "themeCarouselScale")
                        Column(
                            Modifier.width(270.dp).scale(scale).clickable {
                                selected = theme.id
                                if (theme.id == "custom") showCustomizer = true
                            },
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            ThemePreview(theme = theme, accent = Color(accent))
                            Spacer(Modifier.height(16.dp))
                            Text(theme.title, color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.Bold)
                            Text(theme.subtitle, color = Color.White.copy(alpha = .55f), fontSize = 12.sp, textAlign = TextAlign.Center)
                            Spacer(Modifier.height(10.dp))
                            if (chosen) Text("SELECCIONADO", color = theme.accent, fontSize = 10.sp, letterSpacing = 1.4.sp, fontWeight = FontWeight.Bold)
                        }
                    }
                }
                Row(Modifier.fillMaxWidth().padding(horizontal = 24.dp), horizontalArrangement = Arrangement.Center) {
                    naliThemes.forEach { theme ->
                        Box(
                            Modifier.padding(horizontal = 4.dp).size(if (selected == theme.id) 8.dp else 5.dp)
                                .clip(CircleShape).background(if (selected == theme.id) Color.White else Color.White.copy(alpha = .25f))
                        )
                    }
                }
                Spacer(Modifier.height(18.dp))
                if (selected == "custom") {
                    Button(onClick = { showCustomizer = true }, colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF24242B)), modifier = Modifier.align(Alignment.CenterHorizontally)) {
                        Icon(Icons.Default.Tune, null); Spacer(Modifier.width(8.dp)); Text("Personalizar")
                    }
                }
                Button(
                    onClick = { onDone(selected, accent, backgroundArgb, coverStyle) },
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp).height(52.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = Color.White, contentColor = Color.Black),
                    shape = RoundedCornerShape(18.dp),
                ) { Text("Done", fontWeight = FontWeight.Bold) }
            }
            if (showCustomizer) {
                Column(
                    Modifier.align(Alignment.BottomCenter).fillMaxWidth().clip(RoundedCornerShape(topStart = 26.dp, topEnd = 26.dp))
                        .background(Color(0xFF17171D)).padding(22.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Text("Tu reproductor", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 18.sp)
                        IconButton(onClick = { showCustomizer = false }) { Icon(Icons.Default.Close, null, tint = Color.White) }
                    }
                    Text("Color de acento", color = Color.White.copy(alpha = .65f), fontSize = 12.sp)
                    Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        accentOptions.forEach { option ->
                            Box(Modifier.size(34.dp).clip(CircleShape).background(Color(option))
                                .border(if (accent == option) 3.dp else 0.dp, Color.White, CircleShape)
                                .clickable { accent = option })
                        }
                    }
                    Text("Fondo", color = Color.White.copy(alpha = .65f), fontSize = 12.sp)
                    Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        backgroundOptions.forEach { option ->
                            Box(Modifier.size(34.dp).clip(CircleShape).background(Color(option))
                                .border(if (backgroundArgb == option) 3.dp else 1.dp, Color.White.copy(alpha = .7f), CircleShape)
                                .clickable { backgroundArgb = option })
                        }
                    }
                    Text("Forma de portada", color = Color.White.copy(alpha = .65f), fontSize = 12.sp)
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        listOf("rounded" to "Redondeada", "square" to "Cuadrada", "circle" to "Circular").forEach { (id, label) ->
                            Text(label, color = if (coverStyle == id) Color.White else Color.White.copy(alpha = .5f),
                                modifier = Modifier.clip(RoundedCornerShape(12.dp)).background(if (coverStyle == id) Color.White.copy(alpha = .14f) else Color.White.copy(alpha = .05f))
                                    .clickable { coverStyle = id }.padding(horizontal = 12.dp, vertical = 9.dp), fontSize = 11.sp)
                        }
                    }
                    Button(onClick = { selected = "custom"; showCustomizer = false }, modifier = Modifier.fillMaxWidth()) { Text("Guardar personalización") }
                }
            }
        }
    }
}

@Composable
private fun ThemePreview(theme: NaliPlayerThemeOption, accent: Color) {
    Box(
        Modifier.fillMaxWidth().height(360.dp).clip(RoundedCornerShape(30.dp))
            .background(Brush.verticalGradient(listOf(Color(0xFF282832), Color(0xFF08080B))))
            .border(1.dp, Color.White.copy(alpha = .12f), RoundedCornerShape(30.dp)),
        contentAlignment = Alignment.Center,
    ) {
        Column(Modifier.fillMaxSize().padding(18.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Box(Modifier.size(142.dp).clip(if (theme.id == "classic") CircleShape else RoundedCornerShape(22.dp))
                .background(Brush.linearGradient(listOf(theme.accent.copy(alpha = .75f), Color(0xFF24242B)))), contentAlignment = Alignment.Center) {
                if (theme.id == "classic") {
                    Canvas(Modifier.fillMaxSize()) { drawCircle(Color.White.copy(alpha = .65f), style = Stroke(2.dp.toPx())) }
                    Text("N", color = Color.White, fontSize = 42.sp, fontWeight = FontWeight.Light)
                } else if (theme.id == "retro") {
                    Text("▰  ▰", color = Color.White, fontSize = 24.sp)
                } else if (theme.id == "kawaii") {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) { Text("♡", color = Color.White, fontSize = 54.sp); Text("✿", color = Color.White.copy(alpha = .8f), fontSize = 20.sp) }
                } else if (theme.id == "material") {
                    Text("M3", color = Color.White, fontSize = 42.sp, fontWeight = FontWeight.Bold)
                } else if (theme.id == "custom") {
                    Icon(Icons.Default.Add, contentDescription = null, tint = Color.White, modifier = Modifier.size(58.dp))
                } else {
                    Text("♫", color = Color.White, fontSize = 54.sp)
                }
            }
            Spacer(Modifier.height(22.dp))
            Text("Midnight Drive", color = Color.White, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            Text("Nali Sessions", color = Color.White.copy(alpha = .55f), fontSize = 12.sp)
            Spacer(Modifier.height(22.dp))
            Box(Modifier.fillMaxWidth().height(3.dp).clip(CircleShape).background(Color.White.copy(alpha = .16f))) {
                Box(Modifier.fillMaxWidth(.42f).height(3.dp).clip(CircleShape).background(accent))
            }
            Spacer(Modifier.height(24.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(28.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.SkipPrevious, null, tint = Color.White.copy(alpha = .8f), modifier = Modifier.size(22.dp))
                Box(Modifier.size(46.dp).clip(CircleShape).background(accent), contentAlignment = Alignment.Center) {
                    Icon(Icons.Default.PlayArrow, null, tint = Color.Black, modifier = Modifier.size(26.dp))
                }
                Icon(Icons.Default.SkipNext, null, tint = Color.White.copy(alpha = .8f), modifier = Modifier.size(22.dp))
            }
        }
    }
}

@Composable
fun NaliAlternatePlayerScreen(
    themeId: String,
    accentArgb: Int,
    backgroundArgb: Int,
    coverStyle: String,
    song: Song,
    isPlaying: Boolean,
    positionMs: Long,
    durationMs: Long,
    onClose: () -> Unit,
    onPlayPause: () -> Unit,
    onPrevious: () -> Unit,
    onNext: () -> Unit,
    onSeek: (Long) -> Unit,
    onOpenThemes: () -> Unit,
    onOpenQueue: () -> Unit,
    onOpenLyrics: () -> Unit,
    onArtworkLongPress: () -> Unit,
) {
    val accent = if (themeId == "custom") Color(accentArgb) else when (themeId) {
        "classic" -> Color(0xFFB8C4D4)
        "retro" -> Color(0xFFFFB45C)
        "editorial" -> Color(0xFFE6D9C6)
        "kawaii" -> Color(0xFFFF9BCB)
        "material" -> Color(0xFFB6C8FF)
        else -> Color(0xFF8D7CFF)
    }
    val haptics = LocalHapticFeedback.current
    var wheelTravel by remember { mutableStateOf(0f) }
    var lastWheelStep by remember { mutableIntStateOf(0) }
    val background = when (themeId) {
        "retro" -> Brush.verticalGradient(listOf(Color(0xFF33251B), Color(0xFF090807)))
        "editorial" -> Brush.verticalGradient(listOf(Color(0xFF2D2A27), Color(0xFF090807)))
        "classic" -> Brush.verticalGradient(listOf(Color(0xFF29313B), Color(0xFF07090D)))
        "custom" -> Brush.verticalGradient(listOf(Color(backgroundArgb), Color(0xFF050507)))
        "kawaii" -> Brush.verticalGradient(listOf(Color(0xFF493044), Color(0xFF211722), Color(0xFF09080D)))
        "material" -> Brush.verticalGradient(listOf(Color(0xFF303A50), Color(0xFF171C28), Color(0xFF08090D)))
        else -> Brush.verticalGradient(listOf(Color(0xFF24203D), Color(0xFF07070C)))
    }
    Column(Modifier.fillMaxSize().background(background).padding(horizontal = 22.dp, vertical = 16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onClose) { Icon(Icons.Default.ArrowBack, null, tint = Color.White) }
            Text(when(themeId) { "classic" -> "CLASSIC"; "retro" -> "RETRO DECK"; "editorial" -> "EDITORIAL"; "kawaii" -> "KAWAII"; "material" -> "MATERIAL EXPRESSIVE"; "custom" -> "MY PLAYER"; else -> "PULSE" }, color = Color.White.copy(alpha = .65f), fontSize = 11.sp, letterSpacing = 2.sp)
            IconButton(onClick = onOpenThemes) { Icon(Icons.Default.Tune, null, tint = Color.White) }
        }
        Spacer(Modifier.height(12.dp))
        AsyncImage(
            model = song.displayCoverUrl,
            contentDescription = "Portada de ${song.title}",
            contentScale = ContentScale.Crop,
            modifier = Modifier.size(240.dp).clip(
                when {
                    themeId == "classic" -> CircleShape
                    themeId == "custom" && coverStyle == "circle" -> CircleShape
                    themeId == "custom" && coverStyle == "square" -> RoundedCornerShape(2.dp)
                    themeId == "retro" -> RoundedCornerShape(12.dp)
                    themeId == "kawaii" -> RoundedCornerShape(36.dp)
                    themeId == "material" -> RoundedCornerShape(28.dp)
                    else -> RoundedCornerShape(24.dp)
                }
            )
                .pointerInput(onArtworkLongPress) {
                    while (true) {
                        val down = awaitPointerEventScope { awaitFirstDown(requireUnconsumed = false) }
                        coroutineScope {
                            val longPressJob = launch {
                                delay(4_000L)
                                onArtworkLongPress()
                            }
                            try {
                                awaitPointerEventScope {
                                    var tracking = true
                                    while (tracking) {
                                        val event = awaitPointerEvent()
                                        val change = event.changes.firstOrNull { it.id == down.id }
                                        tracking = change?.pressed == true
                                    }
                                }
                            } finally {
                                longPressJob.cancel()
                            }
                        }
                    }
                }
                .background(Color.White.copy(alpha = .08f))
        )
        Spacer(Modifier.height(22.dp))
        Text(song.title, color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(song.artist, color = Color.White.copy(alpha = .62f), fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Spacer(Modifier.height(20.dp))
        Slider(value = if (durationMs > 0) (positionMs.toFloat() / durationMs).coerceIn(0f, 1f) else 0f,
            onValueChange = { onSeek((durationMs * it).toLong()) }, colors = androidx.compose.material3.SliderDefaults.colors(thumbColor = accent, activeTrackColor = accent, inactiveTrackColor = Color.White.copy(alpha = .18f)))
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(formatPlayerTime(positionMs), color = Color.White.copy(alpha = .45f), fontSize = 10.sp)
            Text(formatPlayerTime(durationMs), color = Color.White.copy(alpha = .45f), fontSize = 10.sp)
        }
        Spacer(Modifier.height(12.dp))
        if (themeId == "kawaii") {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) { Text("♡  made with love  ♡", color = accent, fontSize = 12.sp, letterSpacing = 1.1.sp) }
        }
        if (themeId == "material") {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) { Text("NOW PLAYING  ·  EXPRESSIVE", color = accent, fontSize = 10.sp, letterSpacing = 1.5.sp) }
        }
        if (themeId == "classic") {
            // A functional touch wheel: swiping around the ring steps through the queue;
            // the centre button is the transport control.
            Box(Modifier.size(190.dp).clip(CircleShape).background(Color(0xFFE5E9EF)).border(2.dp, Color.White.copy(alpha = .5f), CircleShape)
                .pointerInput(Unit) {
                    detectDragGestures(onDrag = { change, drag ->
                        change.consume()
                        wheelTravel += drag.x
                        val step = (wheelTravel / 34f).toInt()
                        if (step != lastWheelStep) {
                            if (step > lastWheelStep) onNext() else onPrevious()
                            lastWheelStep = step
                            haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        }
                    }, onDragEnd = { wheelTravel = 0f; lastWheelStep = 0 })
                }, contentAlignment = Alignment.Center) {
                Text("MENU", color = Color(0xFF3A414A), fontSize = 12.sp, fontWeight = FontWeight.Bold,
                    modifier = Modifier.align(Alignment.TopCenter).padding(top = 17.dp).clickable {
                        onOpenThemes(); haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    })
                Icon(Icons.Default.SkipPrevious, null, tint = Color(0xFF3A414A), modifier = Modifier.align(Alignment.CenterStart).padding(start = 18.dp)
                    .clickable { onPrevious(); haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove) })
                Icon(Icons.Default.SkipNext, null, tint = Color(0xFF3A414A), modifier = Modifier.align(Alignment.CenterEnd).padding(end = 18.dp)
                    .clickable { onNext(); haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove) })
                Box(Modifier.size(74.dp).clip(CircleShape).background(Color(0xFFB8C0CA)).clickable {
                    onPlayPause(); haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                }, contentAlignment = Alignment.Center) {
                    Icon(if (isPlaying) Icons.Default.Pause else Icons.Default.PlayArrow, null, tint = Color(0xFF20252C), modifier = Modifier.size(34.dp))
                }
            }
        } else {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = onPrevious, modifier = Modifier.size(54.dp)) { Icon(Icons.Default.SkipPrevious, null, tint = Color.White, modifier = Modifier.size(32.dp)) }
                Box(Modifier.padding(horizontal = 22.dp).size(68.dp).clip(CircleShape).background(accent).clickable { onPlayPause(); haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove) }, contentAlignment = Alignment.Center) {
                    Icon(if (isPlaying) Icons.Default.Pause else Icons.Default.PlayArrow, null, tint = Color.Black, modifier = Modifier.size(34.dp))
                }
                IconButton(onClick = onNext, modifier = Modifier.size(54.dp)) { Icon(Icons.Default.SkipNext, null, tint = Color.White, modifier = Modifier.size(32.dp)) }
            }
            if (themeId == "kawaii") {
                Spacer(Modifier.height(12.dp))
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(Color(0x22FF9BCB)).padding(14.dp), horizontalArrangement = Arrangement.SpaceEvenly) {
                    Text("♡", color = accent, fontSize = 22.sp); Text("soft mix", color = Color.White.copy(alpha = .78f), fontSize = 12.sp); Text("✿", color = accent, fontSize = 22.sp)
                }
            }
            if (themeId == "material") {
                Spacer(Modifier.height(12.dp))
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(28.dp)).background(Color(0x332F80ED)).padding(12.dp), horizontalArrangement = Arrangement.SpaceEvenly) {
                    Text("SHUFFLE", color = accent, fontSize = 10.sp); Text("REPEAT", color = Color.White.copy(alpha = .7f), fontSize = 10.sp); Text("QUEUE", color = Color.White.copy(alpha = .7f), fontSize = 10.sp)
                }
            }
            if (themeId == "retro") {
                Spacer(Modifier.height(12.dp))
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Color(0xFF16100D)).padding(12.dp), horizontalArrangement = Arrangement.SpaceEvenly) {
                    Text("◉", color = accent, fontSize = 24.sp)
                    Text("CASSETTE  ·  SIDE A", color = Color.White.copy(alpha = .6f), fontSize = 10.sp)
                    Text("◉", color = accent, fontSize = 24.sp)
                }
            }
        }
        Spacer(Modifier.weight(1f))
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
            Text("LETRAS", color = Color.White.copy(alpha = .7f), fontSize = 11.sp, modifier = Modifier.clickable(onClick = onOpenLyrics).padding(10.dp))
            Text("COLA", color = Color.White.copy(alpha = .7f), fontSize = 11.sp, modifier = Modifier.clickable(onClick = onOpenQueue).padding(10.dp))
            Text("TEMAS", color = accent, fontSize = 11.sp, modifier = Modifier.clickable(onClick = onOpenThemes).padding(10.dp))
        }
    }
}

private fun formatPlayerTime(ms: Long): String {
    val total = (ms / 1000L).coerceAtLeast(0L)
    return "%d:%02d".format(total / 60L, total % 60L)
}
