package com.pokke.music.plugins

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/**
 * Safe, declarative preview for community packages.
 * It renders only validated manifest values; it never loads HTML, scripts,
 * bytecode, reflection targets, URLs, or plugin-provided click handlers.
 */
@Composable
fun PluginPackagePreview(manifest: ToriPluginManifest) {
    val theme = manifest.ui?.theme
    val accent = parsePluginColor(theme?.accentColor, Color(0xFFB8A7FF))
    val background = parsePluginColor(theme?.backgroundColor, Color(0xFF17171C))
    val radius = (theme?.cornerRadiusDp ?: 18f).coerceIn(4f, 36f)

    Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
        Text("VISTA PREVIA · SOLO DATOS", color = Color(0xFFB8A7FF), fontSize = 10.sp, fontWeight = FontWeight.Bold)
        Card(
            modifier = Modifier.fillMaxWidth(),
            shape = RoundedCornerShape(radius.dp),
            colors = CardDefaults.cardColors(containerColor = background)
        ) {
            Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                    Text("●", color = accent)
                    Text(manifest.name, color = Color.White, fontWeight = FontWeight.SemiBold)
                }
                Text(
                    manifest.description.ifBlank { "Vista previa del paquete de la comunidad." },
                    color = Color.White.copy(.68f), fontSize = 11.sp
                )
                if (theme != null) {
                    Text("Tema", color = accent, fontSize = 10.sp, fontWeight = FontWeight.Bold)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        ColorSample("Acento", accent)
                        ColorSample("Fondo", background)
                        Text("${radius.toInt()} dp", color = Color.White.copy(.55f), fontSize = 10.sp)
                    }
                }
                manifest.ui?.homeCards.orEmpty().take(8).forEach { card ->
                    Card(
                        shape = RoundedCornerShape(12.dp),
                        colors = CardDefaults.cardColors(containerColor = Color.White.copy(.055f))
                    ) {
                        Column(Modifier.fillMaxWidth().padding(10.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(card.title, color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                            if (card.subtitle.isNotBlank()) Text(card.subtitle, color = Color.White.copy(.6f), fontSize = 10.sp)
                            Text("Destino: ${card.action}", color = accent, fontSize = 9.sp)
                        }
                    }
                }
                if (theme == null && manifest.ui?.homeCards.isNullOrEmpty()) {
                    Text("Este paquete no declara elementos visuales para previsualizar.", color = Color.White.copy(.55f), fontSize = 11.sp)
                }
            }
        }
        Text(
            "La vista previa no ejecuta acciones ni contenido del plugin. Los destinos son etiquetas informativas.",
            color = Color(0xFFFFD18A), fontSize = 10.sp
        )
    }
}

@Composable
private fun ColorSample(label: String, color: Color) {
    Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        androidx.compose.foundation.layout.Box(
            Modifier
                .background(color, RoundedCornerShape(4.dp))
                .padding(horizontal = 8.dp, vertical = 5.dp)
        ) { Text(label, color = Color.Black, fontSize = 9.sp, fontWeight = FontWeight.Bold) }
    }
}

private fun parsePluginColor(value: String?, fallback: Color): Color = runCatching {
    if (value == null || !value.matches(Regex("#[A-Fa-f0-9]{6}([A-Fa-f0-9]{2})?"))) fallback
    else Color(android.graphics.Color.parseColor(value))
}.getOrDefault(fallback)
