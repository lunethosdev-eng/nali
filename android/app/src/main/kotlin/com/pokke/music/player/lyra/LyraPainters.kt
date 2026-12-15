package com.pokke.music.player.lyra

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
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
 *
 * ## V2 design language
 * The expanded surface is modelled on the real iOS Dynamic Island music card:
 * artwork on the left, title/artist beside it, a live waveform pinned top-right,
 * a hairline scrubber flanked by elapsed / remaining timestamps, and a five-slot
 * transport row where the play/pause control is the only *filled* element.
 * The assistant is no longer a separate window: it renders here as a Siri-style
 * particle orb that morphs cluster -> ring -> orbit while the status label types
 * out what Lyra is doing.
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
    private val monoPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        letterSpacing = 0.02f
    }
    private val shapePaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val arcPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val glowPaint = Paint(Paint.ANTI_ALIAS_FLAG)

    private val tmpPath = Path()
    private val tmpRect = RectF()
    private val srcRect = Rect()

    /** Cached halo shader for the assistant orb, rebuilt only when its radius changes. */
    private var haloShader: RadialGradient? = null
    private var haloRadius = -1f

    /**
     * 0..1 strength of the glass treatment. Pushed in by [LyraIslandView] from the
     * `glass_intensity` preference so every highlight, sheen and bloom scales together.
     */
    var glassIntensity: Float = 1f

    /** `midnight` / `aurora` / `rose` / `violet` — controls the ambient accent bloom. */
    var backgroundPreset: String = "aurora"

    /** `spectrum` / `wave` / `pulse` / `dots` — mirrors the `animation_style` preference. */
    var visualizerStyle: String = "spectrum"
    var visualizerColorOverride: Int = 0
    var visualizerIntensity: Float = 1f

    /** Tint of the ambient bloom behind the card, derived from the background preset. */
    private fun bloomColor(accent: Int): Int = when (backgroundPreset) {
        "midnight" -> Color.WHITE
        "rose" -> 0xFFFF6FA5.toInt()
        "violet" -> 0xFF9B7BFF.toInt()
        else -> accent
    }

    /** Multiplier applied to every decorative highlight. */
    private val glass: Float get() = glassIntensity.coerceIn(0.15f, 1f)

    /** Multiplier applied to the accent bloom behind artwork / cards. */
    private val bloom: Float
        get() = when (backgroundPreset) {
            "plain" -> 0.35f
            "noir" -> 0.6f
            else -> 1f
        } * glass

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
        queue: List<LyraQueueItem>,
        levels: FloatArray,
        pulse: Float,
        alpha: Float,
        inset: Inset,
        geometry: LyraGeometry,
        density: Float,
        timeMs: Long = System.currentTimeMillis()
    ) {
        if (alpha <= 0.01f) return
        when (content) {
            LyraContent.NONE, LyraContent.CAMERA_DOT -> Unit
            LyraContent.MUSIC_MINI -> drawMusicMini(canvas, media, levels, pulse, alpha, inset, geometry)
            LyraContent.MUSIC_FULL -> drawMusicFull(canvas, media, levels, pulse, alpha, inset, geometry, timeMs)
            LyraContent.TIMER_MINI -> drawTimerMini(canvas, timer, alpha, inset, geometry)
            LyraContent.TIMER_FULL -> drawTimerFull(canvas, timer, alpha, inset, geometry, timeMs)
            LyraContent.SONG_TIMER_FULL -> drawTimerFull(
                canvas,
                LyraTimerInfo(
                    remainingMs = (media.durationMs - media.positionMs).coerceAtLeast(0L),
                    totalMs = media.durationMs,
                    label = "Tiempo restante de canción"
                ),
                alpha, inset, geometry, timeMs, 0xFFB88CFF.toInt()
            )
            LyraContent.SPLIT_MUSIC_TIMER -> drawSplit(canvas, media, timer, levels, pulse, alpha, inset, geometry, timeMs)
            LyraContent.NOTIFICATION -> drawNotification(canvas, notification, alpha, inset, geometry)
            LyraContent.ASSISTANT -> drawAssistant(canvas, assistant, alpha, inset, geometry, timeMs)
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
        val available = inset.right - g.dp(24f) - barLeft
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

        // Purple progress ring is the remaining-song indicator (distinct from Android timers).
        if (media.showSongTimer && media.durationMs > 0L) {
            val cx = inset.right - g.dp(12f)
            val cy = inset.centerY
            val radius = g.dp(5.2f)
            strokePaint.style = Paint.Style.STROKE
            strokePaint.strokeWidth = g.dp(2f)
            strokePaint.strokeCap = Paint.Cap.ROUND
            strokePaint.color = withAlpha(0xFFB88CFF.toInt(), 0.22f * alpha)
            canvas.drawCircle(cx, cy, radius, strokePaint)
            strokePaint.color = withAlpha(0xFFB88CFF.toInt(), 0.98f * alpha)
            val progress = (1f - media.positionMs.toFloat() / media.durationMs).coerceIn(0f, 1f)
            tmpRect.set(cx - radius, cy - radius, cx + radius, cy + radius)
            canvas.drawArc(tmpRect, -90f, progress * 360f, false, strokePaint)
            strokePaint.style = Paint.Style.FILL
        }
    }

    private fun drawTimerMini(canvas: Canvas, timer: LyraTimerInfo, alpha: Float, inset: Inset, g: LyraGeometry) {
        val cx = inset.right - g.dp(19f)
        val cy = inset.centerY
        val radius = g.dp(9f)
        val fraction = if (timer.totalMs > 0L) (timer.remainingMs.toFloat() / timer.totalMs).coerceIn(0f, 1f) else 0f
        strokePaint.style = Paint.Style.STROKE
        strokePaint.strokeWidth = g.dp(2.4f)
        strokePaint.strokeCap = Paint.Cap.ROUND
        strokePaint.color = withAlpha(0xFFFFA64D.toInt(), 0.24f * alpha)
        canvas.drawCircle(cx, cy, radius, strokePaint)
        strokePaint.color = withAlpha(0xFFFFA64D.toInt(), 0.98f * alpha)
        tmpRect.set(cx - radius, cy - radius, cx + radius, cy + radius)
        canvas.drawArc(tmpRect, -90f, fraction * 360f, false, strokePaint)
        monoPaint.textSize = g.dp(5.2f)
        monoPaint.textAlign = Paint.Align.CENTER
        monoPaint.color = withAlpha(Color.WHITE, 0.94f * alpha)
        canvas.drawText(formatDuration(timer.remainingMs), cx, cy + g.dp(1.9f), monoPaint)
        monoPaint.textAlign = Paint.Align.LEFT
        strokePaint.style = Paint.Style.FILL
    }

    private fun drawTimerFull(
        canvas: Canvas, timer: LyraTimerInfo, alpha: Float, inset: Inset,
        g: LyraGeometry, timeMs: Long, accent: Int = 0xFFFFA64D.toInt()
    ) {
        val centerX = inset.centerX
        val centerY = inset.centerY - g.dp(4f)
        val radius = min(inset.width, inset.height) * 0.22f
        val fraction = if (timer.totalMs > 0L) (timer.remainingMs.toFloat() / timer.totalMs).coerceIn(0f, 1f) else 0f
        shapePaint.color = withAlpha(accent, 0.07f * alpha)
        canvas.drawCircle(centerX, centerY, radius + g.dp(13f), shapePaint)
        strokePaint.style = Paint.Style.STROKE
        strokePaint.strokeWidth = g.dp(5f)
        strokePaint.strokeCap = Paint.Cap.ROUND
        strokePaint.color = withAlpha(Color.WHITE, 0.12f * alpha)
        canvas.drawCircle(centerX, centerY, radius, strokePaint)
        strokePaint.color = withAlpha(accent, alpha)
        tmpRect.set(centerX - radius, centerY - radius, centerX + radius, centerY + radius)
        canvas.drawArc(tmpRect, -90f, fraction * 360f, false, strokePaint)
        strokePaint.style = Paint.Style.FILL
        monoPaint.textAlign = Paint.Align.CENTER
        monoPaint.textSize = g.dp(25f)
        monoPaint.color = withAlpha(Color.WHITE, 0.98f * alpha)
        canvas.drawText(formatDuration(timer.remainingMs), centerX, centerY + g.dp(8f), monoPaint)
        monoPaint.textSize = g.dp(11f)
        monoPaint.color = withAlpha(accent, 0.95f * alpha)
        canvas.drawText(timer.label.ifBlank { "Temporizador" }, centerX, centerY + radius + g.dp(30f), monoPaint)
        monoPaint.textAlign = Paint.Align.LEFT
    }

    // --------------------------------------------------------- expanded card

    /**
     * The hero state. Laid out like the iOS 26 music island:
     *
     *  ┌──────────────────────────────────────────────┐
     *  │ ▛▀▀▜   Title                      ▁▃▅▂▇      │
     *  │ ▙▄▄▟   Artist                                │
     *  │  0:42  ──────────●──────────────────  -2:31  │
     *  │        ⟲15   ⏮   (▶)   ⏭   15⟳              │
     *  └──────────────────────────────────────────────┘
     */
    private fun drawMusicFull(
        canvas: Canvas,
        media: LyraMedia,
        levels: FloatArray,
        pulse: Float,
        alpha: Float,
        inset: Inset,
        g: LyraGeometry,
        timeMs: Long
    ) {
        // Cover-tinted liquid background: soft gradient from the artwork palette, clipped
        // by the caller to the island path so it never leaks outside.
        val accent = media.accent
        val accentSecondaryColor = media.accentSecondary
        val bgTop = Color.argb((0.14f * alpha * 255).toInt().coerceIn(0, 255), Color.red(accent), Color.green(accent), Color.blue(accent))
        val bgBot = Color.argb((0.06f * alpha * 255).toInt().coerceIn(0, 255), Color.red(accentSecondaryColor), Color.green(accentSecondaryColor), Color.blue(accentSecondaryColor))
        shapePaint.shader = android.graphics.LinearGradient(
            inset.left, inset.top, inset.left, inset.bottom,
            intArrayOf(bgTop, 0x00000000, bgBot),
            floatArrayOf(0f, 0.55f, 1f),
            Shader.TileMode.CLAMP
        )
        canvas.drawRoundRect(
            inset.left, inset.top, inset.right, inset.bottom,
            g.dp(22f), g.dp(22f), shapePaint
        )
        shapePaint.shader = null

        // Keep the surface clean: no bright inner arcs or decorative rings around the cover.

        val pad = g.dp(16f)
        val artSize = g.dp(56f)
        val artLeft = inset.left + pad
        val artTop = inset.top + pad

        drawArtwork(canvas, media.artwork, artLeft, artTop, artSize, artSize, g.dp(13f), alpha, media.accent)

        // Live waveform pinned to the top-right corner, exactly like iOS.
        val waveW = g.dp(42f)
        val waveH = g.dp(20f)
        val waveRight = inset.right - pad
        val waveTop = artTop + g.dp(4f)
        drawWaveStrip(canvas, levels, waveRight - waveW, waveTop, waveRight, waveH, media.accent, pulse, alpha)

        val textLeft = artLeft + artSize + g.dp(14f)
        val textRight = waveRight - waveW - g.dp(10f)
        val titleSize = g.dp(15f)
        val artistSize = g.dp(12.5f)

        primary.textSize = titleSize
        primary.color = withAlpha(Color.WHITE, 0.98f * alpha)
        val titleY = artTop + titleSize * 0.92f
        drawEllipsized(canvas, media.title.ifBlank { "Nali" }, textLeft, titleY, textRight - textLeft, primary)

        secondary.textSize = artistSize
        secondary.color = withAlpha(Color.WHITE, 0.56f * alpha)
        val artistY = titleY + artistSize * 1.62f
        if (media.lyricText.isNotBlank()) {
            drawKaraokeLine(canvas, media.lyricText, textLeft, artistY,
                textRight - textLeft, secondary, media.lyricProgress, accent, alpha)
        } else {
            drawEllipsized(canvas, media.artist.ifBlank { "Reproduciendo" }, textLeft, artistY, textRight - textLeft, secondary)
        }

        // ---- scrubber with elapsed / remaining timestamps
        val barY = artTop + artSize + g.dp(18f)
        val frac = if (media.durationMs > 0) {
            (media.positionMs.toFloat() / media.durationMs).coerceIn(0f, 1f)
        } else 0f

        monoPaint.textSize = g.dp(9f)
        monoPaint.color = withAlpha(Color.WHITE, 0.5f * alpha)
        val elapsed = formatDuration(media.positionMs)
        val remaining = "-" + formatDuration((media.durationMs - media.positionMs).coerceAtLeast(0L))
        val elapsedW = monoPaint.measureText(elapsed)
        val remainingW = monoPaint.measureText(remaining)
        val barLeft = inset.left + pad + elapsedW + g.dp(10f)
        val barRight = inset.right - pad - remainingW - g.dp(10f)

        canvas.drawText(elapsed, inset.left + pad, barY + g.dp(3f), monoPaint)
        monoPaint.color = withAlpha(Color.WHITE, 0.4f * alpha)
        canvas.drawText(remaining, inset.right - pad - remainingW, barY + g.dp(3f), monoPaint)

        // Track + fill + thumb, hairline thin like iOS.
        strokePaint.strokeCap = Paint.Cap.ROUND
        strokePaint.strokeWidth = g.dp(4f)
        strokePaint.color = withAlpha(Color.WHITE, 0.14f * alpha)
        canvas.drawLine(barLeft, barY, barRight, barY, strokePaint)

        val filledRight = barLeft + (barRight - barLeft) * frac
        if (frac > 0f) {
            strokePaint.color = withAlpha(media.accent, 0.96f * alpha)
            canvas.drawLine(barLeft, barY, filledRight, barY, strokePaint)
        }
        shapePaint.color = withAlpha(media.accent, 0.18f * alpha)
        canvas.drawCircle(filledRight, barY, g.dp(7.5f), shapePaint)
        shapePaint.color = withAlpha(Color.WHITE, 0.98f * alpha)
        canvas.drawCircle(filledRight, barY, g.dp(4.6f), shapePaint)

        // ---- transport row: 15-back, prev, filled play/pause, next, 15-forward
        val cy = inset.bottom - g.dp(30f)
        val cx = inset.centerX
        val step = g.dp(44f)
        drawSkip(canvas, cx - step * 2f, cy, g.dp(10f), forward = false, alpha = alpha, g = g)
        drawPrevious(canvas, cx - step, cy, g.dp(8.5f), alpha)
        drawPlayPauseButton(canvas, cx, cy, g.dp(21f), media.isPlaying, alpha, media.accent, g)
        drawNext(canvas, cx + step, cy, g.dp(8.5f), alpha)
        drawSkip(canvas, cx + step * 2f, cy, g.dp(10f), forward = true, alpha = alpha, g = g)
    }

    /**
     * A very subtle inner highlight + bottom hairline that turns the flat black
     * island into a piece of glass. Drawn under the content, never over it.
     */
    /** Draws a lyric line with a left-to-right character fill synchronized to playback. */
    private fun drawKaraokeLine(
        canvas: Canvas, text: String, x: Float, baseline: Float, maxWidth: Float,
        paint: Paint, progress: Float, accent: Int, alpha: Float
    ) {
        if (text.isEmpty() || maxWidth <= 0f) return
        val fitted = android.text.TextUtils.ellipsize(
            text, android.text.TextPaint(paint), maxWidth, android.text.TextUtils.TruncateAt.END
        ).toString()
        val activeCount = (fitted.length * progress.coerceIn(0f, 1f)).toInt()
        var cursor = x
        val originalColor = paint.color
        for (index in fitted.indices) {
            val char = fitted[index].toString()
            paint.color = if (index < activeCount) withAlpha(accent, 0.98f * alpha)
                else withAlpha(Color.WHITE, 0.48f * alpha)
            canvas.drawText(char, cursor, baseline, paint)
            cursor += paint.measureText(char)
        }
        paint.color = originalColor
    }

    private fun drawInnerGlass(canvas: Canvas, inset: Inset, g: LyraGeometry, alpha: Float) {
        // Top inner highlight: a thin bright arc that fades out.
        strokePaint.strokeWidth = g.dp(1.2f)
        strokePaint.strokeCap = Paint.Cap.ROUND
        strokePaint.color = withAlpha(Color.WHITE, 0.10f * alpha * glass)
        val r = g.dp(18f)
        tmpRect.set(
            inset.left + g.dp(10f),
            inset.top + g.dp(1f),
            inset.right - g.dp(10f),
            inset.top + g.dp(1f) + r * 2f
        )
        canvas.drawArc(tmpRect, 200f, 140f, false, strokePaint)

        // Bottom inner shadow so the card looks recessed into the display.
        strokePaint.color = withAlpha(Color.BLACK, 0.22f * alpha * glass)
        tmpRect.set(
            inset.left + g.dp(12f),
            inset.bottom - g.dp(1f) - r * 2f,
            inset.right - g.dp(12f),
            inset.bottom - g.dp(1f)
        )
        canvas.drawArc(tmpRect, 20f, 140f, false, strokePaint)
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
        g: LyraGeometry,
        timeMs: Long
    ) {
        val pad = g.dp(12f)
        val artSize = g.dp(38f)
        val artLeft = inset.left + pad
        val artTop = inset.centerY - artSize / 2f
        drawArtwork(canvas, media.artwork, artLeft, artTop, artSize, artSize, g.dp(9f), alpha, media.accent)

        val textLeft = artLeft + artSize + g.dp(10f)
        val textRight = inset.right - g.dp(64f)
        primary.textSize = g.dp(12.5f)
        primary.color = withAlpha(Color.WHITE, 0.96f * alpha)
        drawEllipsized(canvas, media.title.ifBlank { "Nali" }, textLeft, inset.centerY - g.dp(2f), textRight - textLeft, primary)

        secondary.textSize = g.dp(10f)
        secondary.color = withAlpha(Color.WHITE, 0.5f * alpha)
        drawEllipsized(canvas, media.artist.ifBlank { "Reproduciendo" }, textLeft, inset.centerY + g.dp(13f), textRight - textLeft, secondary)

        // Timer ring on the right, with a soft breathing glow while it runs.
        val ringCx = inset.right - g.dp(30f)
        val ringCy = inset.centerY
        val ringR = g.dp(15f)
        val frac = if (timer.totalMs > 0) {
            (timer.remainingMs.toFloat() / timer.totalMs).coerceIn(0f, 1f)
        } else 0f

        shapePaint.color = withAlpha(media.accentSecondary, 0.14f * alpha)
        canvas.drawCircle(ringCx, ringCy, ringR + g.dp(3f), shapePaint)

        strokePaint.strokeWidth = g.dp(3f)
        strokePaint.strokeCap = Paint.Cap.ROUND
        strokePaint.color = withAlpha(Color.WHITE, 0.12f * alpha)
        canvas.drawCircle(ringCx, ringCy, ringR, strokePaint)

        strokePaint.color = withAlpha(media.accentSecondary, 0.95f * alpha)
        tmpRect.set(ringCx - ringR, ringCy - ringR, ringCx + ringR, ringCy + ringR)
        canvas.drawArc(tmpRect, -90f, 360f * frac, false, strokePaint)

        monoPaint.textSize = g.dp(9f)
        monoPaint.color = withAlpha(Color.WHITE, 0.92f * alpha)
        monoPaint.textAlign = Paint.Align.CENTER
        canvas.drawText(formatDuration(timer.remainingMs), ringCx, ringCy + g.dp(3.2f), monoPaint)
        monoPaint.textAlign = Paint.Align.LEFT
    }

    /**
     * Contents of the detached satellite bubble: a progress ring plus the live countdown.
     * The bubble only exists in the liquid split state, so this is what makes the
     * detachment meaningful instead of purely decorative.
     */
    fun drawSatelliteBubble(
        canvas: Canvas,
        cx: Float,
        cy: Float,
        radius: Float,
        remainingMs: Long,
        totalMs: Long,
        accent: Int,
        alpha: Float,
        g: LyraGeometry
    ) {
        if (alpha <= 0.02f || radius <= 1f) return
        val ringR = radius * 0.72f
        val frac = if (totalMs > 0) (remainingMs.toFloat() / totalMs).coerceIn(0f, 1f) else 0f

        strokePaint.strokeWidth = g.dp(2.2f)
        strokePaint.strokeCap = Paint.Cap.ROUND
        strokePaint.color = withAlpha(255, 0.14f * alpha)
        canvas.drawCircle(cx, cy, ringR, strokePaint)

        strokePaint.color = withAlpha(accent, 0.95f * alpha)
        tmpRect.set(cx - ringR, cy - ringR, cx + ringR, cy + ringR)
        canvas.drawArc(tmpRect, -90f, 360f * frac, false, strokePaint)

        monoPaint.textSize = radius * 0.44f
        monoPaint.color = withAlpha(255, 0.95f * alpha)
        monoPaint.textAlign = Paint.Align.CENTER
        canvas.drawText(formatDuration(remainingMs), cx, cy + radius * 0.15f, monoPaint)
        monoPaint.textAlign = Paint.Align.LEFT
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

    /**
     * Siri-style assistant, rendered *inside* the island.
     *
     * Left: a particle orb of [ORB_DOTS] glowing points that morphs between three
     * arrangements — a tight cluster (idle/answer), a breathing ring (listening),
     * and a rotating orbit (thinking). Right: the status label and, once there is
     * one, the reply text.
     */
    private fun drawAssistant(
        canvas: Canvas,
        a: LyraAssistantInfo,
        alpha: Float,
        inset: Inset,
        g: LyraGeometry,
        timeMs: Long
    ) {
        val pad = g.dp(16f)
        val orbR = g.dp(17f)
        val orbCx = inset.left + pad + orbR
        val orbCy = inset.centerY

        val phase = a.resolvedPhase()
        val t = timeMs.toFloat() / 1000f

        // ---- halo: soft radial bloom behind the dots
        drawOrbHalo(canvas, orbCx, orbCy, orbR, a.level, phase, alpha, t)

        // ---- the dots themselves
        val ringAmount = when (phase) {
            LyraAssistantPhase.IDLE -> 0.18f
            LyraAssistantPhase.LISTENING -> 0.62f + a.level * 0.30f
            LyraAssistantPhase.THINKING -> 0.86f
            LyraAssistantPhase.SPEAKING -> 0.70f + sin(t * 5.4f) * 0.08f
            LyraAssistantPhase.ANSWER -> 0.30f
        }
        val spin = when (phase) {
            LyraAssistantPhase.THINKING -> t * 2.1f
            LyraAssistantPhase.LISTENING -> t * 0.55f
            LyraAssistantPhase.SPEAKING -> t * 1.3f
            else -> t * 0.22f
        }
        val breathe = 1f + sin(t * 1.9f) * 0.06f

        val n = ORB_DOTS
        for (i in 0 until n) {
            val baseAngle = (i.toFloat() / n) * TWO_PI
            val angle = baseAngle + spin
            // Alternate dots sit slightly closer, giving the cluster an organic, non-uniform look.
            val radiusJitter = if (i % 3 == 0) 0.78f else if (i % 3 == 1) 1f else 0.88f
            val orbitR = orbR * ringAmount * radiusJitter * breathe
            val dotR = orbR * (0.115f + 0.05f * ((i * 7) % 5) / 4f)
            val x = orbCx + cos(angle) * orbitR
            val y = orbCy + sin(angle) * orbitR

            // Each dot gets its own twinkle so the orb never looks like a static ring.
            val twinkle = 0.55f + 0.45f * (0.5f + 0.5f * sin(t * 3.1f + i * 1.7f))
            shapePaint.color = withAlpha(Color.WHITE, twinkle * 0.95f * alpha)
            canvas.drawCircle(x, y, dotR, shapePaint)
        }

        // Central seed dot keeps the cluster readable when it collapses.
        if (ringAmount < 0.5f) {
            shapePaint.color = withAlpha(Color.WHITE, 0.9f * alpha)
            canvas.drawCircle(orbCx, orbCy, orbR * 0.16f, shapePaint)
        }

        // ---- text block
        val textLeft = orbCx + orbR + g.dp(14f)
        val textRight = inset.right - pad
        val label = a.resolvedLabel()
        val hasReply = a.reply.isNotBlank() && phase == LyraAssistantPhase.ANSWER

        primary.textSize = g.dp(13f)
        primary.color = withAlpha(Color.WHITE, 0.96f * alpha)
        val labelY = if (hasReply) inset.centerY - g.dp(6f) else inset.centerY + g.dp(4.5f)
        drawEllipsized(canvas, label, textLeft, labelY, textRight - textLeft, primary)

        if (hasReply) {
            secondary.textSize = g.dp(11f)
            secondary.color = withAlpha(Color.WHITE, 0.58f * alpha)
            drawEllipsized(canvas, a.reply, textLeft, inset.centerY + g.dp(12f), textRight - textLeft, secondary)
        } else if (a.transcript.isNotBlank() && phase == LyraAssistantPhase.LISTENING) {
            secondary.textSize = g.dp(11f)
            secondary.color = withAlpha(Color.WHITE, 0.5f * alpha)
            drawEllipsized(canvas, a.transcript, textLeft, inset.centerY + g.dp(16f), textRight - textLeft, secondary)
        }
    }

    private fun drawOrbHalo(
        canvas: Canvas,
        cx: Float,
        cy: Float,
        orbR: Float,
        level: Float,
        phase: LyraAssistantPhase,
        alpha: Float,
        t: Float
    ) {
        val intensity = when (phase) {
            LyraAssistantPhase.LISTENING -> 0.34f + level * 0.30f
            LyraAssistantPhase.THINKING -> 0.30f
            LyraAssistantPhase.SPEAKING -> 0.36f + sin(t * 5.4f) * 0.06f
            LyraAssistantPhase.ANSWER -> 0.22f
            LyraAssistantPhase.IDLE -> 0.14f
        }
        val radius = orbR * (1.9f + intensity * 0.8f)
        val shader = haloShaderFor(radius)
        glowPaint.shader = shader
        glowPaint.alpha = (255 * intensity * alpha).toInt().coerceIn(0, 255)
        canvas.drawCircle(cx, cy, radius, glowPaint)
        glowPaint.shader = null
    }

    private fun haloShaderFor(radius: Float): RadialGradient {
        val cached = haloShader
        if (cached != null && abs(haloRadius - radius) < 1.5f) return cached
        val shader = RadialGradient(
            0f, 0f, radius,
            intArrayOf(
                Color.argb(190, 255, 255, 255),
                Color.argb(70, 210, 220, 255),
                Color.argb(0, 160, 180, 255)
            ),
            floatArrayOf(0f, 0.55f, 1f),
            Shader.TileMode.CLAMP
        )
        haloShader = shader
        haloRadius = radius
        return shader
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
        queue: List<LyraQueueItem>,
        media: LyraMedia,
        alpha: Float,
        inset: Inset,
        g: LyraGeometry
    ) {
        val pad = g.dp(16f)

        // Header: accent pill + label, matching the M3 "label small" treatment.
        val pillW = g.dp(3f)
        val headerY = inset.top + g.dp(18f)
        shapePaint.color = withAlpha(media.accent, 0.9f * alpha)
        tmpRect.set(inset.left + pad, headerY - g.dp(7f), inset.left + pad + pillW, headerY + g.dp(1f))
        canvas.drawRoundRect(tmpRect, pillW / 2f, pillW / 2f, shapePaint)

        secondary.textSize = g.dp(9.5f)
        secondary.color = withAlpha(Color.WHITE, 0.45f * alpha)
        canvas.drawText("A CONTINUACIÓN", inset.left + pad + g.dp(9f), headerY, secondary)

        var y = inset.top + g.dp(40f)
        val rowH = g.dp(30f)
        if (queue.isEmpty()) {
            primary.textSize = g.dp(12f)
            primary.color = withAlpha(Color.WHITE, 0.5f * alpha)
            canvas.drawText("La cola está vacía", inset.left + pad, y + g.dp(12f), primary)
            return
        }

        val maxRows = max(1, ((inset.bottom - y - g.dp(8f)) / rowH).toInt()).coerceAtMost(8)
        for (i in 0 until min(queue.size, maxRows)) {
            val rowTop = y
            // Highlight the row that is about to play.
            if (i == 0) {
                shapePaint.color = withAlpha(media.accent, 0.13f * alpha * bloom)
                tmpRect.set(
                    inset.left + pad - g.dp(6f),
                    rowTop - g.dp(2f),
                    inset.right - pad + g.dp(6f),
                    rowTop + rowH - g.dp(4f)
                )
                canvas.drawRoundRect(tmpRect, g.dp(9f), g.dp(9f), shapePaint)
            }

            // Real cover tile: the queue is visual, not a numbered list.
            val tile = g.dp(22f)
            val tileLeft = inset.left + pad
            val tileTop = rowTop + (rowH - tile) / 2f - g.dp(2f)
            drawArtwork(canvas, queue[i].artwork, tileLeft, tileTop, tile, tile, g.dp(5f), alpha, media.accent)
            primary.textSize = g.dp(11.5f)
            primary.color = withAlpha(Color.WHITE, if (i == 0) 0.96f else 0.82f * alpha)
            drawEllipsized(
                canvas, queue[i].title,
                tileLeft + tile + g.dp(9f), tileTop + g.dp(9f),
                inset.right - pad - (tileLeft + tile + g.dp(9f)), primary
            )
            secondary.textSize = g.dp(9f)
            secondary.color = withAlpha(Color.WHITE, 0.52f * alpha)
            drawEllipsized(
                canvas, queue[i].artist,
                tileLeft + tile + g.dp(9f), tileTop + tile - g.dp(1f),
                inset.right - pad - (tileLeft + tile + g.dp(9f)), secondary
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

    /** 18-bar waveform used inside the expanded card. */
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
        val tint = if (visualizerColorOverride != 0) visualizerColorOverride else accent
        val bars = 18
        val span = right - left
        val barW = span / (bars * 1.9f)
        val gap = (span - bars * barW) / (bars - 1).coerceAtLeast(1)
        shapePaint.color = withAlpha(tint, 0.9f * alpha)

        fun levelAt(i: Int): Float {
            val src = if (levels.isEmpty()) 0.25f
            else levels[(i * levels.size / bars).coerceIn(0, levels.size - 1)]
            return (src * visualizerIntensity.coerceIn(0.4f, 1.8f)).coerceIn(0.08f, 1f)
        }

        when (visualizerStyle) {
            "wave" -> {
                // A single continuous stroke that follows the levels, iOS "Waves" style.
                strokePaint.color = withAlpha(tint, 0.92f * alpha)
                strokePaint.strokeWidth = max(1.4f, barW * 1.1f)
                strokePaint.strokeCap = Paint.Cap.ROUND
                strokePaint.strokeJoin = Paint.Join.ROUND
                tmpPath.reset()
                for (i in 0 until bars) {
                    val x = left + i * (barW + gap) + barW / 2f
                    val y = top + height / 2f - (levelAt(i) - 0.5f) * height * 0.86f
                    if (i == 0) tmpPath.moveTo(x, y) else tmpPath.lineTo(x, y)
                }
                canvas.drawPath(tmpPath, strokePaint)
            }
            "dots" -> {
                // Particles: one dot per band, radius follows the level.
                val cxStep = span / (bars - 1).coerceAtLeast(1)
                for (i in 0 until bars) {
                    val level = levelAt(i)
                    val r = barW * (0.35f + level * 0.85f)
                    val x = left + i * cxStep
                    val y = top + height / 2f - (level - 0.5f) * height * 0.5f
                    shapePaint.color = withAlpha(tint, (0.35f + level * 0.55f) * alpha)
                    canvas.drawCircle(x, y, r, shapePaint)
                }
            }
            "pulse" -> {
                val env = (0.55f + pulse * 0.45f) * (1f + pulse * 0.18f)
                for (i in 0 until bars) {
                    val level = levelAt(i)
                    val h = height * (0.16f + level * 0.84f) * env
                    val x = left + i * (barW + gap)
                    tmpRect.set(x, top + (height - h) / 2f, x + barW, top + (height + h) / 2f)
                    canvas.drawRoundRect(tmpRect, barW / 2f, barW / 2f, shapePaint)
                }
            }
            "mirror" -> {
                // Symmetric bars that grow from a thin centerline.
                for (i in 0 until bars) {
                    val h = height * (0.12f + levelAt(i) * 0.42f)
                    val x = left + i * (barW + gap)
                    tmpRect.set(x, top + height / 2f - h, x + barW, top + height / 2f + h)
                    canvas.drawRoundRect(tmpRect, barW / 2f, barW / 2f, shapePaint)
                }
            }
            "ribbon" -> {
                // Soft ribbon made from connected samples with a subtle vertical drift.
                strokePaint.color = withAlpha(tint, 0.94f * alpha)
                strokePaint.strokeWidth = max(1.8f, barW * 1.7f)
                strokePaint.strokeCap = Paint.Cap.ROUND
                strokePaint.strokeJoin = Paint.Join.ROUND
                tmpPath.reset()
                for (i in 0 until bars) {
                    val x = left + i * (barW + gap) + barW / 2f
                    val y = top + height / 2f - (levelAt(i) - 0.5f) * height * 0.92f
                    if (i == 0) tmpPath.moveTo(x, y) else tmpPath.quadTo(x - gap * 0.35f, y, x, y)
                }
                canvas.drawPath(tmpPath, strokePaint)
            }
            "aurora" -> {
                strokePaint.color = withAlpha(tint, 0.92f * alpha)
                strokePaint.strokeWidth = max(2f, barW * 1.5f)
                strokePaint.strokeCap = Paint.Cap.ROUND
                tmpPath.reset()
                for (i in 0 until bars) {
                    val x = left + i * (barW + gap) + barW / 2f
                    val wave = kotlin.math.sin(i * 0.72f + pulse * 2.2f)
                    val y = top + height / 2f - wave * height * (0.18f + levelAt(i) * 0.30f)
                    if (i == 0) tmpPath.moveTo(x, y) else tmpPath.quadTo(x - gap * 0.25f, y, x, y)
                }
                canvas.drawPath(tmpPath, strokePaint)
            }
            "spark" -> {
                for (i in 0 until bars) {
                    val level = levelAt(i)
                    val x = left + i * (barW + gap) + barW / 2f
                    val y = top + height / 2f + kotlin.math.sin(i * 1.7f + pulse * 3f) * height * 0.34f
                    shapePaint.color = withAlpha(tint, (0.35f + level * 0.65f) * alpha)
                    canvas.drawCircle(x, y, max(1.2f, barW * (0.45f + level)), shapePaint)
                }
            }
            "orbit" -> {
                val cx = (left + right) / 2f
                val cy = top + height / 2f
                for (i in 0 until bars) {
                    val angle = (Math.PI * 2.0 * i / bars).toFloat()
                    val radius = height * (0.16f + levelAt(i) * 0.28f)
                    shapePaint.color = withAlpha(tint, (0.38f + levelAt(i) * 0.58f) * alpha)
                    canvas.drawCircle(cx + kotlin.math.cos(angle) * radius, cy + kotlin.math.sin(angle) * radius, max(1.2f, barW * 0.65f), shapePaint)
                }
            }
            else -> {
                // Spectrum: the classic per-band bars.
                for (i in 0 until bars) {
                    val level = levelAt(i)
                    val h = height * (0.18f + level * 0.82f) * (1f + pulse * 0.12f)
                    val x = left + i * (barW + gap)
                    tmpRect.set(x, top + (height - h) / 2f, x + barW, top + (height + h) / 2f)
                    canvas.drawRoundRect(tmpRect, barW / 2f, barW / 2f, shapePaint)
                }
            }
        }
    }

    /**
     * Compact 4-bar "now playing" indicator for the top-right of the card.
     * When paused it collapses to four flat dashes, which is the iOS behaviour.
     */
    private fun drawMiniWave(
        canvas: Canvas,
        levels: FloatArray,
        left: Float,
        top: Float,
        width: Float,
        height: Float,
        accent: Int,
        pulse: Float,
        alpha: Float,
        playing: Boolean
    ) {
        val bars = 4
        val barW = width / (bars * 2.4f)
        val gap = (width - bars * barW) / (bars - 1).coerceAtLeast(1)
        shapePaint.color = withAlpha(Color.WHITE, 0.82f * alpha)
        for (i in 0 until bars) {
            val level = if (levels.isEmpty()) 0.3f
            else levels[(i * levels.size / bars).coerceIn(0, levels.size - 1)]
            val h = if (playing) {
                height * (0.22f + level.coerceIn(0.1f, 1f) * 0.78f) * (1f + pulse * 0.1f)
            } else {
                height * 0.16f
            }
            val x = left + i * (barW + gap)
            if (visualizerStyle == "dots") {
                // Particles style: the mini indicator becomes four floating beads.
                canvas.drawCircle(x + barW / 2f, top + height / 2f, barW * 0.72f, shapePaint)
            } else {
                tmpRect.set(x, top + (height - h) / 2f, x + barW, top + (height + h) / 2f)
                canvas.drawRoundRect(tmpRect, barW / 2f, barW / 2f, shapePaint)
            }
        }
    }

    /**
     * The play/pause control: the only filled element in the transport row.
     * A translucent glass disc with a hairline rim and an accent-tinted core.
     */
    private fun drawPlayPauseButton(
        canvas: Canvas,
        cx: Float,
        cy: Float,
        r: Float,
        playing: Boolean,
        alpha: Float,
        accent: Int,
        g: LyraGeometry
    ) {
        // Solid liquid disc: opaque white fill with a soft accent rim, not a muddy glass blob.
        shapePaint.color = withAlpha(Color.WHITE, 0.94f * alpha)
        canvas.drawCircle(cx, cy, r, shapePaint)
        strokePaint.strokeWidth = g.dp(1.4f)
        strokePaint.color = withAlpha(accent, 0.55f * alpha * bloom.coerceAtLeast(0.4f))
        canvas.drawCircle(cx, cy, r, strokePaint)

        val size = r * 0.48f
        shapePaint.color = withAlpha(0xFF111111.toInt(), 0.92f * alpha)
        if (playing) {
            val barW = size * 0.36f
            val gap = size * 0.34f
            tmpRect.set(cx - gap / 2f - barW, cy - size, cx - gap / 2f, cy + size)
            canvas.drawRoundRect(tmpRect, barW * 0.34f, barW * 0.34f, shapePaint)
            tmpRect.set(cx + gap / 2f, cy - size, cx + gap / 2f + barW, cy + size)
            canvas.drawRoundRect(tmpRect, barW * 0.34f, barW * 0.34f, shapePaint)
        } else {
            tmpPath.reset()
            tmpPath.moveTo(cx - size * 0.52f, cy - size)
            tmpPath.lineTo(cx + size * 0.98f, cy)
            tmpPath.lineTo(cx - size * 0.52f, cy + size)
            tmpPath.close()
            canvas.drawPath(tmpPath, shapePaint)
        }
    }

    /**
     * iOS-style skip control: a circular arrow with the number of seconds in the
     * middle. [forward] flips the arc and the arrowhead.
     */
    private fun drawSkip(
        canvas: Canvas,
        cx: Float,
        cy: Float,
        r: Float,
        forward: Boolean,
        alpha: Float,
        g: LyraGeometry
    ) {
        val color = withAlpha(Color.WHITE, 0.86f * alpha)
        arcPaint.strokeWidth = g.dp(1.5f)
        arcPaint.strokeCap = Paint.Cap.ROUND
        arcPaint.color = color
        tmpRect.set(cx - r, cy - r, cx + r, cy + r)

        // Leave a gap at the top for the arrowhead.
        if (forward) {
            canvas.drawArc(tmpRect, -60f, 300f, false, arcPaint)
        } else {
            canvas.drawArc(tmpRect, 120f, 300f, false, arcPaint)
        }

        // Arrowhead at the end of the arc.
        val headSize = r * 0.46f
        tmpPath.reset()
        if (forward) {
            val hx = cx + r * cos(Math.toRadians(-60.0)).toFloat()
            val hy = cy + r * sin(Math.toRadians(-60.0)).toFloat()
            tmpPath.moveTo(hx - headSize, hy - headSize * 0.1f)
            tmpPath.lineTo(hx + headSize * 0.5f, hy - headSize * 0.9f)
            tmpPath.lineTo(hx + headSize * 0.5f, hy + headSize * 0.7f)
        } else {
            val hx = cx + r * cos(Math.toRadians(120.0)).toFloat()
            val hy = cy + r * sin(Math.toRadians(120.0)).toFloat()
            tmpPath.moveTo(hx + headSize, hy - headSize * 0.1f)
            tmpPath.lineTo(hx - headSize * 0.5f, hy - headSize * 0.9f)
            tmpPath.lineTo(hx - headSize * 0.5f, hy + headSize * 0.7f)
        }
        tmpPath.close()
        canvas.drawPath(tmpPath, shapePaint.apply { this.color = color })

        // "15" in the middle.
        monoPaint.textSize = r * 0.86f
        monoPaint.color = color
        monoPaint.textAlign = Paint.Align.CENTER
        canvas.drawText("15", cx, cy + r * 0.32f, monoPaint)
        monoPaint.textAlign = Paint.Align.LEFT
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
        shapePaint.color = withAlpha(Color.WHITE, 0.88f * alpha)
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
        shapePaint.color = withAlpha(Color.WHITE, 0.88f * alpha)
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

    private const val ORB_DOTS = 10
    private const val TWO_PI = 6.2831855f
}
