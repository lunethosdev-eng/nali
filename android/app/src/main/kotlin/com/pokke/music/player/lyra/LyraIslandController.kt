package com.pokke.music.player.lyra

/**
 * Lyra Dynamic — state machine.
 *
 * This file is deliberately free of Android imports so it can be unit-tested on the JVM.
 * It answers one question: given everything the phone currently knows about itself
 * (is music playing? is a timer running? did a notification arrive? did the user
 * expand it?), which of the six island states should be on screen right now, and
 * which spring profile should carry us there?
 *
 * The renderer never decides state on its own. It only interpolates towards whatever
 * [LyraIslandController.resolve] returns. That keeps the "feel" (springs) and the
 * "logic" (state) independent, which is what makes the island feel physical instead
 * of scripted: a mid-flight interruption just changes the target, it never restarts
 * an animation.
 */
enum class LyraState(val sizeClass: Int) {
    /** Nothing on screen. Zero frames scheduled, zero battery cost. */
    HIDDEN(0),

    /** A black disc exactly the size of the punch-hole. Invisible by design. */
    IDLE(1),

    /** Small pill: artwork + a few waveform bars. The "glance" state. */
    COMPACT(3),

    /** Full card: artwork, title, artist, scrubber, transport, optional lyrics. */
    EXPANDED(5),

    /** Two-up card: music on the left 60%, timer on the right 40%. */
    SPLIT(4),

    /** Transient banner for a notification or a system message. */
    TOAST(2);

    val isVisible: Boolean get() = this != HIDDEN
    val showsMusic: Boolean get() = this == COMPACT || this == EXPANDED || this == SPLIT
    val showsTimer: Boolean get() = this == SPLIT || this == EXPANDED
}

/** What the renderer should actually paint inside the current frame. */
enum class LyraContent {
    NONE,
    CAMERA_DOT,
    MUSIC_MINI,
    MUSIC_FULL,
    TIMER_MINI,
    TIMER_FULL,
    SONG_TIMER_FULL,
    SPLIT_MUSIC_TIMER,
    NOTIFICATION,
    ASSISTANT,
    TOAST,
    QUEUE
}

/** How we should travel from one state to the next. Drives spring asymmetry. */
enum class LyraTransitionKind {
    /** Same size class — cross-fade content, keep the frame. */
    MORPH,

    /** Growing. Width leads, height follows. */
    EXPAND,

    /** Shrinking. Height retracts first, width after. */
    COLLAPSE,

    /** Appearing from nothing. */
    APPEAR,

    /** Disappearing to nothing. */
    DISAPPEAR
}

data class LyraTransition(
    val previous: LyraState,
    val next: LyraState,
    val kind: LyraTransitionKind,
    val content: LyraContent,
    /** True when the change came from a user gesture rather than from the system. */
    val userInitiated: Boolean = false
) {
    val changed: Boolean get() = previous != next
}

/**
 * An immutable snapshot of everything that can influence the island.
 * Built by [com.pokke.music.player.LyraDynamicService] once per resolve pass.
 */
data class LyraSnapshot(
    val alwaysVisible: Boolean = false,
    val musicAvailable: Boolean = false,
    val musicPlaying: Boolean = false,
    val timerActive: Boolean = false,
    val timerRemainingMs: Long = 0L,
    val timerExpanded: Boolean = false,
    val songTimerExpanded: Boolean = false,
    val notificationVisible: Boolean = false,
    val assistantVisible: Boolean = false,
    val assistantListening: Boolean = false,
    val queueVisible: Boolean = false,
    val toastVisible: Boolean = false,
    val lyricsVisible: Boolean = false,
    /**
     * When the main Nali activity is in the foreground the island stays HIDDEN
     * (except for the assistant, which can still open on top). This matches the
     * iOS behaviour where the Dynamic Island only appears once the app is closed.
     */
    val appInForeground: Boolean = false,
    /** Wall-clock of the last user interaction, used for auto-collapse. */
    val lastInteractionAt: Long = 0L,
    /** Wall-clock of the last state change, used for transient states. */
    val lastStateChangeAt: Long = 0L
)

/**
 * User intent, tracked separately from system state so a deliberate collapse is not
 * immediately undone by the next music tick. Both counters are monotonic; the larger
 * one wins. This is the same trick iOS uses for "the user closed it, leave it closed".
 */
data class LyraIntent(
    val expandedId: Long = 0L,
    val collapsedId: Long = 0L,
    /** When the user last asked to expand. Used to let the request expire on inactivity. */
    val expandedAt: Long = 0L
) {
    val wantsExpanded: Boolean get() = expandedId > collapsedId
    val wantsCollapsed: Boolean get() = collapsedId >= expandedId

    fun requestExpand(now: Long = System.currentTimeMillis()): LyraIntent =
        copy(expandedId = maxOf(expandedId, collapsedId) + 1, expandedAt = now)

    fun requestCollapse(): LyraIntent =
        copy(collapsedId = maxOf(expandedId, collapsedId) + 1, expandedAt = 0L)

    fun reset(): LyraIntent = LyraIntent()
}

/**
 * Pure state resolver.
 *
 * Priority order, highest first. The first rule that matches wins:
 *
 *  1. Assistant open            -> EXPANDED (assistant content)
 *  2. Queue open                -> EXPANDED (queue content)
 *  3. User expanded             -> SPLIT if music+timer, else EXPANDED
 *  4. Toast visible             -> TOAST
 *  5. Notification visible      -> COMPACT (notification content)
 *  6. Music + timer             -> SPLIT
 *  7. Music available           -> COMPACT
 *  8. Timer only                -> COMPACT
 *  9. alwaysVisible             -> IDLE
 * 10. otherwise                 -> HIDDEN
 *
 * Transient states (TOAST, and EXPANDED opened by the system rather than the user)
 * expire after [toastTimeoutMs] / [autoCollapseMs] of no interaction.
 */
class LyraIslandController(
    var toastTimeoutMs: Long = 4_200L,
    var autoCollapseMs: Long = 6_500L,
    var idleTimeoutMs: Long = 30_000L
) {
    var state: LyraState = LyraState.HIDDEN
        private set

    var content: LyraContent = LyraContent.NONE
        private set

    var intent: LyraIntent = LyraIntent()
        private set

    private var lastSnapshot: LyraSnapshot = LyraSnapshot()

    /** Last resolved transition, useful for the renderer to read on first frame. */
    var lastTransition: LyraTransition = LyraTransition(
        LyraState.HIDDEN, LyraState.HIDDEN, LyraTransitionKind.MORPH, LyraContent.NONE
    )
        private set

    fun requestExpand(): LyraTransition {
        intent = intent.requestExpand()
        return resolve(lastSnapshot, userInitiated = true)
    }

    fun requestCollapse(): LyraTransition {
        intent = intent.requestCollapse()
        return resolve(lastSnapshot, userInitiated = true)
    }

    fun toggle(): LyraTransition =
        if (intent.wantsExpanded) requestCollapse() else requestExpand()

    fun resetIntent() {
        intent = intent.reset()
    }

    /** Called by the service whenever anything in the snapshot changes. */
    fun resolve(snapshot: LyraSnapshot, userInitiated: Boolean = false): LyraTransition {
        lastSnapshot = snapshot
        val now = System.currentTimeMillis()

        val target = pickState(snapshot, now)
        val targetContent = pickContent(snapshot, target)

        val previous = state
        val kind = transitionKind(previous, target)

        state = target
        content = targetContent

        val transition = LyraTransition(previous, target, kind, targetContent, userInitiated)
        if (transition.changed) lastTransition = transition
        return transition
    }

    private fun pickState(s: LyraSnapshot, now: Long): LyraState {
        // 1. Assistant always wins — the user is talking to it (even while the app is open).
        if (s.assistantVisible) return LyraState.EXPANDED

        // 2. When the main Nali activity is in the foreground the island stays hidden.
        //    This matches iOS: Dynamic Island only appears once the app is closed.
        //    Queue and toasts are also suppressed while the user is inside the app.
        if (s.appInForeground) {
            return if (s.alwaysVisible) LyraState.IDLE else LyraState.HIDDEN
        }

        // 3. Queue sheet.
        if (s.queueVisible) return LyraState.EXPANDED

        // 4. Explicit user expansion, but only while it is still "fresh". Without this the
        // island would stay open forever after a single tap, because the intent is sticky.
        if (intent.wantsExpanded) {
            val since = maxOf(intent.expandedAt, s.lastInteractionAt)
            val fresh = now - since < autoCollapseMs
            if (fresh) {
                return when {
                    s.musicAvailable && s.timerActive -> LyraState.SPLIT
                    s.musicAvailable || s.timerActive -> LyraState.EXPANDED
                    s.notificationVisible -> LyraState.EXPANDED
                    else -> LyraState.COMPACT
                }
            }
            // Expired: drop the sticky intent so the normal priority ladder takes over.
            intent = intent.requestCollapse()
        }

        // 5. Toast, but only while fresh.
        if (s.toastVisible && now - s.lastStateChangeAt < toastTimeoutMs) {
            return LyraState.TOAST
        }

        // 6. Notification preview.
        if (s.notificationVisible) return LyraState.COMPACT

        // 7. Both media sources active -> split card with liquid separation.
        if (s.musicAvailable && s.timerActive) return LyraState.SPLIT

        // 8/9. Single source -> compact pill.
        if (s.musicAvailable) return LyraState.COMPACT
        if (s.timerActive) return LyraState.COMPACT

        // 10. Always-on idle dot.
        if (s.alwaysVisible) return LyraState.IDLE

        // 11. Nothing.
        return LyraState.HIDDEN
    }

    private fun pickContent(s: LyraSnapshot, target: LyraState): LyraContent = when (target) {
        LyraState.HIDDEN -> LyraContent.NONE
        LyraState.IDLE -> LyraContent.CAMERA_DOT
        LyraState.TOAST -> LyraContent.TOAST
        LyraState.SPLIT -> when {
            s.timerExpanded -> LyraContent.TIMER_FULL
            s.songTimerExpanded -> LyraContent.SONG_TIMER_FULL
            else -> LyraContent.SPLIT_MUSIC_TIMER
        }
        LyraState.COMPACT -> when {
            s.notificationVisible && !s.musicAvailable -> LyraContent.NOTIFICATION
            s.timerActive && !s.musicAvailable -> LyraContent.TIMER_MINI
            else -> LyraContent.MUSIC_MINI
        }
        LyraState.EXPANDED -> when {
            s.assistantVisible -> LyraContent.ASSISTANT
            s.queueVisible -> LyraContent.QUEUE
            s.timerExpanded && s.timerActive -> LyraContent.TIMER_FULL
            s.songTimerExpanded -> LyraContent.SONG_TIMER_FULL
            s.notificationVisible && !s.musicAvailable -> LyraContent.NOTIFICATION
            else -> LyraContent.MUSIC_FULL
        }
    }

    private fun transitionKind(from: LyraState, to: LyraState): LyraTransitionKind = when {
        from == to -> LyraTransitionKind.MORPH
        from == LyraState.HIDDEN && to != LyraState.HIDDEN -> LyraTransitionKind.APPEAR
        from != LyraState.HIDDEN && to == LyraState.HIDDEN -> LyraTransitionKind.DISAPPEAR
        to.sizeClass > from.sizeClass -> LyraTransitionKind.EXPAND
        to.sizeClass < from.sizeClass -> LyraTransitionKind.COLLAPSE
        else -> LyraTransitionKind.MORPH
    }

    /**
     * Detent snapping for the drag gesture. Dragging up grows, dragging down shrinks.
     * Returns the state the island should settle into when the finger lifts.
     */
    fun nextDetent(current: LyraState, dragDy: Float, thresholdPx: Float): LyraState {
        val grow = dragDy < -thresholdPx
        val shrink = dragDy > thresholdPx
        return when {
            grow -> when (current) {
                LyraState.IDLE -> LyraState.COMPACT
                LyraState.TOAST -> LyraState.COMPACT
                LyraState.COMPACT -> LyraState.EXPANDED
                LyraState.SPLIT -> LyraState.EXPANDED
                else -> current
            }
            shrink -> when (current) {
                LyraState.EXPANDED -> LyraState.SPLIT
                LyraState.SPLIT -> LyraState.COMPACT
                LyraState.COMPACT -> LyraState.IDLE
                LyraState.TOAST -> LyraState.IDLE
                else -> current
            }
            else -> current
        }
    }

    /** True when the island is showing something the user can scrub or tap. */
    fun isInteractive(): Boolean = state != LyraState.HIDDEN && state != LyraState.IDLE
}
