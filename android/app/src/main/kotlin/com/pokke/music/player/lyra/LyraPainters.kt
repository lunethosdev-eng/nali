package com.pokke.music.player.lyra

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Typeface
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/**
 * Draws the inside of the island. Kept separate from [LyraIslandView] so the view
 * only worries about shape and motion, and this file only worries about pixels.
 *
 * Everything is allocation-free at steady state: paints are reused, paths are reset
 * in place, and text is measured with [Paint.breakText] instead of TextUtils so we
 * do not create intermediate CharSequences every frame.
 */
object LyraPainters {

    data class Inset(val left: Float, val top: Float, val right: Float, val bottom: Float) {
        val width: Float get() = right - left
        val height: Float get() = bottom - top
        val centerX: Float get() = (left + right) / 2f
        val centerY: Float get() = (top + bottom) / 2f
    }

    // ------------------------------------------------------------- paints

    private val primary = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        letterSpacing = -0.02f
    }
    private val secondary = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Typeface.create("sans-serif", Typeface.NORMAL)
        letterSpacing = -0.01f
    }
    private val accentPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
    }
    private val shapePaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val arcPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }

    private val tmpPath = Path()
    private val tmpRect = RectF()
    private val srcRect = Rect()

    // -------------------------------------------------------------- entry

    fun draw(
        canvas: Canvas,
        state: LyraState,
        content: LyraContent,
        media: LyraMedia,
        timer: LyraTimerInfo,
        notification: LyraNotificationInfo,
        assistant: LyraAssistantInfo,
        toastTitle: String,
        toastText: String,
        toastIcon: Bitmap?,
        queue: List<String>,
        levels: FloatArray,
        pulse: Float,
        alpha: Float,
        inset: Inset,
        geometry: LyraGeometry,
        density: Float
    ) {
        if (alpha <= 0.01f) return
        when (content) {
            LyraContent.NONE, LyraContent.CAMERA_DOT -> Unit
            LyraContent.MUSIC_MINI -> drawMusicMini(canvas, media, levels, pulse, alpha, inset, geometry)
            LyraContent.MUSIC_FULL -> drawMusicFull(canvas, media, levels, pulse, alpha, inset, geometry)
            LyraContent.SPLIT_MUSIC_TIMER -> drawSplit(canvas, media, timer, levels, pulse, alpha, inset, geometry)
            LyraContent.NOTIFICATION -> drawNotification(canvas, notification, alpha, inset, geometry)
            LyraContent.ASSISTANT -> drawAssistant(canvas, assistant, alpha, inset, geometry)
            LyraContent.TOAST -> drawToast(canvas, toastIcon, toastTitle, toastText, alpha, inset, geometry)
            LyraContent.QUEUE -> drawQueue(canvas, queue, media, alpha, inset, geometry)
        }
    }

    // --------------------------------------------------------- compact pill

    private fun drawMusicMini(
        canvas: Canvas,
        media: LyraMedia,
        levels: FloatArray,
        pulse: Float,
        alpha: Float,
        inset: Inset,
        g: LyraGeometry
    ) {
        val artSize = min(inset.height - g.dp(12f), g.dp(24f)).coerceAtLeast(g.dp(14f))
        val artLeft = inset.left + g.dp(9f)
        val artTop = inset.centerY - artSize / 2f
        drawArtwork(canvas, media.artwork, artLeft, artTop, artSize, artSize, g.dp(6f), alpha, media.accent)

        // Five bars that breathe with the music, sitting right of the artwork.
        val bars = 5
        val barLeft = artLeft + artSize + g.dp(9f)
        val available = inset.right - g.dp(12f) - barLeft
        val barW = min(g.dp(2.6f), available / (bars * 2f))
        val gap = barW * 1.4f
        val maxH = min(inset.height * 0.46f, g.dp(16f))
        shapePaint.color = withAlpha(Color.WHITE, 0.92f * alpha)
        for (i in 0 until bars) {
            val level = if (i < levels.size) levels[i].coerceIn(0.06f, 1f) else 0.3f
            val h = maxH * (0.28f + level * 0.72f) * (1f + pulse * 0.10f)
            val x = barLeft + i * (barW + gap)
            tmpRect.set(x, inset.centerY - h / 2f, x + barW, inset.centerY + h / 2f)
            canvas.drawRoundRect(tmpRect, barW / 2f, barW / 2f, shapePaint)
        }

        // Tiny accent dot when playing, so the state reads at a glance.
        if (media.isPlaying) {
            shapePaint.color = withAlpha(media.accent, 0.95f * alpha)
            canvas.drawCircle(inset.right - g.dp(10f), inset.centerY, g.dp(2.4f), shapePaint)
        }
    }

    // --------------------------------------------------------- expanded card

    private fun drawMusicFull(
        canvas: Canvas,
        media: LyraMedia,
        levels: FloatArray,
        pulse: Float,
        alpha: Float,
        inset: Inset,
        g: LyraGeometry
    ) {
        val pad = g.dp(16f)
        val artSize = g.dp(52f)
        val artLeft = inset.left + pad
        val artTop = inset.top + pad
        drawArtwork(canvas, media.artwork, artLeft, artTop, artSize, artSize, g.dp(12f), alpha, media.accent)

        val textLeft = artLeft + artSize + g.dp(14f)
        val textRight = inset.right - pad
        val titleSize = g.dp(14.5f)
        val artistSize = g.dp(11.5f)

        primary.textSize = titleSize
        primary.color = withAlpha(Color.WHITE, 0.97f * alpha)
        val titleY = artTop + titleSize * 0.95f
        drawEllipsized(canvas, media.title.ifBlank { "Nali" }, textLeft, titleY, textRight - textLeft, primary)

        secondary.textSize = artistSize
        secondary.color = withAlpha(Color.WHITE, 0.55f * alpha)
        val artistY = titleY + artistSize * 1.5f
        drawEllipsized(canvas, media.artist.ifBlank { "Reproduciendo" }, textLeft, artistY, textRight - textLeft, secondary)

        // Live waveform strip under the artist, tinted with the accent.
        val waveTop = artistY + g.dp(6f)
        val waveH = g.dp(14f)
        drawWaveStrip(canvas, levels, textLeft, waveTop, textRight, waveH, media.accent, pulse, alpha)

        // Scrubber.
        val barY = inset.bottom - g.dp(50f)
        val barLeft = inset.left + g.dp(18f)
        val barRight = inset.right - g.dp(18f)
        val frac = if (media.durationMs > 0) {
            (media.positionMs.toFloat() / media.durationMs).coerceIn(0f, 1f)
        } else 0f

        strokePaint.strokeWidth = g.dp(3f)
        strokePaint.strokeCap = Paint.Cap.ROUND
        strokePaint.color = withAlpha(Color.WHITE, 0.14f * alpha)
        canvas.drawLine(barLeft, barY, barRight, barY, strokePaint)

        val filledRight = barLeft + (barRight - barLeft) * frac
        strokePaint.color = withAlpha(Color.WHITE, 0.88f * alpha)
        canvas.drawLine(barLeft, barY, filledRight, barY, strokePaint)

        shapePaint.color = withAlpha(Color.WHITE, 0.98f * alpha)
        canvas.drawCircle(filledRight, barY, g.dp(4.4f), shapePaint)

        // Transport row.
        val cy = inset.bottom - g.dp(24f)
        val cx = inset.centerX
        val spacing = g.dp(46f)
        drawPrevious(canvas, cx - spacing, cy, g.dp(9f), alpha)
        drawPlayPause(canvas, cx, cy, g.dp(11f), media.isPlaying, alpha)
        drawNext(canvas, cx + spacing, cy, g.dp(9f), alpha)
    }

    // ------------------------------------------------------------ split card

    private fun drawSplit(
        canvas: Canvas,
        media: LyraMedia,
        timer: LyraTimerInfo,
        levels: FloatArray,
        pulse: Float,
        alpha: Float,
        inset: Inset,
        g: LyraGeometry
    ) {
        val pad = g.dp(12f)
        val artSize = g.dp(38f)
        val artLeft = inset.left + pad
        val artTop = inset.centerY - artSize / 2f
        drawArtwork(canvas, media.artwork, artLeft, artTop, artSize, artSize, g.dp(9f), alpha, media.accent)

        val textLeft = artLeft + artSize + g.dp(10f)
        val textRight = inset.right - g.dp(62f)
        primary.textSize = g.dp(12.5f)
        primary.color = withAlpha(Color.WHITE, 0.96f * alpha)
        drawEllipsized(canvas, media.title.ifBlank { "Nali" }, textLeft, inset.centerY - g.dp(2f), textRight - textLeft, primary)

        secondary.textSize = g.dp(10f)
        secondary.color = withAlpha(Color.WHITE, 0.5f * alpha)
        drawEllipsized(canvas, media.artist.ifBlank { "Reproduciendo" }, textLeft, inset.centerY + g.dp(13f), textRight - textLeft, secondary)

        // Timer ring on the right.
        val ringCx = inset.right - g.dp(30f)
        val ringCy = inset.centerY
        val ringR = g.dp(15f)
        strokePaint.strokeWidth = g.dp(3f)
        strokePaint.strokeCap = Paint.Cap.ROUND
        strokePaint.color = withAlpha(Color.WHITE, 0.12f * alpha)
        canvas.drawCircle(ringCx, ringCy, ringR, strokePaint)

        val frac = if (timer.totalMs > 0) {
            (timer.remainingMs.toFloat() / timer.totalMs).coerceIn(0f, 1f)
        } else 0f
        strokePaint.color = withAlpha(media.accentSecondary, 0.95f * alpha)
        tmpRect.set(ringCx - ringR, ringCy - ringR, ringCx + ringR, ringCy + ringR)
        canvas.drawArc(tmpRect, -90f, 360f * frac, false, strokePaint)

        primary.textSize = g.dp(9.5f)
        primary.color = withAlpha(Color.WHITE, 0.9f * alpha)
        primary.textAlign = Paint.Align.CENTER
        canvas.drawText(formatDuration(timer.remainingMs), ringCx, ringCy + g.dp(3.2f), primary)
        primary.textAlign = Paint.Align.LEFT
    }

    // ----------------------------------------------------------- notification

    private fun drawNotification(
        canvas: Canvas,
        n: LyraNotificationInfo,
        alpha: Float,
        inset: Inset,
        g: LyraGeometry
    ) {
        val pad = g.dp(12f)
        val iconSize = g.dp(26f)
        val iconLeft = inset.left + pad
        val iconTop = inset.centerY - iconSize / 2f
        if (n.icon != null) {
            drawArtwork(canvas, n.icon, iconLeft, iconTop, iconSize, iconSize, g.dp(7f), alpha, 0xFF3A3A3C.toInt())
        } else {
            shapePaint.color = withAlpha(Color.WHITE, 0.12f * alpha)
            tmpRect.set(iconLeft, iconTop, iconLeft + iconSize, iconTop + iconSize)
            canvas.drawRoundRect(tmpRect, g.dp(7f), g.dp(7f), shapePaint)
        }

        val textLeft = iconLeft + iconSize + g.dp(10f)
        val textRight = inset.right - pad
        secondary.textSize = g.dp(9.5f)
        secondary.color = withAlpha(Color.WHITE, 0.45f * alpha)
        drawEllipsized(canvas, n.appLabel, textLeft, inset.centerY - g.dp(5f), textRight - textLeft, secondary)

        primary.textSize = g.dp(12f)
        primary.color = withAlpha(Color.WHITE, 0.95f * alpha)
        drawEllipsized(canvas, n.title, textLeft, inset.centerY + g.dp(9f), textRight - textLeft, primary)
    }

    // -------------------------------------------------------------- assistant

    private fun drawAssistant(
        canvas: Canvas,
        a: LyraAssistantInfo,
        alpha: Float,
        inset: Inset,
        g: LyraGeometry
    ) {
        val pad = g.dp(16f)
        val orbR = g.dp(15f)
        val orbCx = inset.left + pad + orbR
        val orbCy = inset.centerY - g.dp(12f)

        // Breathing ring while listening.
        if (a.listening) {
            val t = (System.currentTimeMillis() % 1600L) / 1600f
            val rr = orbR * (1.05f + 0.55f * t)
            strokePaint.strokeWidth = g.dp(1.6f)
            strokePaint.color = withAlpha(0xFF7C5CFF.toInt(), (1f - t) * 0.55f * alpha)
            canvas.drawCircle(orbCx, orbCy, rr, strokePaint)
        }

        shapePaint.color = withAlpha(0xFF7C5CFF.toInt(), 0.95f * alpha)
        canvas.drawCircle(orbCx, orbCy, orbR, shapePaint)
        drawMicGlyph(canvas, orbCx, orbCy, orbR * 0.55f, alpha)

        val textLeft = orbCx + orbR + g.dp(12f)
        val textRight = inset.right - pad
        val headline = when {
            a.listening -> "Escuchando…"
            a.reply.isNotBlank() -> "Lyra"
            else -> "Lyra"
        }
        primary.textSize = g.dp(12.5f)
        primary.color = withAlpha(Color.WHITE, 0.95f * alpha)
        drawEllipsized(canvas, headline, textLeft, inset.centerY - g.dp(10f), textRight - textLeft, primary)

        secondary.textSize = g.dp(11f)
        secondary.color = withAlpha(Color.WHITE, 0.55f * alpha)
        val body = when {
            a.listening && a.transcript.isNotBlank() -> a.transcript
            a.reply.isNotBlank() -> a.reply
            else -> "Toca dos veces para hablar"
        }
        drawEllipsized(canvas, body, textLeft, inset.centerY + g.dp(8f), textRight - textLeft, secondary)
    }

    // ----------------------------------------------------------------- toast

    private fun drawToast(
        canvas: Canvas,
        icon: Bitmap?,
        title: String,
        text: String,
        alpha: Float,
        inset: Inset,
        g: LyraGeometry
    ) {
        val pad = g.dp(11f)
        val iconSize = g.dp(22f)
        val iconLeft = inset.left + pad
        val iconTop = inset.centerY - iconSize / 2f
        if (icon != null) {
            drawArtwork(canvas, icon, iconLeft, iconTop, iconSize, iconSize, g.dp(6f), alpha, 0xFF3A3A3C.toInt())
        } else {
            shapePaint.color = withAlpha(0xFF7C5CFF.toInt(), 0.9f * alpha)
            canvas.drawCircle(iconLeft + iconSize / 2f, inset.centerY, iconSize / 2f, shapePaint)
        }

        val textLeft = iconLeft + iconSize + g.dp(9f)
        val textRight = inset.right - pad
        primary.textSize = g.dp(11.5f)
        primary.color = withAlpha(Color.WHITE, 0.96f * alpha)
        val hasSecond = text.isNotBlank()
        val titleY = if (hasSecond) inset.centerY - g.dp(4f) else inset.centerY + g.dp(4f)
        drawEllipsized(canvas, title, textLeft, titleY, textRight - textLeft, primary)

        if (hasSecond) {
            secondary.textSize = g.dp(10f)
            secondary.color = withAlpha(Color.WHITE, 0.52f * alpha)
            drawEllipsized(canvas, text, textLeft, inset.centerY + g.dp(10f), textRight - textLeft, secondary)
        }
    }

    // ----------------------------------------------------------------- queue

    private fun drawQueue(
        canvas: Canvas,
        queue: List<String>,
        media: LyraMedia,
        alpha: Float,
        inset: Inset,
        g: LyraGeometry
    ) {
        val pad = g.dp(14f)
        secondary.textSize = g.dp(9.5f)
        secondary.color = withAlpha(Color.WHITE, 0.42f * alpha)
        canvas.drawText("A CONTINUACIÓN", inset.left + pad, inset.top + g.dp(16f), secondary)

        var y = inset.top + g.dp(34f)
        val rowH = g.dp(22f)
        if (queue.isEmpty()) {
            primary.textSize = g.dp(11.5f)
            primary.color = withAlpha(Color.WHITE, 0.5f * alpha)
            canvas.drawText("La cola está vacía", inset.left + pad, y + g.dp(10f), primary)
            return
        }
        for (i in 0 until min(queue.size, 3)) {
            if (y > inset.bottom - g.dp(10f)) break
            shapePaint.color = withAlpha(media.accent, 0.55f * alpha)
            canvas.drawCircle(inset.left + pad + g.dp(2f), y + g.dp(4f), g.dp(2f), shapePaint)
            primary.textSize = g.dp(11.5f)
            primary.color = withAlpha(Color.WHITE, 0.9f * alpha)
            drawEllipsized(
                canvas, queue[i],
                inset.left + pad + g.dp(10f), y + g.dp(8f),
                inset.width - pad * 2 - g.dp(10f), primary
            )
            y += rowH
        }
    }

    // ------------------------------------------------------------- primitives

    private fun drawArtwork(
        canvas: Canvas,
        bitmap: Bitmap?,
        left: Float,
        top: Float,
        w: Float,
        h: Float,
        radius: Float,
        alpha: Float,
        fallbackColor: Int
    ) {
        tmpRect.set(left, top, left + w, top + h)
        if (bitmap == null) {
            shapePaint.color = withAlpha(fallbackColor, 0.85f * alpha)
            canvas.drawRoundRect(tmpRect, radius, radius, shapePaint)
            shapePaint.color = withAlpha(Color.WHITE, 0.28f * alpha)
            canvas.drawCircle(left + w * 0.5f, top + h * 0.42f, w * 0.13f, shapePaint)
            return
        }
        val save = canvas.save()
        tmpPath.reset()
        LyraShapes.roundRect(tmpPath, left, top, left + w, top + h, radius, 0.5f)
        canvas.clipPath(tmpPath)
        srcRect.set(0, 0, bitmap.width, bitmap.height)
        shapePaint.alpha = (255 * alpha).toInt().coerceIn(0, 255)
        canvas.drawBitmap(bitmap, srcRect, tmpRect, shapePaint)
        shapePaint.alpha = 255
        canvas.restoreToCount(save)
    }

    private fun drawWaveStrip(
        canvas: Canvas,
        levels: FloatArray,
        left: Float,
        top: Float,
        right: Float,
        height: Float,
        accent: Int,
        pulse: Float,
        alpha: Float
    ) {
        val bars = 18
        val span = right - left
        val barW = span / (bars * 1.9f)
        val gap = (span - bars * barW) / (bars - 1).coerceAtLeast(1)
        shapePaint.color = withAlpha(accent, 0.9f * alpha)
        for (i in 0 until bars) {
            val src = if (levels.isEmpty()) 0.25f
            else levels[(i * levels.size / bars).coerceIn(0, levels.size - 1)]
            val level = src.coerceIn(0.08f, 1f)
            val h = height * (0.18f + level * 0.82f) * (1f + pulse * 0.12f)
            val x = left + i * (barW + gap)
            tmpRect.set(x, top + (height - h) / 2f, x + barW, top + (height + h) / 2f)
            canvas.drawRoundRect(tmpRect, barW / 2f, barW / 2f, shapePaint)
        }
    }

    private fun drawPlayPause(canvas: Canvas, cx: Float, cy: Float, size: Float, playing: Boolean, alpha: Float) {
        shapePaint.color = withAlpha(Color.WHITE, 0.98f * alpha)
        if (playing) {
            val barW = size * 0.34f
            val gap = size * 0.30f
            tmpRect.set(cx - gap / 2f - barW, cy - size, cx - gap / 2f, cy + size)
            canvas.drawRoundRect(tmpRect, barW * 0.35f, barW * 0.35f, shapePaint)
            tmpRect.set(cx + gap / 2f, cy - size, cx + gap / 2f + barW, cy + size)
            canvas.drawRoundRect(tmpRect, barW * 0.35f, barW * 0.35f, shapePaint)
        } else {
            tmpPath.reset()
            tmpPath.moveTo(cx - size * 0.55f, cy - size)
            tmpPath.lineTo(cx + size * 0.95f, cy)
            tmpPath.lineTo(cx - size * 0.55f, cy + size)
            tmpPath.close()
            canvas.drawPath(tmpPath, shapePaint)
        }
    }

    private fun drawPrevious(canvas: Canvas, cx: Float, cy: Float, size: Float, alpha: Float) {
        shapePaint.color = withAlpha(Color.WHITE, 0.82f * alpha)
        tmpPath.reset()
        tmpPath.moveTo(cx + size * 0.55f, cy - size * 0.85f)
        tmpPath.lineTo(cx - size * 0.55f, cy)
        tmpPath.lineTo(cx + size * 0.55f, cy + size * 0.85f)
        tmpPath.close()
        canvas.drawPath(tmpPath, shapePaint)
        tmpRect.set(cx - size * 0.95f, cy - size * 0.85f, cx - size * 0.6f, cy + size * 0.85f)
        canvas.drawRoundRect(tmpRect, size * 0.12f, size * 0.12f, shapePaint)
    }

    private fun drawNext(canvas: Canvas, cx: Float, cy: Float, size: Float, alpha: Float) {
        shapePaint.color = withAlpha(Color.WHITE, 0.82f * alpha)
        tmpPath.reset()
        tmpPath.moveTo(cx - size * 0.55f, cy - size * 0.85f)
        tmpPath.lineTo(cx + size * 0.55f, cy)
        tmpPath.lineTo(cx - size * 0.55f, cy + size * 0.85f)
        tmpPath.close()
        canvas.drawPath(tmpPath, shapePaint)
        tmpRect.set(cx + size * 0.6f, cy - size * 0.85f, cx + size * 0.95f, cy + size * 0.85f)
        canvas.drawRoundRect(tmpRect, size * 0.12f, size * 0.12f, shapePaint)
    }

    private fun drawMicGlyph(canvas: Canvas, cx: Float, cy: Float, r: Float, alpha: Float) {
        shapePaint.color = withAlpha(Color.WHITE, 0.98f * alpha)
        tmpRect.set(cx - r * 0.34f, cy - r, cx + r * 0.34f, cy + r * 0.28f)
        canvas.drawRoundRect(tmpRect, r * 0.34f, r * 0.34f, shapePaint)
        strokePaint.strokeWidth = r * 0.16f
        strokePaint.strokeCap = Paint.Cap.ROUND
        strokePaint.color = withAlpha(Color.WHITE, 0.98f * alpha)
        tmpRect.set(cx - r * 0.66f, cy - r * 0.52f, cx + r * 0.66f, cy + r * 0.62f)
        canvas.drawArc(tmpRect, 0f, 180f, false, strokePaint)
        canvas.drawLine(cx, cy + r * 0.62f, cx, cy + r * 1.02f, strokePaint)
    }

    // ---------------------------------------------------------------- text

    private fun drawEllipsized(
        canvas: Canvas,
        text: String,
        x: Float,
        baseline: Float,
        maxWidth: Float,
        paint: Paint
    ) {
        if (text.isEmpty() || maxWidth <= 0f) return
        val count = paint.breakText(text, true, maxWidth, null)
        if (count >= text.length) {
            canvas.drawText(text, x, baseline, paint)
            return
        }
        if (count <= 1) return
        val trimmed = text.substring(0, maxOf(1, count - 1)) + "…"
        canvas.drawText(trimmed, x, baseline, paint)
    }

    private fun withAlpha(color: Int, alpha: Float): Int {
        val a = (Color.alpha(color) * alpha.coerceIn(0f, 1f)).toInt().coerceIn(0, 255)
        return Color.argb(a, Color.red(color), Color.green(color), Color.blue(color))
    }

    fun formatDuration(ms: Long): String {
        val total = (ms / 1000).coerceAtLeast(0)
        val m = total / 60
        val s = total % 60
        return "%d:%02d".format(m, s)
    }

    /** Small helper used by the service to build a smooth level array from raw FFT. */
    fun levelsFromWaveform(waveform: ByteArray?, out: FloatArray): FloatArray {
        if (waveform == null || waveform.isEmpty()) {
            for (i in out.indices) out[i] = 0.12f
            return out
        }
        val chunk = max(1, waveform.size / out.size)
        for (i in out.indices) {
            var sum = 0f
            var count = 0
            val start = i * chunk
            val end = min(waveform.size, start + chunk)
            for (j in start until end) {
                sum += abs(waveform[j].toInt()).toFloat()
                count++
            }
            val avg = if (count > 0) sum / count else 0f
            out[i] = (avg / 128f).coerceIn(0.06f, 1f)
        }
        return out
    }
}
