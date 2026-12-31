package com.pokke.music.ui.player

import android.app.Activity
import android.app.ActivityOptions
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.widget.FrameLayout
import android.widget.ImageView
import androidx.core.view.ViewCompat
import coil.load
import android.transition.ChangeBounds
import android.transition.ChangeClipBounds
import android.transition.ChangeImageTransform
import android.transition.ChangeTransform
import android.transition.Fade
import android.transition.TransitionSet

/** Cross-Activity shared cover element: Flutter's measured cover -> Compose player artwork. */
internal object NativeCoverHandoff {
    const val TRANSITION_NAME = "nali_native_player_cover_shared"
    const val EXTRA_COVER_URL = "nali.shared_cover_url"
    const val EXTRA_SOURCE_LEFT = "nali.shared_cover_left"
    const val EXTRA_SOURCE_TOP = "nali.shared_cover_top"
    const val EXTRA_SOURCE_WIDTH = "nali.shared_cover_width"
    const val EXTRA_SOURCE_HEIGHT = "nali.shared_cover_height"
    private const val FALLBACK_DURATION = 420L

    fun launch(activity: Activity, intent: android.content.Intent, coverUrl: String?, rect: Map<*, *>?) {
        val root = activity.window.decorView as? ViewGroup
        val source = if (root != null && !coverUrl.isNullOrBlank() && rect != null) {
            val left = (rect["left"] as? Number)?.toInt() ?: 0
            val top = (rect["top"] as? Number)?.toInt() ?: 0
            val width = (rect["width"] as? Number)?.toInt() ?: 0
            val height = (rect["height"] as? Number)?.toInt() ?: 0
            if (width > 0 && height > 0) {
                ImageView(activity).apply {
                    scaleType = ImageView.ScaleType.CENTER_CROP
                    transitionName = TRANSITION_NAME
                    background = roundedBackground(activity, 12f * activity.resources.displayMetrics.density)
                    clipToOutline = true
                    load(coverUrl) { crossfade(false) }
                    elevation = 1000f
                    root.addView(this, FrameLayout.LayoutParams(width, height).apply {
                        gravity = Gravity.TOP or Gravity.START
                        leftMargin = left
                        topMargin = top
                    })
                }
            } else null
        } else null

        if (source == null) {
            activity.startActivity(intent)
            activity.overridePendingTransition(0, com.pokke.music.R.anim.player_enter_up)
            return
        }
        intent.putExtra(EXTRA_COVER_URL, coverUrl)
        intent.putExtra(EXTRA_SOURCE_LEFT, (rect!!["left"] as Number).toInt())
        intent.putExtra(EXTRA_SOURCE_TOP, (rect["top"] as Number).toInt())
        intent.putExtra(EXTRA_SOURCE_WIDTH, (rect["width"] as Number).toInt())
        intent.putExtra(EXTRA_SOURCE_HEIGHT, (rect["height"] as Number).toInt())
        try {
            val options = ActivityOptions.makeSceneTransitionAnimation(activity, source, TRANSITION_NAME)
            activity.startActivity(intent, options.toBundle())
            source.postDelayed({ (source.parent as? ViewGroup)?.removeView(source) }, FALLBACK_DURATION + 350L)
        } catch (error: Throwable) {
            (source.parent as? ViewGroup)?.removeView(source)
            activity.startActivity(intent)
            activity.overridePendingTransition(0, com.pokke.music.R.anim.player_enter_up)
        }
    }

    fun installTarget(activity: Activity): ImageView? {
        val url = activity.intent.getStringExtra(EXTRA_COVER_URL) ?: return null
        val decor = activity.window.decorView as? ViewGroup ?: return null
        val density = activity.resources.displayMetrics.density
        val metrics = activity.resources.displayMetrics
        val screenWidth = metrics.widthPixels
        val screenHeight = metrics.heightPixels
        val targetSize = (screenWidth * 0.78f).toInt().coerceAtMost((420f * density).toInt())
        val targetTop = (screenHeight * 0.155f).toInt()
        val transitionImage = ImageView(activity).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            transitionName = TRANSITION_NAME
            background = roundedBackground(activity, 22f * density)
            clipToOutline = true
            load(url) { crossfade(false) }
            elevation = 1000f
        }
        decor.addView(transitionImage, FrameLayout.LayoutParams(targetSize, targetSize).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            topMargin = targetTop
        })
        val shared = TransitionSet().apply {
            ordering = TransitionSet.ORDERING_TOGETHER
            duration = FALLBACK_DURATION
            addTransition(ChangeBounds())
            addTransition(ChangeTransform())
            addTransition(ChangeClipBounds())
            addTransition(ChangeImageTransform())
            addListener(object : android.transition.Transition.TransitionListener {
                override fun onTransitionStart(transition: android.transition.Transition) = Unit
                override fun onTransitionEnd(transition: android.transition.Transition) {
                    transitionImage.animate().alpha(0f).setDuration(130L).withEndAction {
                        (transitionImage.parent as? ViewGroup)?.removeView(transitionImage)
                    }.start()
                    transition.removeListener(this)
                }
                override fun onTransitionCancel(transition: android.transition.Transition) {
                    (transitionImage.parent as? ViewGroup)?.removeView(transitionImage)
                    transition.removeListener(this)
                }
                override fun onTransitionPause(transition: android.transition.Transition) = Unit
                override fun onTransitionResume(transition: android.transition.Transition) = Unit
            })
        }
        activity.window.sharedElementEnterTransition = shared
        activity.window.enterTransition = Fade().apply { duration = 180L }
        activity.window.allowEnterTransitionOverlap = false
        ViewCompat.setTransitionName(transitionImage, TRANSITION_NAME)
        // La transición no siempre llega a ejecutarse; sin esto la copia se queda
        // encima del reproductor (carátula vieja y sin difuminado).
        transitionImage.postDelayed({
            transitionImage.animate().alpha(0f).setDuration(130L).withEndAction {
                (transitionImage.parent as? ViewGroup)?.removeView(transitionImage)
            }.start()
        }, FALLBACK_DURATION + 200L)
        return transitionImage
    }

    fun updateTargetBounds(view: ImageView, left: Int, top: Int, width: Int, height: Int) {
        if (width <= 0 || height <= 0) return
        val params = view.layoutParams as? FrameLayout.LayoutParams ?: return
        params.width = width
        params.height = height
        params.gravity = Gravity.TOP or Gravity.START
        params.leftMargin = left
        params.topMargin = top
        view.layoutParams = params
    }

    private fun roundedBackground(activity: Activity, radiusPx: Float) = GradientDrawable().apply {
        setColor(Color.TRANSPARENT)
        cornerRadius = radiusPx
    }
}
