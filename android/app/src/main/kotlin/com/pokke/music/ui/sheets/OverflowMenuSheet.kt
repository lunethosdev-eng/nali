package com.pokke.music.ui.sheets

import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.Spring
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Queue
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Timer
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupProperties
import com.pokke.music.data.preferences.UserPreferences

@Composable
fun OverflowMenuSheet(
    anchorRect: Rect? = null,
    onDismiss: () -> Unit,
    onShareSong: () -> Unit,
    onFavorite: () -> Unit,
    onDownload: () -> Unit,
    onPlayNext: () -> Unit,
    onAddToQueue: () -> Unit,
    onAddToPlaylist: () -> Unit,
    onSleepTimer: () -> Unit,
    onRemoveFromQueue: () -> Unit,
    onSongInfo: () -> Unit,
    glass: Boolean = true
) {
    val context = LocalContext.current
    val preferences = remember(context) { UserPreferences(context.applicationContext) }
    // The menu must use the real app toggle, never infer Liquid Glass from the call-site default.
    val liquidGlassEnabled by preferences.liquidGlassEnabled.collectAsState(initial = false)
    val useLiquidMenu = liquidGlassEnabled && glass
    var visible by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { visible = true }

    val scaleX by animateFloatAsState(
        targetValue = if (visible) 1f else if (useLiquidMenu) .16f else .94f,
        animationSpec = if (useLiquidMenu) spring(dampingRatio = 0.55f, stiffness = 380f) else tween(170), label = "menuScaleX"
    )
    val scaleY by animateFloatAsState(
        targetValue = if (visible) 1f else if (useLiquidMenu) .08f else .94f,
        animationSpec = if (useLiquidMenu) spring(dampingRatio = 0.52f, stiffness = 320f) else tween(170), label = "menuScaleY"
    )
    val alpha by animateFloatAsState(if (visible) 1f else 0f, tween(if (useLiquidMenu) 220 else 130), label = "menuAlpha")
    val radius by animateDpAsState(if (visible && useLiquidMenu) 22.dp else 18.dp, tween(330), label = "menuRadius")
    val shape = RoundedCornerShape(radius)
    val density = LocalDensity.current
    val screenHeight = LocalConfiguration.current.screenHeightDp.dp
    val belowSpace = if (anchorRect != null) {
        screenHeight - with(density) { anchorRect.bottom.toDp() } - 12.dp
    } else screenHeight - 24.dp
    val aboveSpace = if (anchorRect != null) {
        with(density) { anchorRect.top.toDp() } - 12.dp
    } else 0.dp
    // Prefer the requested falling/drop motion. Only move above the trigger when
    // there is genuinely less room below; in either case the menu is clipped to
    // the available space and its rows scroll rather than covering the screen.
    val menuMaxHeight = if (belowSpace >= 170.dp || belowSpace >= aboveSpace) {
        belowSpace.coerceAtLeast(120.dp)
    } else aboveSpace.coerceAtLeast(120.dp)
    val positionProvider = remember(anchorRect) { AnchorAwareMenuPositionProvider(anchorRect) }
    Popup(
        popupPositionProvider = positionProvider,
        onDismissRequest = onDismiss,
        properties = PopupProperties(focusable = true)
    ) {
        BoxWithConstraints(
            Modifier.width(292.dp)
                .heightIn(max = menuMaxHeight)
                .graphicsLayer {
                    this.alpha = alpha
                    this.scaleX = scaleX
                    this.scaleY = scaleY
                    transformOrigin = TransformOrigin(0.92f, 0.0f)
                    // Droplet detaching from the ⋯ button (top-right)
                    translationY = if (useLiquidMenu) (1f - scaleY) * -18f else 0f
                    translationX = if (useLiquidMenu) (1f - scaleX) * 8f else 0f
                }
                .shadow(if (useLiquidMenu) 28.dp else 16.dp, shape, clip = false)
                .clip(shape)
                .then(
                    if (useLiquidMenu) Modifier
                        .background(Brush.verticalGradient(listOf(Color(0xB8272B35), Color(0xD91C202A), Color(0xC9272632))))
                        .border(1.dp, Brush.linearGradient(listOf(Color.White.copy(.48f), Color.White.copy(.07f), Color.White.copy(.30f))), shape)
                    else Modifier
                        .background(Color(0xF51D1D23))
                        .border(.6.dp, Color.White.copy(.12f), shape)
                )
                .padding(vertical = 8.dp)
        ) {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                MenuItem(Icons.Default.Share, "Compartir canción", useLiquidMenu, onShareSong)
                MenuItem(Icons.Default.Favorite, "Agregar / quitar de favoritos", useLiquidMenu, onFavorite)
                MenuItem(Icons.Default.Download, "Descargar para offline", useLiquidMenu, onDownload)
                HorizontalDivider(color = Color.White.copy(if (useLiquidMenu) .18f else .10f), modifier = Modifier.padding(vertical = 6.dp, horizontal = 12.dp))
                MenuItem(Icons.Default.Queue, "Reproducir después", useLiquidMenu, onPlayNext)
                MenuItem(Icons.Default.Queue, "Agregar a la cola", useLiquidMenu, onAddToQueue)
                MenuItem(Icons.Default.Queue, "Agregar a una playlist", useLiquidMenu, onAddToPlaylist)
                MenuItem(Icons.Default.Delete, "Quitar de la cola", useLiquidMenu, onRemoveFromQueue)
                HorizontalDivider(color = Color.White.copy(if (useLiquidMenu) .18f else .10f), modifier = Modifier.padding(vertical = 6.dp, horizontal = 12.dp))
                MenuItem(Icons.Default.Timer, "Temporizador de apagado", useLiquidMenu, onSleepTimer)
                MenuItem(Icons.Default.Info, "Información de la canción", useLiquidMenu, onSongInfo)
            }
        }
    }
}

@Composable
private fun MenuItem(icon: ImageVector, label: String, liquid: Boolean, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick)
            .background(if (liquid) Color.White.copy(alpha = .001f) else Color.Transparent)
            .padding(horizontal = 17.dp, vertical = if (liquid) 13.dp else 11.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(icon, contentDescription = null, tint = Color.White.copy(alpha = .94f), modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(14.dp))
        Text(label, color = Color.White, fontSize = 15.sp)
    }
}


/** Positions the popup from the actual overflow button bounds, clamped to the window. */
private class AnchorAwareMenuPositionProvider(
    private val anchor: Rect?,
    private val gapPx: Int = 4
) : PopupPositionProvider {
    override fun calculatePosition(
        anchorBounds: androidx.compose.ui.unit.IntRect,
        windowSize: IntSize,
        layoutDirection: LayoutDirection,
        popupContentSize: IntSize
    ): IntOffset {
        val margin = 12
        val target = anchor ?: Rect(
            (windowSize.width - margin).toFloat(),
            72f,
            (windowSize.width - margin).toFloat(),
            72f
        )
        val rightAligned = target.right.toInt() - popupContentSize.width
        val x = rightAligned.coerceIn(margin, (windowSize.width - popupContentSize.width - margin).coerceAtLeast(margin))
        val below = if (anchor == null) 96 else target.bottom.toInt() + gapPx
        val above = target.top.toInt() - popupContentSize.height - gapPx
        val y = if (below + popupContentSize.height <= windowSize.height - margin) below else above
        return IntOffset(x, y.coerceIn(margin, (windowSize.height - popupContentSize.height - margin).coerceAtLeast(margin)))
    }
}
