package com.pokke.music.player.lyra

import android.content.Context
import android.os.Build
import android.view.DisplayCutout
import android.view.RoundedCorner
import android.view.WindowManager
import kotlin.math.max
import kotlin.math.min

/** Where the camera hole is, in portrait screen pixels. */
data class LyraCutout(
    val centerX: Float,
    val centerY: Float,
    val radius: Float,
    val source: LyraCutoutSource,
)

enum class LyraCutoutSource(val label: String) {
    CUTOUT_PATH("Display cutout path"),
    CUTOUT_RECT("Display cutout bounds"),
    DEVICE_PROFILE("Device profile"),
    MANUAL("Manual"),
    NONE("No cutout"),
}

data class LyraScreen(
    val widthPx: Int,
    val heightPx: Int,
    val density: Float,
    val statusBarHeightPx: Int,
    /** Physical display corner radius from the RoundedCorner API, or 0 when unknown. */
    val displayCornerRadiusPx: Float,
    val rotation: Int = 0,
) {
    val isPortrait: Boolean get() = heightPx >= widthPx
}

enum class LyraIdleStyle(val label: String) {
    /** A black disc hugging the camera: visually indistinguishable from the punch-hole. */
    CAMERA("Camera only"),

    /** A small pill around the camera. */
    PILL("Tiny pill"),

    /** Nothing is drawn while idle; activities grow out of the camera. */
    HIDDEN("Hidden"),
}

/** User calibration. Offsets in physical pixels for true 1 px adjustments; sizes in dp. */
data class LyraGeometryConfig(
    val offsetXPx: Float = 0f,
    val offsetYPx: Float = 0f,
    val cameraPaddingDp: Float = 1.5f,
    val idleStyle: LyraIdleStyle = LyraIdleStyle.CAMERA,
    /** 0 = automatic. */
    val idleWidthDp: Float = 0f,
    val idleHeightDp: Float = 0f,
    val compactWidthDp: Float = 0f,
    val compactHeightDp: Float = 0f,
    val expandedMaxWidthDp: Float = 0f,
    val expandedHeightDp: Float = 0f,
    /** 0..1 scales the expanded corner radius between "rounded" and "concentric with the display". */
    val cornerRoundness: Float = 1f,
    val touchExtensionDp: Float = 14f,
    val edgeMarginDp: Float = 10f,
)

/** A rounded shape on screen, in pixels. */
data class LyraFrame(
    val centerX: Float,
    val top: Float,
    val width: Float,
    val height: Float,
    val radius: Float,
) {
    val left: Float get() = centerX - width / 2f
    val right: Float get() = centerX + width / 2f
    val bottom: Float get() = top + height
    val centerY: Float get() = top + height / 2f

    companion object {
        val Zero = LyraFrame(0f, 0f, 0f, 0f, 0f)
    }
}

/**
 * All island measurements for one (screen, cutout, calibration) combination. Immutable; rebuilt
 * whenever any input changes (rotation, density, calibration).
 *
 * The central idea, borrowed from a punch-hole-aware island implementation: every non-idle shape
 * shares [baseTop], so growth always happens *downward* from the camera. That is what makes the
 * island look like it is extruded from the hardware instead of floating over it.
 */
class LyraGeometry(
    val screen: LyraScreen,
    val cutout: LyraCutout,
    val config: LyraGeometryConfig,
) {
    val density: Float = screen.density
    fun dp(value: Float): Float = value * density
    fun dp(value: Int): Float = value * density

    /** Landscape uses a horizontal live-activity pill in the top band, not a rotated portrait pill. */
    val isLandscape: Boolean = !screen.isPortrait
    /** Horizontal anchor: camera in portrait; left-of-centre status-bar lane in landscape. */
    val anchorX: Float = (if (isLandscape) screen.widthPx * 0.34f else cutout.centerX) + config.offsetXPx
    val cameraY: Float = (if (isLandscape) dp(22f) else cutout.centerY) + config.offsetYPx
    val cameraRadius: Float = cutout.radius

    /** Radius of the black disc that swallows the camera. */
    val holeRadius: Float = cameraRadius + dp(config.cameraPaddingDp)

    val edgeMargin: Float = dp(config.edgeMarginDp)
    val maxWidth: Float = (screen.widthPx - 2 * edgeMargin).coerceAtLeast(dp(120f))

    /** Compact pill height: auto-derived so the camera sits vertically centred inside it. */
    val compactHeight: Float = if (config.compactHeightDp > 0f) {
        dp(config.compactHeightDp)
    } else if (isLandscape) {
        dp(42f)
    } else {
        (2f * (cameraY - dp(TOP_MIN_DP))).coerceIn(dp(AUTO_HEIGHT_MIN_DP), dp(AUTO_HEIGHT_MAX_DP))
    }.coerceAtLeast(if (isLandscape) dp(38f) else holeRadius * 2f + dp(2f))

    /** Top edge shared by every non-idle shape so that growth happens downward from the camera. */
    val baseTop: Float = (cameraY - compactHeight / 2f).coerceAtLeast(dp(TOP_MIN_DP))

    val compactWidth: Float = if (config.compactWidthDp > 0f) {
        dp(config.compactWidthDp)
    } else if (isLandscape) {
        (screen.widthPx * 0.27f).coerceIn(dp(190f), dp(260f))
    } else {
        (screen.widthPx * 0.5f).coerceIn(dp(176f), dp(232f))
    }.coerceIn(if (isLandscape) dp(170f) else holeRadius * 2f + dp(48f), maxWidth)

    val expandedWidth: Float = if (config.expandedMaxWidthDp > 0f) {
        min(dp(config.expandedMaxWidthDp), maxWidth)
    } else if (isLandscape) {
        min(screen.widthPx * 0.66f, maxWidth)
    } else {
        maxWidth
    }

    val expandedHeight: Float = if (config.expandedHeightDp > 0f) {
        dp(config.expandedHeightDp)
    } else {
        dp(DEFAULT_EXPANDED_HEIGHT_DP)
    }

    /** Split state: music on the left, a satellite (timer) on the right. */
    val splitHeight: Float = dp(DEFAULT_SPLIT_HEIGHT_DP)

    /** Toast: a transient one-liner, the closest thing to an iOS "live activity" flash. */
    val toastHeight: Float = dp(DEFAULT_TOAST_HEIGHT_DP)
    val toastWidth: Float = min(dp(DEFAULT_TOAST_WIDTH_DP), maxWidth)

    /**
     * Expanded corner radius. When the display reports its corner radius we make the card
     * concentric with the glass (display radius minus the card's inset) — the detail that makes the
     * island look like hardware rather than a floating dialog.
     */
    val expandedRadius: Float = run {
        val concentric = if (screen.displayCornerRadiusPx > 0f) {
            screen.displayCornerRadiusPx - min(edgeMargin, baseTop + edgeMargin) * 0.5f
        } else {
            dp(DEFAULT_EXPANDED_RADIUS_DP)
        }
        val maxR = concentric.coerceIn(dp(22f), dp(52f))
        val minR = dp(18f)
        minR + (maxR - minR) * config.cornerRoundness.coerceIn(0f, 1f)
    }

    /** Bottom of the status-bar band: expanded content starts below this line. */
    val statusBandBottom: Float =
        max(screen.statusBarHeightPx.toFloat(), max(baseTop + compactHeight, cameraY + holeRadius + dp(4f)))

    /** Horizontal zone around the camera that compact content must keep clear of. */
    val cameraExclusionHalfWidth: Float = holeRadius + dp(7f)

    val touchExtension: Float = dp(config.touchExtensionDp)

    // -----------------------------------------------------------------------------------------
    // Frames per state
    // -----------------------------------------------------------------------------------------

    fun idleFrame(): LyraFrame = when (config.idleStyle) {
        LyraIdleStyle.HIDDEN -> LyraFrame(anchorX, cameraY, 0f, 0f, 0f)
        LyraIdleStyle.PILL -> {
            val h = if (config.idleHeightDp > 0f) dp(config.idleHeightDp) else holeRadius * 2f
            val w = if (config.idleWidthDp > 0f) dp(config.idleWidthDp) else holeRadius * 2f + dp(18f)
            LyraFrame(anchorX, cameraY - h / 2f, w, h, h / 2f)
        }
        LyraIdleStyle.CAMERA -> {
            val d = holeRadius * 2f
            LyraFrame(anchorX, cameraY - holeRadius, d, d, holeRadius)
        }
    }

    fun compactFrame(): LyraFrame =
        LyraFrame(anchorX, baseTop, compactWidth, compactHeight, compactHeight / 2f)

    fun expandedFrame(): LyraFrame =
        LyraFrame(anchorX, statusBandBottom, expandedWidth, expandedHeight, expandedRadius)

    /** Queue height grows with the real upcoming list, bounded by the usable display area. */
    fun queueFrame(itemCount: Int): LyraFrame {
        val rows = itemCount.coerceIn(0, 8)
        val desired = dp(54f + rows * 30f)
        val available = (screen.heightPx - statusBandBottom - edgeMargin).coerceAtLeast(dp(120f))
        val height = min(desired, available)
        return LyraFrame(anchorX, statusBandBottom, expandedWidth, height, expandedRadius)
    }

    fun splitFrame(): LyraFrame =
        LyraFrame(anchorX, baseTop, expandedWidth, splitHeight, expandedRadius)

    fun toastFrame(): LyraFrame =
        LyraFrame(anchorX, baseTop, toastWidth, toastHeight, toastHeight / 2f)

    /**
     * Corner smoothing per state. Idle and compact are pills (smoothing fades out automatically
     * because the radius reaches half the height); expanded and split use the continuous-corner
     * squircle. Interpolating the smoothing value across the transition keeps the morph seamless.
     */
    val compactSmoothing: Float = 0f
    val expandedSmoothing: Float = 0.6f

    companion object {
        private const val TOP_MIN_DP = 2f
        private const val AUTO_HEIGHT_MIN_DP = 28f
        private const val AUTO_HEIGHT_MAX_DP = 40f
        private const val DEFAULT_EXPANDED_RADIUS_DP = 40f
        private const val DEFAULT_EXPANDED_HEIGHT_DP = 168f
        private const val DEFAULT_SPLIT_HEIGHT_DP = 92f
        private const val DEFAULT_TOAST_HEIGHT_DP = 44f
        private const val DEFAULT_TOAST_WIDTH_DP = 240f

        /**
         * Builds a geometry from the live window, reading the real display cutout when available.
         * Falls back to a synthetic camera position on devices without a punch-hole so the island
         * still anchors somewhere sensible.
         */
        fun fromContext(context: Context, config: LyraGeometryConfig): LyraGeometry {
            val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
            val metrics = context.resources.displayMetrics
            val widthPx = metrics.widthPixels
            val heightPx = metrics.heightPixels
            val density = metrics.density

            val statusBarHeight = run {
                val id = context.resources.getIdentifier("status_bar_height", "dimen", "android")
                if (id > 0) context.resources.getDimensionPixelSize(id) else (24 * density).toInt()
            }

            var displayCornerRadius = 0f
            var rotation = 0
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                runCatching {
                    val display = context.display ?: wm.defaultDisplay
                    rotation = display.rotation
                    // getRoundedCorner() landed in S; before that we fall back to 0 and the
                    // geometry derives a sane radius from the screen width instead.
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        // Top-left is the corner the island is concentric with.
                        val corner = display.getRoundedCorner(RoundedCorner.POSITION_TOP_LEFT)
                        displayCornerRadius = corner?.radius?.toFloat() ?: 0f
                    }
                }
            } else {
                @Suppress("DEPRECATION")
                rotation = wm.defaultDisplay.rotation
            }

            val cutout = readCutout(context, widthPx, heightPx, density)

            return LyraGeometry(
                screen = LyraScreen(
                    widthPx = widthPx,
                    heightPx = heightPx,
                    density = density,
                    statusBarHeightPx = statusBarHeight,
                    displayCornerRadiusPx = displayCornerRadius,
                    rotation = rotation,
                ),
                cutout = cutout,
                config = config,
            )
        }

        private fun readCutout(context: Context, widthPx: Int, heightPx: Int, density: Float): LyraCutout {
            val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
            val displayCutout: DisplayCutout? = runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    context.display?.cutout
                } else {
                    @Suppress("DEPRECATION")
                    wm.defaultDisplay.cutout
                }
            }.getOrNull()

            if (displayCutout != null) {
                // A centred punch-hole reports a bounding rect; use its centre and half-height.
                val rect = displayCutout.boundingRects.firstOrNull()
                if (rect != null && rect.width() > 0 && rect.height() > 0) {
                    val cx = rect.exactCenterX()
                    val cy = rect.exactCenterY()
                    val r = min(rect.width(), rect.height()) / 2f
                    return LyraCutout(cx, cy, r, LyraCutoutSource.CUTOUT_RECT)
                }
                val path = displayCutout.cutoutPath
                if (path != null) {
                    val bounds = android.graphics.RectF()
                    path.computeBounds(bounds, true)
                    if (bounds.width() > 0f && bounds.height() > 0f) {
                        return LyraCutout(
                            bounds.centerX(),
                            bounds.centerY(),
                            min(bounds.width(), bounds.height()) / 2f,
                            LyraCutoutSource.CUTOUT_PATH,
                        )
                    }
                }
            }

            // No cutout reported (or a device with a notch we cannot measure): place a synthetic
            // camera on the top centre so the island still has a believable anchor.
            val syntheticRadius = 9f * density
            val syntheticY = 12f * density + syntheticRadius
            return LyraCutout(
                centerX = widthPx / 2f,
                centerY = syntheticY,
                radius = syntheticRadius,
                source = LyraCutoutSource.NONE,
            )
        }
    }
}
