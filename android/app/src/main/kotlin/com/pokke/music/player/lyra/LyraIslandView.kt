package com.pokke.music.player.lyra

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.os.Build
import android.view.Choreographer
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/** Everything the island needs to know about the current track. */
data class LyraMedia(
    val title: String = "",
    val artist: String = "",
    val artwork: Bitmap? = null,
    val isPlaying: Boolean = false,
    val positionMs: Long = 0L,
    val durationMs: Long = 0L,
    val accent: Int = 0xFF7C5CFF.toInt(),
    val accentSecondary: Int = 0xFF38E1C4.toInt(),
    val showSongTimer: Boolean = false,
    val lyricText: String = "",
    val lyricProgress: Float = 0f
)

data class LyraQueueItem(
    val title: String,
    val artist: String,
    val artwork: Bitmap? = null
)

data class LyraTimerInfo(
    val remainingMs: Long = 0L,
    val totalMs: Long = 0L,
    val label: String = "Timer"
)

data class LyraNotificationInfo(
    val appLabel: String = "",
    val title: String = "",
    val text: String = "",
    val icon: Bitmap? = null
)

/**
 * The assistant's lifecycle, mirroring how Siri animates inside the Dynamic Island.
 * The particle orb in [LyraPainters] changes arrangement for each phase.
 */
enum class LyraAssistantPhase {
    /** Orb collapsed, waiting for a trigger. */
    IDLE,
    /** Microphone open; orb breathes with the input level. */
    LISTENING,
    /** Request sent upstream; orb spins. */
    THINKING,
    /** Reply being spoken; orb pulses. */
    SPEAKING,
    /** Reply on screen; orb settles. */
    ANSWER
}

data class LyraAssistantInfo(
    val listening: Boolean = false,
    val transcript: String = "",
    val reply: String = "",
    val phase: LyraAssistantPhase = LyraAssistantPhase.IDLE,
    /** Normalised mic amplitude 0..1 while listening. */
    val level: Float = 0f,
    /** Optional override for the status label. */
    val statusLabel: String = ""
) {
    /**
     * Resolves the phase, tolerating callers that only set the legacy [listening]
     * flag: if no explicit phase was supplied we infer one.
     */
    fun resolvedPhase(): LyraAssistantPhase = when {
        phase != LyraAssistantPhase.IDLE -> phase
        listening -> LyraAssistantPhase.LISTENING
        reply.isNotBlank() -> LyraAssistantPhase.ANSWER
        else -> LyraAssistantPhase.IDLE
    }

    /** The short label shown next to the orb, Siri-style. */
    fun resolvedLabel(): String {
        if (statusLabel.isNotBlank()) return statusLabel
        return when (resolvedPhase()) {
            LyraAssistantPhase.IDLE -> "Lyra"
            LyraAssistantPhase.LISTENING -> "Escuchando…"
            LyraAssistantPhase.THINKING -> "Buscando…"
            LyraAssistantPhase.SPEAKING -> "Hablando…"
            LyraAssistantPhase.ANSWER -> "Lyra"
        }
    }
}

interface LyraIslandListener {
    fun onToggle(expanded: Boolean)
    fun onPlayPause()
    fun onNext()
    fun onPrevious()
    fun onSeek(fraction: Float)
    fun onSwipeUp()
    fun onSwipeDown()
    fun onLongPress()
    fun onAssistantTap()
    fun onSongTimerTap()
    fun onSystemTimerTap()
    fun onStateChanged(state: LyraState)
    fun onHaptic(kind: Int)
}

/**
 * The island itself.
 *
 * One view, one Canvas, one Choreographer callback. Every geometric property is a
 * [LyraSpring] so any change of target — including one that arrives mid-flight —
 * is absorbed without a visual reset. When every spring is at rest the callback
 * unregisters itself, so an idle island costs literally zero frames.
 */
class LyraIslandView(
    context: Context,
    var geometry: LyraGeometry,
    val controller: LyraIslandController
) : View(context) {

    // ---------------------------------------------------------------- data

    var media: LyraMedia = LyraMedia()
        set(value) { field = value; invalidateIfIdle() }

    var timer: LyraTimerInfo = LyraTimerInfo()
        set(value) { field = value; invalidateIfIdle() }

    var notification: LyraNotificationInfo = LyraNotificationInfo()
        set(value) { field = value; invalidateIfIdle() }

    var assistant: LyraAssistantInfo = LyraAssistantInfo()
        set(value) { field = value; invalidateIfIdle() }

    var toastTitle: String = ""
    var toastText: String = ""
    var toastIcon: Bitmap? = null

    var queue: List<LyraQueueItem> = emptyList()
        set(value) { field = value; invalidateIfIdle() }

    /** Called from the Visualizer thread; copies into the render array. */
    fun setLevels(levels: FloatArray) {
        if (visualizerLevels.size != levels.size) {
            visualizerLevels = FloatArray(levels.size)
        }
        System.arraycopy(levels, 0, visualizerLevels, 0, levels.size)
        invalidateIfIdle()
    }

    var listener: LyraIslandListener? = null

    var glassEnabled: Boolean = true
    var hapticsEnabled: Boolean = true
    var visualizerLevels: FloatArray = FloatArray(VISUALIZER_BARS)

    /**
     * 0..1 strength of every glass treatment (sheen, inner highlight, accent bloom). Comes straight
     * from the `glass_intensity` slider so the setting is visible instead of decorative.
     */
    var glassIntensity: Float = 1f
        set(value) {
            field = value.coerceIn(0.15f, 1f)
            LyraPainters.glassIntensity = field
            invalidate()
        }

    /** `aurora` / `plain` / `noir` — tints the ambient bloom behind the card. */
    var backgroundPreset: String = "aurora"
        set(value) {
            field = value
            LyraPainters.backgroundPreset = value
            invalidate()
        }

    /** Mirrors the system animator scale *or* the user's own "reducir movimiento" switch. */
    var reduceMotion: Boolean = false
        set(value) {
            if (field == value) return
            field = value
            applyMotionProfile()
        }

    // ------------------------------------------------------------- springs

    private var motion = LyraMotionProfile(LyraMotion.spatialForProfile("expressive", reduceMotion), reduceMotion)

    /**
     * Mirrors the `spring_profile` preference. Changing it re-tunes every spring in place, so the
     * user sees the new feel on the very next interaction without restarting the overlay.
     */
    var springProfile: String = "expressive"
        set(value) {
            if (field == value) return
            field = value
            applyMotionProfile()
        }

    private fun applyMotionProfile() {
        motion = LyraMotionProfile(LyraMotion.spatialForProfile(springProfile, reduceMotion), reduceMotion)
        sPress.setSpec(motion.press)
        sDragX.setSpec(motion.gesture)
        sDragY.setSpec(motion.gesture)
        sPulse.setSpec(motion.release)
        sGlow.setSpec(motion.fade)
        sContent.setSpec(motion.contentIn)
        sBubbleCx.setSpec(motion.bubble)
        sBubbleTop.setSpec(motion.bubble)
        sBubbleSize.setSpec(motion.bubble)
        sDetach.setSpec(if (reduceMotion) LyraSpringSpec.Reduced else LyraSpringSpec(0.42f, 0.62f))
        sAura.setSpec(if (reduceMotion) LyraSpringSpec.Reduced else LyraSpringSpec(0.38f, 0.9f))
        invalidate()
    }

    private val sCx = LyraSpring(0f, LyraSpringSpec.Natural)
    private val sTop = LyraSpring(0f, LyraSpringSpec.Natural)
    private val sWidth = LyraSpring(0f, LyraSpringSpec.Natural)
    private val sHeight = LyraSpring(0f, LyraSpringSpec.Natural)
    private val sRadius = LyraSpring(0f, LyraSpringSpec.Natural)
    private val sContent = LyraSpring(0f, LyraSpringSpec.Snappy)
    private val sPress = LyraSpring(0f, motion.press)
    private val sDragX = LyraSpring(0f, motion.gesture)
    private val sDragY = LyraSpring(0f, motion.gesture)
    private val sBubbleCx = LyraSpring(0f, LyraSpringSpec.Snappy)
    private val sBubbleTop = LyraSpring(0f, LyraSpringSpec.Snappy)
    private val sBubbleSize = LyraSpring(0f, LyraSpringSpec.Snappy)
    private val sPulse = LyraSpring(0f, LyraSpringSpec(0.30f, 0.55f))
    private val sGlow = LyraSpring(0f, LyraSpringSpec.Soft)

    /** 0 = bubble fully fused to the island, 1 = fully detached. Drives the liquid neck. */
    private val sDetach = LyraSpring(0f, LyraSpringSpec(0.42f, 0.62f))

    /** 0..1 aura intensity for the Siri-style assistant glow. */
    private val sAura = LyraSpring(0f, LyraSpringSpec(0.38f, 0.9f))

    private val springs = arrayOf(
        sCx, sTop, sWidth, sHeight, sRadius, sContent, sPress,
        sDragX, sDragY, sBubbleCx, sBubbleTop, sBubbleSize, sPulse, sGlow,
        sDetach, sAura
    )

    // -------------------------------------------------------------- paints

    private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xFF000000.toInt() }
    private val rimPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        color = 0x18FFFFFF
    }
    private val sheenPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    // The island remains true black in compact mode. Expanded mode adds a restrained
    // translucent glass fade only at the bottom, instead of tinting the whole card.
    private val liquidGlassPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val liquidGlassMatrix = Matrix()
    private val liquidGlassShader = LinearGradient(
        0f, 0f, 0f, 1f,
        intArrayOf(0x00FFFFFF, 0x0ECCD8E8, 0x20A9B8C9, 0x14FFFFFF),
        floatArrayOf(0f, 0.34f, 0.78f, 1f),
        Shader.TileMode.CLAMP
    ).also { liquidGlassPaint.shader = it }
    private val liquidGlassEdgePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 1f
        color = 0x22FFFFFF
    }
    private val shadowPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val glowPaint = Paint(Paint.ANTI_ALIAS_FLAG)

    private val islandPath = Path()
    private val bubblePath = Path()
    private val bridgePath = Path()
    private val auraPath = Path()
    private val tmpRect = RectF()
    private val auraPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val ripplePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val dropletPaint = Paint(Paint.ANTI_ALIAS_FLAG)

    /**
     * Horizontal offset of this window inside the screen, in px.
     *
     * The overlay window is deliberately kept no wider than the island footprint: a
     * MATCH_PARENT window would swallow every tap on the status bar next to the pill, because
     * `WindowManager.LayoutParams.setTouchableRegion` is a @hide API and cannot be used. So the
     * window slides with the island and every screen-space coordinate is shifted into window
     * space here.
     */
    var originX: Float = 0f
        set(value) { if (field != value) { field = value; invalidate() } }
    var originY: Float = 0f
        set(value) { if (field != value) { field = value; invalidate() } }

    // ------------------------------------------------------------ gesture

    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private var velocityTracker: VelocityTracker? = null
    private var downX = 0f
    private var downY = 0f
    private var lastX = 0f
    private var lastY = 0f
    private var downAt = 0L
    private var dragging = false
    private var draggingScrubber = false
    private var longPressFired = false
    private var lastTapAt = 0L
    private val longPressRunnable = Runnable {
        if (!dragging) {
            longPressFired = true
            haptic(HAPTIC_HEAVY)
            listener?.onLongPress()
        }
    }

    // ---------------------------------------------------------- animation

    private var frameScheduled = false
    private var lastFrameNanos = 0L
    private var lastPulseAt = 0L
    private var attached = false

    private val frameCallback = object : Choreographer.FrameCallback {
        override fun doFrame(frameTimeNanos: Long) {
            frameScheduled = false
            val dt = if (lastFrameNanos == 0L) 1f / 60f
            else ((frameTimeNanos - lastFrameNanos) / 1_000_000_000.0).toFloat().coerceIn(0f, LyraSpring.MAX_STEP)
            lastFrameNanos = frameTimeNanos

            var active = false
            for (s in springs) {
                if (s.step(dt)) active = true
            }
            drivePulse()

            invalidate()
            if (active || media.isPlaying) scheduleFrame() else lastFrameNanos = 0L
        }
    }

    // ------------------------------------------------------------ lifecycle

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        attached = true
        snapToCurrentState()
        scheduleFrame()
    }

    override fun onDetachedFromWindow() {
        attached = false
        Choreographer.getInstance().removeFrameCallback(frameCallback)
        frameScheduled = false
        super.onDetachedFromWindow()
    }

    private fun scheduleFrame() {
        if (frameScheduled || !attached) return
        frameScheduled = true
        Choreographer.getInstance().postFrameCallback(frameCallback)
    }

    private fun invalidateIfIdle() {
        if (attached) {
            invalidate()
            scheduleFrame()
        }
    }

    /** Jump straight to the current target with no animation. Used on first attach. */
    fun snapToCurrentState() {
        val frame = targetFrame()
        sCx.snapTo(frame.centerX)
        sTop.snapTo(frame.top)
        sWidth.snapTo(frame.width)
        sHeight.snapTo(frame.height)
        sRadius.snapTo(frame.radius)
        sContent.snapTo(if (controller.state.isVisible) 1f else 0f)
        sPress.snapTo(0f)
        sDragX.snapTo(0f)
        sDragY.snapTo(0f)
        updateBubbleTargets(frame)
        sBubbleCx.snapTo(sBubbleCx.target)
        sBubbleTop.snapTo(sBubbleTop.target)
        sBubbleSize.snapTo(sBubbleSize.target)
        sGlow.snapTo(if (controller.state == LyraState.EXPANDED) 1f else 0f)
        sDetach.snapTo(if (controller.state == LyraState.SPLIT) 1f else 0f)
        sAura.snapTo(if (controller.content == LyraContent.ASSISTANT) 1f else 0f)
        invalidate()
    }

    // --------------------------------------------------------------- state

    /**
     * Applies a resolved transition. The asymmetry between expand and collapse
     * specs is what produces the liquid feel: on the way out the width leads and
     * the height trails, on the way back the height retracts first.
     */
    fun applyTransition(transition: LyraTransition) {
        val frame = targetFrame()
        val expanding = transition.kind == LyraTransitionKind.EXPAND ||
                transition.kind == LyraTransitionKind.APPEAR

        val widthSpec = if (expanding) motion.widthExpand else motion.widthCollapse
        val heightSpec = if (expanding) motion.heightExpand else motion.heightCollapse
        val radiusSpec = if (expanding) motion.widthExpand else motion.heightCollapse

        sCx.animateTo(frame.centerX, motion.position)
        sTop.animateTo(frame.top, motion.position)
        sWidth.animateTo(frame.width, widthSpec)
        sHeight.animateTo(frame.height, heightSpec)
        sRadius.animateTo(frame.radius, radiusSpec)

        val contentTarget = if (controller.state.isVisible) 1f else 0f
        sContent.animateTo(
            contentTarget,
            if (contentTarget > 0f) motion.contentIn else motion.contentOut
        )
        sGlow.animateTo(if (controller.state == LyraState.EXPANDED) 1f else 0f, motion.fade)

        updateBubbleTargets(frame)

        if (transition.changed) {
            listener?.onStateChanged(controller.state)
            if (hapticsEnabled) haptic(if (expanding) HAPTIC_LIGHT else HAPTIC_SOFT)
        }
        scheduleFrame()
    }

    private fun updateBubbleTargets(frame: LyraFrame) {
        if (controller.state == LyraState.SPLIT) {
            val size = geometry.dp(34f)
            sBubbleSize.animateTo(size, motion.bubble)
            sBubbleCx.animateTo(frame.right - size / 2f - geometry.dp(14f), motion.bubble)
            sBubbleTop.animateTo(frame.top + geometry.dp(10f), motion.bubble)
            // Detach a beat after the bubble starts growing, so the neck visibly stretches
            // and then pinches off instead of the bubble simply appearing.
            sDetach.animateTo(1f, LyraSpringSpec(0.52f, 0.55f))
        } else {
            sBubbleSize.animateTo(0f, motion.bubble)
            sBubbleCx.animateTo(frame.centerX, motion.bubble)
            sBubbleTop.animateTo(frame.top, motion.bubble)
            sDetach.animateTo(0f, LyraSpringSpec(0.34f, 0.8f))
        }
        sAura.animateTo(if (controller.content == LyraContent.ASSISTANT) 1f else 0f, motion.fade)
    }

    private fun targetFrame(): LyraFrame = when (controller.state) {
        LyraState.HIDDEN -> LyraFrame.Zero
        LyraState.IDLE -> geometry.idleFrame()
        LyraState.COMPACT -> geometry.compactFrame()
        LyraState.EXPANDED -> if (controller.content == LyraContent.QUEUE) {
            geometry.queueFrame(queue.size)
        } else geometry.expandedFrame()
        LyraState.SPLIT -> if (controller.content == LyraContent.TIMER_FULL ||
            controller.content == LyraContent.SONG_TIMER_FULL) geometry.expandedFrame() else geometry.splitFrame()
        LyraState.TOAST -> geometry.toastFrame()
    }

    /** Music-reactive pulse. Only runs while something is actually playing. */
    private fun drivePulse() {
        if (!media.isPlaying || controller.state == LyraState.HIDDEN) {
            sPulse.animateTo(0f, LyraSpringSpec(0.4f, 1f))
            return
        }
        val now = System.currentTimeMillis()
        val beatMs = 620L
        if (now - lastPulseAt > beatMs) {
            lastPulseAt = now
            sPulse.impulse(0.9f)
        }
        sPulse.animateTo(0f, LyraSpringSpec(0.42f, 0.62f))
    }

    // ---------------------------------------------------------------- draw

    override fun onDraw(canvas: Canvas) {
        val w = sWidth.value
        val h = sHeight.value
        if (w < 1f || h < 1f || sContent.value <= 0.001f) return

        val cx = sCx.value + sDragX.value
        val top = sTop.value + sDragY.value
        val left = cx - w / 2f
        val right = cx + w / 2f
        val bottom = top + h
        val radius = sRadius.value.coerceIn(0f, min(w, h) / 2f)
        val smoothing = if (h > w) geometry.expandedSmoothing else geometry.compactSmoothing

        // Everything below is authored in screen coordinates; shift it into window space.
        val origin = canvas.save()
        canvas.translate(-originX, -originY)

        // Keep the island crisp: no detached black radial haze or artwork halo.

        islandPath.reset()
        LyraShapes.roundRect(islandPath, left, top, right, bottom, radius, smoothing)

        val nowMs = System.currentTimeMillis()

        // Siri-style perimeter aura while the assistant is on screen.
        if (sAura.value > 0.01f) {
            drawAssistantAura(canvas, left, top, right, bottom, radius, smoothing, nowMs)
        }

        // Satellite bubble for the split state, joined by a liquid neck that
        // stretches, pinches off, and leaves droplets + echo ripples behind.
        val bubbleSize = sBubbleSize.value
        if (bubbleSize > 1f) {
            val bx = sBubbleCx.value + sDragX.value
            val by = sBubbleTop.value + sDragY.value
            val detach = sDetach.value.coerceIn(0f, 1f)

            // Echo ripples: two rings expanding out of the bubble, fading as they go.
            if (detach > 0.15f) {
                ripplePaint.strokeWidth = max(1f, geometry.dp(1.1f))
                for (i in 0..1) {
                    val p = (((nowMs / 1000f) * 0.55f) + i * 0.5f) % 1f
                    val rr = bubbleSize * (0.52f + p * 0.62f)
                    val a = (1f - p) * 0.24f * detach
                    ripplePaint.color = Color.argb((a * 255).toInt().coerceIn(0, 255), 255, 255, 255)
                    canvas.drawCircle(bx, by + bubbleSize / 2f, rr, ripplePaint)
                }
            }

            bubblePath.reset()
            LyraShapes.roundRect(
                bubblePath, bx - bubbleSize / 2f, by, bx + bubbleSize / 2f, by + bubbleSize,
                bubbleSize / 2f, 0f
            )

            // The neck thins as the bubble pulls away, then disappears entirely.
            val neckRadius = h * 0.22f * (1f - detach * 0.72f)
            if (neckRadius > 0.5f) {
                bridgePath.reset()
                LyraShapes.metaballBridge(
                    bridgePath,
                    right, top + h * 0.5f, neckRadius,
                    bx - bubbleSize * 0.3f, by + bubbleSize * 0.5f, bubbleSize * 0.42f,
                    maxDistance = geometry.dp(44f),
                    spread = 0.5f + detach * 0.35f
                )
                canvas.drawPath(bridgePath, fillPaint)
            }

            canvas.drawPath(bubblePath, fillPaint)

            // The bubble carries the countdown, so detaching it actually means something.
            LyraPainters.drawSatelliteBubble(
                canvas,
                bx,
                by + bubbleSize / 2f,
                bubbleSize / 2f,
                timer.remainingMs,
                timer.totalMs,
                0xFFFFA64D.toInt(),
                detach * sContent.value,
                geometry
            )

            // Droplets: tiny beads that travel along the neck during pinch-off.
            val dropletEnergy = sin(detach * Math.PI.toFloat()).coerceIn(0f, 1f)
            if (dropletEnergy > 0.05f) {
                val sx = right - geometry.dp(3f)
                val sy = top + h * 0.5f
                val ex = bx - bubbleSize * 0.35f
                val ey = by + bubbleSize * 0.5f
                for (i in 0 until 3) {
                    val p = (((nowMs / 1000f) * 1.5f) + i / 3f) % 1f
                    val x = sx + (ex - sx) * p
                    val y = sy + (ey - sy) * p
                    val r = geometry.dp(1.6f) * (1f - p * 0.55f)
                    val a = sin(p * Math.PI.toFloat()) * 0.8f * dropletEnergy
                    dropletPaint.color = Color.argb((a * 255).toInt().coerceIn(0, 255), 255, 255, 255)
                    canvas.drawCircle(x, y, r, dropletPaint)
                }
            }
        }

        canvas.drawPath(islandPath, fillPaint)

        // Liquid Glass fade: black remains dominant above; the lower surface picks up
        // a soft cool translucent reflection. This is deliberately clipped to the
        // island silhouette, so no rectangular blur halo can leak onto the status bar.
        val expandedGlass = glassEnabled && (controller.state == LyraState.EXPANDED || controller.state == LyraState.SPLIT)
        if (expandedGlass) {
            liquidGlassMatrix.reset()
            liquidGlassMatrix.setScale(max(1f, w), max(1f, h * 0.58f))
            liquidGlassMatrix.postTranslate(left, top + h * 0.42f)
            liquidGlassShader.setLocalMatrix(liquidGlassMatrix)
            liquidGlassPaint.alpha = (255f * glassIntensity).toInt().coerceIn(0, 255)
            canvas.drawPath(islandPath, liquidGlassPaint)
            // Hairline at the transition point gives the fade a glass edge without
            // creating a bright horizontal divider.
            liquidGlassEdgePaint.alpha = (24f * glassIntensity).toInt().coerceIn(0, 24)
            canvas.drawLine(left + radius * 0.8f, top + h * 0.57f,
                right - radius * 0.8f, top + h * 0.57f, liquidGlassEdgePaint)
        }

        if (glassEnabled) {
            // Top sheen: a vertical gradient that reads as a glass edge. Its strength is the
            // `glass_intensity` setting, so the slider has a visible effect on the card.
            sheenPaint.alpha = (255 * glassIntensity).toInt().coerceIn(0, 255)
            rimPaint.strokeWidth = max(1f, geometry.dp(0.7f))
            canvas.drawPath(islandPath, rimPaint)
        }

        // Content, clipped to the shape so nothing leaks outside during the morph.
        val save = canvas.save()
        canvas.clipPath(islandPath)
        val contentAlpha = sContent.value.coerceIn(0f, 1f)
        if (geometry.screen.isPortrait) {
            val inset = LyraPainters.Inset(left, top, right, bottom)
            LyraPainters.draw(
                canvas = canvas, state = controller.state, content = controller.content,
                media = media, timer = timer, notification = notification, assistant = assistant,
                toastTitle = toastTitle, toastText = toastText, toastIcon = toastIcon, queue = queue,
                levels = visualizerLevels, pulse = sPulse.value, alpha = contentAlpha,
                inset = inset, geometry = geometry, density = geometry.density, timeMs = nowMs
            )
        } else {
            // Rotate the content into the tall left-edge island while keeping the island silhouette vertical.
            val centerX = (left + right) / 2f
            val centerY = (top + bottom) / 2f
            val localLeft = centerX - h / 2f
            val localTop = centerY - w / 2f
            val localInset = LyraPainters.Inset(localLeft, localTop, localLeft + h, localTop + w)
            val contentSave = canvas.save()
            canvas.rotate(90f, centerX, centerY)
            val localClip = Path().apply {
                LyraShapes.roundRect(this, localInset.left, localInset.top, localInset.right, localInset.bottom,
                    min(localInset.width, localInset.height) / 2f, geometry.expandedSmoothing)
            }
            canvas.clipPath(localClip)
            LyraPainters.draw(
                canvas = canvas, state = controller.state, content = controller.content,
                media = media, timer = timer, notification = notification, assistant = assistant,
                toastTitle = toastTitle, toastText = toastText, toastIcon = toastIcon, queue = queue,
                levels = visualizerLevels, pulse = sPulse.value, alpha = contentAlpha,
                inset = localInset, geometry = geometry, density = geometry.density, timeMs = nowMs
            )
            canvas.restoreToCount(contentSave)
        }
        canvas.restoreToCount(save)

        // Press feedback: a subtle white veil, never a scale jump.
        if (sPress.value > 0.01f) {
            val veil = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.WHITE
                alpha = (sPress.value * 26f).toInt().coerceIn(0, 40)
            }
            canvas.drawPath(islandPath, veil)
        }

        canvas.restoreToCount(origin)
    }

    /**
     * Siri-style aura: a stack of concentric hairline strokes hugging the island
     * silhouette. Four layers with falling alpha read as a soft bloom without the
     * cost of a real blur, and it breathes with the assistant phase.
     */
    private fun drawAssistantAura(
        canvas: Canvas,
        l: Float,
        t: Float,
        r: Float,
        b: Float,
        radius: Float,
        smoothing: Float,
        nowMs: Long
    ) {
        val phase = assistant.resolvedPhase()
        val seconds = nowMs / 1000f
        val speed = when (phase) {
            LyraAssistantPhase.LISTENING -> 2.6f
            LyraAssistantPhase.THINKING -> 3.4f
            LyraAssistantPhase.SPEAKING -> 4.0f
            else -> 1.4f
        }
        val breathe = 0.78f + 0.22f * sin(seconds * speed)
        val base = sAura.value.coerceIn(0f, 1f) * breathe

        // Tint shifts with the phase: cool white while listening, violet while thinking.
        val (cr, cg, cb) = when (phase) {
            LyraAssistantPhase.THINKING -> Triple(168, 150, 255)
            LyraAssistantPhase.LISTENING -> Triple(196, 214, 255)
            LyraAssistantPhase.SPEAKING -> Triple(160, 236, 224)
            else -> Triple(214, 220, 240)
        }

        for (layer in 4 downTo 1) {
            val spread = geometry.dp(1.6f) * layer
            auraPath.reset()
            LyraShapes.roundRect(
                auraPath,
                l - spread, t - spread, r + spread, b + spread,
                radius + spread, smoothing
            )
            auraPaint.strokeWidth = geometry.dp(1.3f) * layer
            val a = base * (0.15f / layer)
            auraPaint.color = Color.argb((a * 255).toInt().coerceIn(0, 255), cr, cg, cb)
            canvas.drawPath(auraPath, auraPaint)
        }
    }

    private fun drawShadow(canvas: Canvas, l: Float, t: Float, r: Float, b: Float, radius: Float) {        val spread = geometry.dp(22f)
        val cy = (t + b) / 2f
        shadowPaint.shader = RadialGradient(
            (l + r) / 2f, cy,
            max((r - l) / 2f + spread, (b - t) / 2f + spread),
            intArrayOf(0x66000000, 0x33000000, 0x00000000),
            floatArrayOf(0.55f, 0.78f, 1f),
            Shader.TileMode.CLAMP
        )
        canvas.drawCircle((l + r) / 2f, cy, max((r - l) / 2f + spread, (b - t) / 2f + spread), shadowPaint)
        shadowPaint.shader = null
    }

    private fun drawGlow(canvas: Canvas, l: Float, t: Float, r: Float, b: Float, radius: Float) {
        // Contained liquid glow: stays mostly *inside* the island instead of a halo outside.
        val accent = media.accent
        val intensity = (sGlow.value * glassIntensity * 0.28f).coerceIn(0f, 1f)
        if (intensity < 0.01f) return
        val c = Color.argb((intensity * 255).toInt(), Color.red(accent), Color.green(accent), Color.blue(accent))
        val mid = Color.argb((intensity * 0.35f * 255).toInt(), Color.red(accent), Color.green(accent), Color.blue(accent))
        val transparent = Color.argb(0, Color.red(accent), Color.green(accent), Color.blue(accent))
        val cx = (l + r) / 2f
        val cy = (t + b) / 2f
        val baseR = max((r - l) / 2f, (b - t) / 2f)
        // Very small bleed past the edge so it still reads as light, not a free-floating blob.
        val spread = geometry.dp(6f)
        glowPaint.shader = RadialGradient(
            cx, cy,
            baseR + spread,
            intArrayOf(c, mid, transparent),
            floatArrayOf(0.35f, 0.78f, 1f),
            Shader.TileMode.CLAMP
        )
        // Clip to a slightly inflated island so the gradient never paints free outside.
        val save = canvas.save()
        islandPath.reset()
        LyraShapes.roundRect(islandPath, l - spread * 0.4f, t - spread * 0.4f, r + spread * 0.4f, b + spread * 0.4f, radius + spread * 0.2f, 0.6f)
        canvas.clipPath(islandPath)
        canvas.drawCircle(cx, cy, baseR + spread, glowPaint)
        canvas.restoreToCount(save)
        glowPaint.shader = null
    }

    // -------------------------------------------------------------- touch

    private fun hitSystemTimer(x: Float, y: Float): Boolean {
        return when {
            controller.state == LyraState.SPLIT && controller.content == LyraContent.SPLIT_MUSIC_TIMER -> {
                val radius = geometry.dp(20f)
                val cx = sBubbleCx.value
                val cy = sBubbleTop.value + sBubbleSize.value / 2f
                hypot(x - cx, y - cy) <= radius
            }
            controller.content == LyraContent.TIMER_MINI -> {
                if (geometry.screen.isPortrait) {
                    val cx = geometry.anchorX + geometry.compactWidth / 2f - geometry.dp(19f)
                    hypot(x - cx, y - geometry.cameraY) <= geometry.dp(14f)
                } else {
                    val rect = currentRect()
                    hypot(x - rect.centerX(), y - (rect.bottom - geometry.dp(19f))) <= geometry.dp(14f)
                }
            }
            else -> false
        }
    }

    private fun hitSongRemaining(x: Float, y: Float): Boolean {
        if (!geometry.screen.isPortrait || !media.showSongTimer || media.durationMs <= 0L || controller.state != LyraState.COMPACT) return false
        val cx = geometry.anchorX + geometry.compactWidth / 2f - geometry.dp(12f)
        val cy = geometry.cameraY
        return hypot(x - cx, y - cy) <= geometry.dp(13f)
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (!controller.isInteractive()) return false

        // Hit-testing is done in screen space, the event arrives in window space.
        if (originX != 0f || originY != 0f) event.offsetLocation(originX, originY)

        if (velocityTracker == null) velocityTracker = VelocityTracker.obtain()
        velocityTracker?.addMovement(event)

        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downX = event.x; downY = event.y
                lastX = event.x; lastY = event.y
                downAt = System.currentTimeMillis()
                dragging = false
                longPressFired = false
                draggingScrubber = hitScrubber(event.x, event.y)
                sPress.animateTo(1f, motion.press)
                postDelayed(longPressRunnable, LONG_PRESS_MS)
                return true
            }

            MotionEvent.ACTION_MOVE -> {
                val dx = event.x - downX
                val dy = event.y - downY
                if (!dragging && hypot(dx, dy) > touchSlop) {
                    dragging = true
                    removeCallbacks(longPressRunnable)
                    sPress.animateTo(0f, motion.release)
                }
                if (dragging) {
                    if (draggingScrubber) {
                        val frac = scrubberFraction(event.x)
                        listener?.onSeek(frac)
                    } else {
                        // Rubber-band the drag so it feels elastic at the edges.
                        sDragX.animateTo(lyraRubberBand(dx, width.toFloat(), 0.32f), motion.gesture)
                        sDragY.animateTo(lyraRubberBand(dy, height.toFloat(), 0.28f), motion.gesture)
                    }
                }
                lastX = event.x; lastY = event.y
                return true
            }

            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                removeCallbacks(longPressRunnable)
                if (event.actionMasked == MotionEvent.ACTION_UP && !dragging && !longPressFired &&
                    System.currentTimeMillis() - downAt < TAP_MAX_MS && hitSystemTimer(event.x, event.y)
                ) {
                    listener?.onSystemTimerTap()
                    sPress.animateTo(0f, motion.release)
                    velocityTracker?.recycle(); velocityTracker = null
                    return true
                }
                if (event.actionMasked == MotionEvent.ACTION_UP && !dragging && !longPressFired &&
                    System.currentTimeMillis() - downAt < TAP_MAX_MS && hitSongRemaining(event.x, event.y)
                ) {
                    listener?.onSongTimerTap()
                    sPress.animateTo(0f, motion.release)
                    velocityTracker?.recycle(); velocityTracker = null
                    return true
                }
                sPress.animateTo(0f, motion.release)
                velocityTracker?.computeCurrentVelocity(1000)
                val vx = velocityTracker?.xVelocity ?: 0f
                val vy = velocityTracker?.yVelocity ?: 0f
                velocityTracker?.recycle()
                velocityTracker = null

                val dx = event.x - downX
                val dy = event.y - downY
                val elapsed = System.currentTimeMillis() - downAt

                if (longPressFired) {
                    settleDrag()
                    return true
                }

                if (dragging) {
                    handleDragRelease(dx, dy, vx, vy)
                } else if (elapsed < TAP_MAX_MS) {
                    handleTap(event.x, event.y)
                }
                settleDrag()
                return true
            }
        }
        return super.onTouchEvent(event)
    }

    private fun settleDrag() {
        sDragX.animateTo(0f, motion.gesture)
        sDragY.animateTo(0f, motion.gesture)
        scheduleFrame()
    }

    private fun handleTap(x: Float, y: Float) {
        val now = System.currentTimeMillis()
        val isDouble = now - lastTapAt < DOUBLE_TAP_MS
        lastTapAt = now

        if (isDouble) {
            listener?.onAssistantTap()
            haptic(HAPTIC_MEDIUM)
            return
        }

        when (controller.state) {
            LyraState.COMPACT, LyraState.TOAST -> {
                controller.requestExpand()
                listener?.onToggle(true)
            }
            LyraState.EXPANDED, LyraState.SPLIT -> {
                if (hitTransport(x, y)) return
                if (hitScrubber(x, y)) return
                controller.requestCollapse()
                listener?.onToggle(false)
            }
            else -> Unit
        }
    }

    private fun handleDragRelease(dx: Float, dy: Float, vx: Float, vy: Float) {
        val threshold = geometry.dp(28f)
        val flick = 620f
        if (abs(dy) > abs(dx)) {
            if (dy < -threshold || vy < -flick) {
                val next = controller.nextDetent(controller.state, dy, threshold)
                if (next != controller.state) {
                    when (next) {
                        LyraState.EXPANDED -> { controller.requestExpand(); listener?.onToggle(true) }
                        LyraState.COMPACT, LyraState.IDLE -> { controller.requestCollapse(); listener?.onToggle(false) }
                        else -> Unit
                    }
                }
                listener?.onSwipeUp()
            } else if (dy > threshold || vy > flick) {
                when (controller.state) {
                    LyraState.EXPANDED -> { controller.requestCollapse(); listener?.onToggle(false) }
                    LyraState.SPLIT -> { controller.requestCollapse(); listener?.onToggle(false) }
                    LyraState.COMPACT -> listener?.onSwipeDown()
                    else -> Unit
                }
            }
        } else {
            if (dx < -threshold || vx < -flick) listener?.onNext()
            else if (dx > threshold || vx > flick) listener?.onPrevious()
        }
    }

    // ------------------------------------------------------------ hit tests

    private fun currentRect(): RectF {
        val cx = sCx.value
        val top = sTop.value
        val w = sWidth.value
        val h = sHeight.value
        return RectF(cx - w / 2f, top, cx + w / 2f, top + h)
    }

    private fun hitScrubber(x: Float, y: Float): Boolean {
        if (controller.state != LyraState.EXPANDED && controller.state != LyraState.SPLIT) return false
        val r = currentRect()
        val barTop = r.bottom - geometry.dp(54f)
        return y in barTop..(barTop + geometry.dp(26f)) &&
                x in (r.left + geometry.dp(18f))..(r.right - geometry.dp(18f))
    }

    private fun scrubberFraction(x: Float): Float {
        val r = currentRect()
        val l = r.left + geometry.dp(18f)
        val rr = r.right - geometry.dp(18f)
        return ((x - l) / (rr - l)).coerceIn(0f, 1f)
    }

    private fun hitTransport(x: Float, y: Float): Boolean {
        if (controller.state != LyraState.EXPANDED) return false
        val r = currentRect()
        // Match the painted transport row (cy = bottom - 30dp) with a generous vertical band.
        val cy = r.bottom - geometry.dp(30f)
        if (abs(y - cy) > geometry.dp(28f)) return false
        val centerX = r.centerX()
        val step = geometry.dp(44f)
        val playR = geometry.dp(28f)
        val sideR = geometry.dp(24f)
        return when {
            abs(x - centerX) < playR -> {
                listener?.onPlayPause()
                haptic(HAPTIC_MEDIUM)
                true
            }
            abs(x - (centerX - step)) < sideR -> {
                listener?.onPrevious()
                haptic(HAPTIC_LIGHT)
                true
            }
            abs(x - (centerX + step)) < sideR -> {
                listener?.onNext()
                haptic(HAPTIC_LIGHT)
                true
            }
            // 15s skip buttons drawn at ±2 * step
            abs(x - (centerX - step * 2f)) < sideR -> {
                // Seek backward ~15s via fraction approximation; service handles real seek.
                listener?.onSeek(((media.positionMs - 15_000L).coerceAtLeast(0L).toFloat() /
                    media.durationMs.coerceAtLeast(1L).toFloat()).coerceIn(0f, 1f))
                haptic(HAPTIC_SOFT)
                true
            }
            abs(x - (centerX + step * 2f)) < sideR -> {
                listener?.onSeek(((media.positionMs + 15_000L).coerceAtMost(media.durationMs).toFloat() /
                    media.durationMs.coerceAtLeast(1L).toFloat()).coerceIn(0f, 1f))
                haptic(HAPTIC_SOFT)
                true
            }
            else -> false
        }
    }

    private fun haptic(kind: Int) {
        if (!hapticsEnabled) return
        try {
            val v = getContext().getSystemService(Context.VIBRATOR_SERVICE) as? android.os.Vibrator ?: return
            if (Build.VERSION.SDK_INT >= 26) {
                val id = when (kind) {
                    HAPTIC_LIGHT -> android.os.VibrationEffect.EFFECT_TICK
                    HAPTIC_SOFT -> android.os.VibrationEffect.EFFECT_CLICK
                    HAPTIC_MEDIUM -> android.os.VibrationEffect.EFFECT_CLICK
                    HAPTIC_HEAVY -> android.os.VibrationEffect.EFFECT_HEAVY_CLICK
                    else -> android.os.VibrationEffect.EFFECT_TICK
                }
                v.vibrate(android.os.VibrationEffect.createPredefined(id))
            } else {
                @Suppress("DEPRECATION")
                v.vibrate(12L)
            }
        } catch (_: Throwable) {
        }
    }

    companion object {
        const val VISUALIZER_BARS = 24
        private const val LONG_PRESS_MS = 460L
        private const val TAP_MAX_MS = 260L
        private const val DOUBLE_TAP_MS = 300L
        const val HAPTIC_LIGHT = 0
        const val HAPTIC_SOFT = 1
        const val HAPTIC_MEDIUM = 2
        const val HAPTIC_HEAVY = 3
    }
}

/** Small helper so we do not allocate a LinearGradient per frame more than necessary. */
internal object LinearGradientFactory {
    private var cached: android.graphics.LinearGradient? = null
    private var cachedTop = Float.NaN
    private var cachedBottom = Float.NaN

    fun topSheen(top: Float, bottom: Float): android.graphics.LinearGradient {
        if (cached != null && cachedTop == top && cachedBottom == bottom) return cached!!
        val g = android.graphics.LinearGradient(
            0f, top, 0f, bottom,
            intArrayOf(0x22FFFFFF, 0x0AFFFFFF, 0x00FFFFFF, 0x0DFFFFFF),
            floatArrayOf(0f, 0.35f, 0.72f, 1f),
            Shader.TileMode.CLAMP
        )
        cached = g
        cachedTop = top
        cachedBottom = bottom
        return g
    }
}
