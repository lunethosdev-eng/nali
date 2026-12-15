package com.pokke.music.player.lyra

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sqrt

/**
 * Lyra Motion — the Material 3 **Expressive** motion scheme, expressed in the
 * vocabulary this overlay already speaks (damped springs + cubic beziers).
 *
 * Material 3 Expressive replaced the old duration/easing pairs for anything that
 * moves *through space* with springs, and kept curve+duration only for things that
 * change *appearance* (opacity, colour, elevation). This file models both halves so
 * the island can be driven entirely by design tokens instead of magic numbers.
 *
 * Spring tokens come straight from `androidx.compose.material3.motion.ExpressiveMotionScheme`
 * / `StandardMotionScheme`:
 *
 * | token          | damping | stiffness | feel                          |
 * |----------------|---------|-----------|-------------------------------|
 * | fastSpatial    | 0.6     | 800       | snappy detent, tap feedback   |
 * | defaultSpatial | 0.6     | 380       | the everyday morph            |
 * | slowSpatial    | 0.6     | 200       | big surface, full expand      |
 * | fastEffects    | 1.0     | 3800      | instant cross-fade            |
 * | defaultEffects | 1.0     | 1600      | label / colour swap           |
 * | slowEffects    | 1.0     | 800       | slow fade out                 |
 *
 * `LyraSpringSpec` is defined in terms of a *response* (the period of the
 * undamped oscillator) rather than stiffness, so [fromStiffness] converts:
 * `response = 2π / sqrt(stiffness)`.
 */
object LyraMotion {

    // ---------------------------------------------------------------------
    // Spring tokens (Material 3 Expressive)
    // ---------------------------------------------------------------------

    /** Snappy spatial spring — detents, press release, small size changes. */
    val FAST_SPATIAL: LyraSpringSpec = LyraSpringSpec.fromStiffness(800f, 0.6f)

    /** The default spatial spring — most morphs should use this. */
    val DEFAULT_SPATIAL: LyraSpringSpec = LyraSpringSpec.fromStiffness(380f, 0.6f)

    /** Heavy spatial spring — full expand/collapse of the whole surface. */
    val SLOW_SPATIAL: LyraSpringSpec = LyraSpringSpec.fromStiffness(200f, 0.6f)

    /** Instant appearance change. */
    val FAST_EFFECTS: LyraSpringSpec = LyraSpringSpec.fromStiffness(3800f, 1f)

    /** Default appearance change (alpha, tint). */
    val DEFAULT_EFFECTS: LyraSpringSpec = LyraSpringSpec.fromStiffness(1600f, 1f)

    /** Slow appearance change (content leaving). */
    val SLOW_EFFECTS: LyraSpringSpec = LyraSpringSpec.fromStiffness(800f, 1f)

    /** Standard (non-expressive) scheme, for users who ask for calmer motion. */
    val STANDARD_SPATIAL: LyraSpringSpec = LyraSpringSpec.fromStiffness(380f, 0.8f)
    val STANDARD_FAST: LyraSpringSpec = LyraSpringSpec.fromStiffness(800f, 0.8f)
    val STANDARD_SLOW: LyraSpringSpec = LyraSpringSpec.fromStiffness(200f, 0.8f)

    // ---------------------------------------------------------------------
    // Duration tokens (milliseconds) — used for effects, not for motion.
    // ---------------------------------------------------------------------

    object DurationMs {
        const val SHORT1 = 50
        const val SHORT2 = 100
        const val SHORT3 = 150
        const val SHORT4 = 200
        const val MEDIUM1 = 250
        const val MEDIUM2 = 300
        const val MEDIUM3 = 350
        const val MEDIUM4 = 400
        const val LONG1 = 450
        const val LONG2 = 500
        const val LONG3 = 550
        const val LONG4 = 600
        const val EXTRA_LONG1 = 700
        const val EXTRA_LONG2 = 800
        const val EXTRA_LONG3 = 900
        const val EXTRA_LONG4 = 1000
    }

    // ---------------------------------------------------------------------
    // Cubic bezier curves (appearance changes)
    // ---------------------------------------------------------------------

    /** Emphasized — the signature M3 Expressive curve. Slow in, fast out, overshoot-free. */
    val EMPHASIZED = LyraCubicBezier(0.2f, 0.0f, 0.0f, 1.0f)

    /** Emphasized decelerate — things arriving. */
    val EMPHASIZED_DECELERATE = LyraCubicBezier(0.05f, 0.7f, 0.1f, 1.0f)

    /** Emphasized accelerate — things leaving. */
    val EMPHASIZED_ACCELERATE = LyraCubicBezier(0.3f, 0.0f, 0.8f, 0.15f)

    /** Standard — neutral, used for utility transitions. */
    val STANDARD = LyraCubicBezier(0.2f, 0.0f, 0.0f, 1.0f)

    val STANDARD_DECELERATE = LyraCubicBezier(0.0f, 0.0f, 0.0f, 1.0f)
    val STANDARD_ACCELERATE = LyraCubicBezier(0.3f, 0.0f, 1.0f, 1.0f)

    /** Linear — only for continuous loops (spinners, orbit phases). */
    val LINEAR = LyraCubicBezier(0f, 0f, 1f, 1f)

    // ---------------------------------------------------------------------
    // Semantic transition specs
    // ---------------------------------------------------------------------

    /**
     * A fully described transition: which spring moves the geometry, which spring
     * moves the appearance, and how long the appearance half should take.
     */
    data class LyraTransitionSpec(
        val spatial: LyraSpringSpec,
        val effects: LyraSpringSpec,
        val effectsDurationMs: Int,
        val curve: LyraCubicBezier,
    )

    /** Expanding to a bigger surface: heavy spatial, quick fade-in. */
    val EXPAND = LyraTransitionSpec(
        spatial = SLOW_SPATIAL,
        effects = DEFAULT_EFFECTS,
        effectsDurationMs = DurationMs.SHORT4,
        curve = EMPHASIZED_DECELERATE,
    )

    /** Collapsing back down: slightly faster than expanding so it feels eager. */
    val COLLAPSE = LyraTransitionSpec(
        spatial = DEFAULT_SPATIAL,
        effects = SLOW_EFFECTS,
        effectsDurationMs = DurationMs.SHORT3,
        curve = EMPHASIZED_ACCELERATE,
    )

    /** Same-size content swap (music → assistant, track change). */
    val MORPH = LyraTransitionSpec(
        spatial = DEFAULT_SPATIAL,
        effects = DEFAULT_EFFECTS,
        effectsDurationMs = DurationMs.SHORT3,
        curve = EMPHASIZED,
    )

    /** A new bubble appearing from nothing. */
    val APPEAR = LyraTransitionSpec(
        spatial = FAST_SPATIAL,
        effects = FAST_EFFECTS,
        effectsDurationMs = DurationMs.SHORT2,
        curve = EMPHASIZED_DECELERATE,
    )

    /** A bubble leaving. */
    val DISAPPEAR = LyraTransitionSpec(
        spatial = FAST_SPATIAL,
        effects = SLOW_EFFECTS,
        effectsDurationMs = DurationMs.SHORT3,
        curve = EMPHASIZED_ACCELERATE,
    )

    /** Detent nudge while dragging. */
    val DETENT = LyraTransitionSpec(
        spatial = FAST_SPATIAL,
        effects = FAST_EFFECTS,
        effectsDurationMs = DurationMs.SHORT1,
        curve = STANDARD,
    )

    /** Pick the right spec for a transition kind. */
    fun specFor(kind: LyraTransitionKind): LyraTransitionSpec = when (kind) {
        LyraTransitionKind.EXPAND -> EXPAND
        LyraTransitionKind.COLLAPSE -> COLLAPSE
        LyraTransitionKind.APPEAR -> APPEAR
        LyraTransitionKind.DISAPPEAR -> DISAPPEAR
        LyraTransitionKind.MORPH -> MORPH
    }

    /** Maps the user-facing `spring_profile` preference onto a spatial spring. */
    fun spatialForProfile(profile: String, reduceMotion: Boolean): LyraSpringSpec {
        if (reduceMotion) return LyraSpringSpec.Reduced
        return when (profile.lowercase()) {
            "calm", "reduced", "none" -> STANDARD_SPATIAL
            "snappy", "fast" -> FAST_SPATIAL
            "soft", "slow", "silk" -> LyraSpringSpec.fromStiffness(235f, 0.94f)
            "elastic", "bouncy" -> LyraSpringSpec.fromStiffness(300f, 0.42f)
            "fluid", "liquid" -> LyraSpringSpec.fromStiffness(330f, 0.68f)
            "cinematic" -> LyraSpringSpec.fromStiffness(175f, 0.88f)
            "pulse" -> LyraSpringSpec.fromStiffness(520f, 0.52f)
            else -> DEFAULT_SPATIAL // "expressive" and anything unknown
        }
    }

    // ---------------------------------------------------------------------
    // Helpers
    // ---------------------------------------------------------------------

    /**
     * Drives a single 0..1 progress value with a spring and returns the eased value.
     * Useful for appearance changes that are easier to reason about as progress.
     */
    fun progressSpring(spec: LyraSpringSpec, initial: Float = 0f): LyraSpring =
        LyraSpring(initial, spec, restThreshold = 0.002f)

    /** A repeating 0..1 phase for orbit/breathing loops, framerate independent. */
    fun loopPhase(elapsedMs: Long, periodMs: Long): Float {
        if (periodMs <= 0L) return 0f
        val t = (elapsedMs % periodMs).toFloat() / periodMs.toFloat()
        return t
    }
}

/**
 * A cubic bezier easing curve with the same parameterisation as CSS
 * `cubic-bezier(x1, y1, x2, y2)`. Evaluation uses Newton-Raphson with a
 * bisection fallback, which is exact enough for 60/120 Hz rendering and
 * allocation-free after construction.
 */
class LyraCubicBezier(
    private val x1: Float,
    private val y1: Float,
    private val x2: Float,
    private val y2: Float,
) {
    fun transform(t: Float): Float {
        val x = t.coerceIn(0f, 1f)
        if (x <= 0f) return 0f
        if (x >= 1f) return 1f
        // Newton-Raphson: solve bezierX(u) = x for u, then evaluate bezierY(u).
        var u = x
        repeat(8) {
            val xEstimate = bezier(x1, x2, u) - x
            if (abs(xEstimate) < 1e-5f) return bezier(y1, y2, u)
            val derivative = bezierDerivative(x1, x2, u)
            if (abs(derivative) < 1e-6f) return@repeat
            u -= xEstimate / derivative
            u = u.coerceIn(0f, 1f)
        }
        // Bisection fallback for pathological curves.
        var lo = 0f
        var hi = 1f
        u = x
        repeat(20) {
            val estimate = bezier(x1, x2, u)
            if (abs(estimate - x) < 1e-5f) return bezier(y1, y2, u)
            if (estimate < x) lo = u else hi = u
            u = (lo + hi) * 0.5f
        }
        return bezier(y1, y2, u)
    }

    private fun bezier(a: Float, b: Float, t: Float): Float {
        val inv = 1f - t
        return 3f * inv * inv * t * a + 3f * inv * t * t * b + t * t * t
    }

    private fun bezierDerivative(a: Float, b: Float, t: Float): Float {
        val inv = 1f - t
        return 3f * inv * inv * a + 6f * inv * t * (b - a) + 3f * t * t * (1f - b)
    }
}

/**
 * Converts a Material stiffness/damping pair into this codebase's
 * response/damping spring description. `response` is the natural period of the
 * undamped oscillator: `response = 2π / sqrt(stiffness)`.
 */
fun LyraSpringSpec.Companion.fromStiffness(stiffness: Float, dampingRatio: Float): LyraSpringSpec {
    val safeStiffness = if (stiffness <= 0f) 380f else stiffness
    val response = (2.0 * PI / sqrt(safeStiffness.toDouble())).toFloat()
    return LyraSpringSpec(response, dampingRatio)
}
