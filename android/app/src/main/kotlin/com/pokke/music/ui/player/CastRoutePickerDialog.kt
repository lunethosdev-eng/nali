package com.pokke.music.ui.player

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.material3.LocalContentColor
import androidx.compose.ui.window.Dialog
import androidx.media3.cast.MediaRouteButton
import androidx.media3.common.util.UnstableApi

/** Native Google Cast device picker, hosted inside Nali's own dialog surface. */
@OptIn(UnstableApi::class)
@Composable
fun CastRoutePickerDialog(onDismiss: () -> Unit) {
    Dialog(onDismissRequest = onDismiss) {
        Column(
            Modifier.fillMaxWidth()
                .background(Color(0xF51D1D23), RoundedCornerShape(26.dp))
                .border(1.dp, Color.White.copy(alpha = .14f), RoundedCornerShape(26.dp))
                .padding(22.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Text("Transmitir música", color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.size(8.dp))
            Text("Selecciona un Chromecast o dispositivo compatible en la lista del sistema.", color = Color.White.copy(alpha = .65f), fontSize = 13.sp)
            Spacer(Modifier.size(18.dp))
            CompositionLocalProvider(LocalContentColor provides Color.White) {
                MediaRouteButton(modifier = Modifier.size(56.dp))
            }
            Spacer(Modifier.size(10.dp))
            TextButton(onClick = onDismiss) { Text("Cerrar", color = Color(0xFFC4B5FD)) }
        }
    }
}
