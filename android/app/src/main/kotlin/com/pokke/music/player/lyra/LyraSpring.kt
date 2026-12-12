package com.pokke.music.player.lyra

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * A single damped spring (mass = 1) advanced with the closed-form solution of the damped
 * harmonic oscillator.
 *
 * Why closed form and not an Euler integrator: a step is exact for *any* frame duration, so the
 * motion is identical at 60, 90 or 120 Hz and a dropped frame never destabilises it. That matters
 * for an overlay that competes with a music player for the frame budget.
 *
 * [animateTo] never resets [velocity]. That single decision is what makes the island feel physical:
 * a collapsing island told to expand again decelerates and turns around instead of snapping.
 */
class LyraSpring(
    initialValue: Float = 0f,
    spec: LyraSpringSpec = LyraSpringSpec.Natural,
    /** Distance from the target (in this spring's own units) that counts as "arrived". */
    var restThreshold: Float = 0.25f,
) {
    var value: Float = initialValue
        private set
    var target: Float = initialValue
        private set
    var velocity: Float = 0f
        private set

    var stiffness: Float = spec.stiffness
        private set
    var dampingRatio: Float = spec.dampingRatio
        private set

    val isAtRest: Boolean
        get() = abs(value - target) <= restThreshold &&
            abs(velocity) <= restThreshold * VELOCITY_REST_FACTOR

    fun setSpec(spec: LyraSpringSpec) {
        stiffness = spec.stiffness
        dampingRatio = spec.dampingRatio
    }

    /** Moves the rest position, keeping the current value and velocity (interruptible). */
    fun animateTo(newTarget: Float, spec: LyraSpringSpec? = null) {
        if (spec != null) setSpec(spec)
        target = newTarget
    }

    /** Jumps to [newValue] with no motion. */
    fun snapTo(newValue: Float) {
        value = newValue
        target = newValue
        velocity = 0f
    }

    /** Adds velocity, e.g. from a fling or a tap "kick". Units per second. */
    fun impulse(deltaVelocity: Float) {
        velocity += deltaVelocity
    }

    /** Overrides velocity, e.g. to hand over gesture velocity on release. */
    fun setVelocity(newVelocity: Float) {
        velocity = newVelocity
    }

    /** Advances the spring by [dtSeconds]. Returns true while it is still moving. */
    fun step(dtSeconds: Float): Boolean {
        if (isAtRest) {
            value = target
            velocity = 0f
            return false
        }
        val dt = dtSeconds.coerceIn(0f, MAX_STEP)
        if (dt == 0f) return true

        val x0 = value - target
        val v0 = velocity
        val omega = sqrt(stiffness)
        val zeta = dampingRatio

        val x: Float
        val v: Float
        when {
            zeta < 1f -> {
                // Under-damped: the interesting case, this is where the bounce lives.
                val a = zeta * omega
                val wd = omega * sqrt(1f - zeta * zeta)
                val c1 = x0
                val c2 = (v0 + a * x0) / wd
                val e = exp(-a * dt)
                val cs = cos(wd * dt)
                val sn = sin(wd * dt)
                x = e * (c1 * cs + c2 * sn)
                v = e * ((-a * c1 + wd * c2) * cs + (-a * c2 - wd * c1) * sn)
            }
            zeta == 1f -> {
                // Critically damped: fastest settle with no overshoot.
                val b = v0 + omega * x0
                val e = exp(-omega * dt)
                x = (x0 + b * dt) * e
                v = (v0 - omega * b * dt) * e
            }
            else -> {
                // Over-damped.
                val s = sqrt(zeta * zeta - 1f)
                val r1 = -omega * (zeta - s)
                val r2 = -omega * (zeta + s)
                val c2 = (v0 - r1 * x0) / (r2 - r1)
                val c1 = x0 - c2
                val e1 = exp(r1 * dt)
                val e2 = exp(r2 * dt)
                x = c1 * e1 + c2 * e2
                v = c1 * r1 * e1 + c2 * r2 * e2
            }
        }
        value = target + x
        velocity = v
        if (isAtRest) {
            value = target
            velocity = 0f
            return false
        }
        return true
    }

    companion object {
        /** Longest single step we integrate; longer gaps (e.g. after screen-off) just settle. */
        const val MAX_STEP = 0.1f
        private const val VELOCITY_REST_FACTOR = 20f
    }
}

/**
 * A spring described the way motion designers think about it: [response] is the approximate period
 * of one oscillation in seconds (lower = faster) and [dampingRatio] controls bounce
 * (1 = no overshoot, < 1 = overshoot).
 */
data class LyraSpringSpec(val response: Float, val dampingRatio: Float) {
    val stiffness: Float
        get() {
            val w = (2.0 * PI / response.coerceAtLeast(0.02f)).toFloat()
            return w * w
        }

    /** Slower/faster and more/less bouncy variant of this spec. */
    fun scaled(speed: Float = 1f, intensity: Float = 1f): LyraSpringSpec {
        val r = response / speed.coerceIn(0.25f, 3f)
        val bounce = (1f - dampingRatio) * intensity.coerceIn(0f, 2f)
        return LyraSpringSpec(r, (1f - bounce).coerceIn(MIN_DAMPING, 1f))
    }

    fun withResponseFactor(factor: Float) = copy(response = response * factor)

    fun damped(extra: Float) = copy(dampingRatio = (dampingRatio + extra).coerceAtMost(1f))

    companion object {
        const val MIN_DAMPING = 0.35f

        val Natural = LyraSpringSpec(0.44f, 0.74f)
        val Snappy = LyraSpringSpec(0.32f, 0.84f)
        val Soft = LyraSpringSpec(0.58f, 0.92f)
        val Elastic = LyraSpringSpec(0.50f, 0.58f)

        /** Used when the system "remove animations" / reduce-motion setting is on. */
        val Reduced = LyraSpringSpec(0.22f, 1f)
    }
}

enum class LyraMotionPreset(val label: String, val spec: LyraSpringSpec) {
    NATURAL("Natural", LyraSpringSpec.Natural),
    SNAPPY("Snappy", LyraSpringSpec.Snappy),
    SOFT("Soft", LyraSpringSpec.Soft),
    ELASTIC("Elastic", LyraSpringSpec.Elastic),
}

/**
 * Resolved motion parameters for every animated property of the island. Built once whenever the
 * user changes motion settings; the renderer only reads from it.
 *
 * The asymmetry between expand and collapse is the whole trick. On expand the width leads and the
 * height follows; on collapse the height retracts first and the pill narrows afterwards. That
 * desync is what reads as "liquid" instead of "a box that grew".
 */
class LyraMotionProfile(
    val base: LyraSpringSpec,
    val reduceMotion: Boolean,
) {
    val widthExpand: LyraSpringSpec get() = pick(base.withResponseFactor(0.92f))
    val heightExpand: LyraSpringSpec get() = pick(base.withResponseFactor(1.08f))

    val widthCollapse: LyraSpringSpec get() = pick(base.withResponseFactor(1.04f).damped(0.06f))
    val heightCollapse: LyraSpringSpec get() = pick(base.withResponseFactor(0.86f).damped(0.08f))

    val position: LyraSpringSpec get() = pick(base.withResponseFactor(0.95f))
    val bubble: LyraSpringSpec get() = pick(base.withResponseFactor(1.1f))
    val contentIn: LyraSpringSpec get() = pick(LyraSpringSpec(base.response * 0.62f, 1f))
    val contentOut: LyraSpringSpec get() = pick(LyraSpringSpec(base.response * 0.36f, 1f))
    val press: LyraSpringSpec get() = pick(LyraSpringSpec(0.22f, 0.62f))
    val release: LyraSpringSpec get() = pick(LyraSpringSpec(0.38f, 0.55f))
    val gesture: LyraSpringSpec get() = pick(LyraSpringSpec(0.30f, 0.70f))
    val fade: LyraSpringSpec get() = pick(LyraSpringSpec(0.30f, 1f))

    private fun pick(spec: LyraSpringSpec) = if (reduceMotion) LyraSpringSpec.Reduced else spec

    companion object {
        /**
         * Maps the legacy `springProfile` preference that Lyra already persists, so existing user
         * settings keep working after the redesign.
         */
        fun fromLegacyProfile(
            profile: String,
            speed: Float = 1f,
            intensity: Float = 1f,
            reduceMotion: Boolean = false,
        ): LyraMotionProfile {
            val raw = when (profile) {
                "soft" -> LyraSpringSpec.Soft
                "bouncy" -> LyraSpringSpec.Elastic
                "snappy" -> LyraSpringSpec.Snappy
                else -> LyraSpringSpec.Natural // "expressive" and anything unknown
            }
            return LyraMotionProfile(raw.scaled(speed, intensity), reduceMotion)
        }

        val Default = LyraMotionProfile(LyraSpringSpec.Natural, reduceMotion = false)
    }
}

// ---------------------------------------------------------------------------------------------
// Interpolation helpers
// ---------------------------------------------------------------------------------------------

fun lyraLerp(a: Float, b: Float, t: Float): Float = a + (b - a) * t

/** Inverse lerp clamped to [0, 1]. */
fun lyraProgress(value: Float, from: Float, to: Float): Float =
    if (to == from) 1f else ((value - from) / (to - from)).coerceIn(0f, 1f)

fun lyraEaseOutCubic(t: Float): Float {
    val x = 1f - t.coerceIn(0f, 1f)
    return 1f - x * x * x
}

fun lyraEaseInOutSine(t: Float): Float =
    (-(cos(PI * t.coerceIn(0f, 1f)) - 1) / 2).toFloat()

/**
 * Rubber-band resistance for drag deformation: linear near 0, asymptotic to [limit]. Used so the
 * island stretches under the finger but never detaches from the camera.
 */
fun lyraRubberBand(offset: Float, limit: Float, coefficient: Float = 0.55f): Float {
    if (limit <= 0f) return 0f
    val sign = if (offset < 0) -1f else 1f
    val x = abs(offset)
    return sign * (1f - 1f / (x * coefficient / limit + 1f)) * limit
}

/**
 * Smooth pseudo-random signal in [0, 1] built from a few incommensurate sines. Used for the
 * decorative equalizer so bars move organically when no real audio samples are available.
 */
fun lyraOrganic(t: Float, seed: Float): Float {
    val a = sin(t * 5.3f + seed * 1.7f)
    val b = sin(t * 8.9f + seed * 4.1f)
    val c = sin(t * 2.1f + seed * 7.3f)
    return ((a * 0.5f + b * 0.3f + c * 0.2f) * 0.5f + 0.5f).coerceIn(0f, 1f)
}
