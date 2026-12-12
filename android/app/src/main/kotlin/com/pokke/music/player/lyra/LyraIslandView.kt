package com.pokke.music.player.lyra

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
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

/** Everything the island needs to know about the current track. */
data class LyraMedia(
    val title: String = "",
    val artist: String = "",
    val artwork: Bitmap? = null,
    val isPlaying: Boolean = false,
    val positionMs: Long = 0L,
    val durationMs: Long = 0L,
    val accent: Int = 0xFF7C5CFF.toInt(),
    val accentSecondary: Int = 0xFF38E1C4.toInt()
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

data class LyraAssistantInfo(
    val listening: Boolean = false,
    val transcript: String = "",
    val reply: String = ""
)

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
    val geometry: LyraGeometry,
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

    var queue: List<String> = emptyList()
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
    var reduceMotion: Boolean = false
    var visualizerLevels: FloatArray = FloatArray(VISUALIZER_BARS)

    // ------------------------------------------------------------- springs

    private val motion = LyraMotionProfile(LyraSpringSpec.Natural, reduceMotion)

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

    private val springs = arrayOf(
        sCx, sTop, sWidth, sHeight, sRadius, sContent, sPress,
        sDragX, sDragY, sBubbleCx, sBubbleTop, sBubbleSize, sPulse, sGlow
    )

    // -------------------------------------------------------------- paints

    private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xFF000000.toInt() }
    private val rimPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        color = 0x18FFFFFF
    }
    private val sheenPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val shadowPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val glowPaint = Paint(Paint.ANTI_ALIAS_FLAG)

    private val islandPath = Path()
    private val bubblePath = Path()
    private val bridgePath = Path()
    private val tmpRect = RectF()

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
        set(value) {
            if (field != value) {
                field = value
                invalidate()
            }
        }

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
        } else {
            sBubbleSize.animateTo(0f, motion.bubble)
            sBubbleCx.animateTo(frame.centerX, motion.bubble)
            sBubbleTop.animateTo(frame.top, motion.bubble)
        }
    }

    private fun targetFrame(): LyraFrame = when (controller.state) {
        LyraState.HIDDEN -> LyraFrame.Zero
        LyraState.IDLE -> geometry.idleFrame()
        LyraState.COMPACT -> geometry.compactFrame()
        LyraState.EXPANDED -> geometry.expandedFrame()
        LyraState.SPLIT -> geometry.splitFrame()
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
        canvas.translate(-originX, 0f)

        // Soft ambient shadow: a radial gradient under the shape, hardware friendly.
        drawShadow(canvas, left, top, right, bottom, radius)

        // Accent glow when expanded, tinted by the artwork palette.
        if (sGlow.value > 0.01f && glassEnabled) {
            drawGlow(canvas, left, top, right, bottom, radius)
        }

        islandPath.reset()
        LyraShapes.roundRect(islandPath, left, top, right, bottom, radius, smoothing)

        // Satellite bubble for the split state, joined by a liquid neck.
        val bubbleSize = sBubbleSize.value
        if (bubbleSize > 1f) {
            val bx = sBubbleCx.value + sDragX.value
            val by = sBubbleTop.value + sDragY.value
            bubblePath.reset()
            LyraShapes.roundRect(
                bubblePath, bx - bubbleSize / 2f, by, bx + bubbleSize / 2f, by + bubbleSize,
                bubbleSize / 2f, 0f
            )
            bridgePath.reset()
            LyraShapes.metaballBridge(
                bridgePath,
                right, top + h * 0.5f, h * 0.22f,
                bx - bubbleSize * 0.3f, by + bubbleSize * 0.5f, bubbleSize * 0.42f,
                maxDistance = geometry.dp(40f)
            )
            canvas.drawPath(bridgePath, fillPaint)
            canvas.drawPath(bubblePath, fillPaint)
        }

        canvas.drawPath(islandPath, fillPaint)

        if (glassEnabled) {
            // Top sheen: a vertical gradient that reads as a glass edge.
            tmpRect.set(left, top, right, bottom)
            sheenPaint.shader = LinearGradientFactory.topSheen(top, bottom)
            canvas.drawPath(islandPath, sheenPaint)
            sheenPaint.shader = null

            rimPaint.strokeWidth = max(1f, geometry.dp(0.7f))
            canvas.drawPath(islandPath, rimPaint)
        }

        // Content, clipped to the shape so nothing leaks outside during the morph.
        val save = canvas.save()
        canvas.clipPath(islandPath)
        val contentAlpha = sContent.value.coerceIn(0f, 1f)
        val inset = LyraPainters.Inset(left, top, right, bottom)
        LyraPainters.draw(
            canvas = canvas,
            state = controller.state,
            content = controller.content,
            media = media,
            timer = timer,
            notification = notification,
            assistant = assistant,
            toastTitle = toastTitle,
            toastText = toastText,
            toastIcon = toastIcon,
            queue = queue,
            levels = visualizerLevels,
            pulse = sPulse.value,
            alpha = contentAlpha,
            inset = inset,
            geometry = geometry,
            density = geometry.density
        )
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

    private fun drawShadow(canvas: Canvas, l: Float, t: Float, r: Float, b: Float, radius: Float) {
        val spread = geometry.dp(22f)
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
        val accent = media.accent
        val a = (sGlow.value * 0.42f).coerceIn(0f, 1f)
        val c = Color.argb((a * 255).toInt(), Color.red(accent), Color.green(accent), Color.blue(accent))
        val transparent = Color.argb(0, Color.red(accent), Color.green(accent), Color.blue(accent))
        val spread = geometry.dp(26f)
        glowPaint.shader = RadialGradient(
            (l + r) / 2f, (t + b) / 2f,
            max((r - l) / 2f, (b - t) / 2f) + spread,
            intArrayOf(c, transparent),
            floatArrayOf(0.62f, 1f),
            Shader.TileMode.CLAMP
        )
        canvas.drawCircle(
            (l + r) / 2f, (t + b) / 2f,
            max((r - l) / 2f, (b - t) / 2f) + spread, glowPaint
        )
        glowPaint.shader = null
    }

    // -------------------------------------------------------------- touch

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (!controller.isInteractive()) return false

        // Hit-testing is done in screen space, the event arrives in window space.
        if (originX != 0f) event.offsetLocation(originX, 0f)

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
        val cy = r.bottom - geometry.dp(26f)
        if (abs(y - cy) > geometry.dp(22f)) return false
        val centerX = r.centerX()
        val spacing = geometry.dp(46f)
        return when {
            abs(x - centerX) < geometry.dp(24f) -> { listener?.onPlayPause(); true }
            abs(x - (centerX - spacing)) < geometry.dp(22f) -> { listener?.onPrevious(); true }
            abs(x - (centerX + spacing)) < geometry.dp(22f) -> { listener?.onNext(); true }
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
