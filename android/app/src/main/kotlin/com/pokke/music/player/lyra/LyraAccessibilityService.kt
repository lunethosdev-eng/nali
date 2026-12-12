package com.pokke.music.player.lyra

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import android.provider.Settings
import android.view.KeyEvent
import android.view.accessibility.AccessibilityEvent
import com.pokke.music.player.LyraDynamicService

/**
 * Optional power-button hook for Lyra.
 *
 * Android does not expose the power key to ordinary apps, and on most devices the
 * system consumes a long-press before any app sees it. A handful of OEMs (and some
 * AOSP builds) *do* deliver `KEYCODE_POWER` to accessibility services that request
 * `canRequestFilterKeyEvents`, so this service exists as a best-effort path for
 * users whose phone behaves that way.
 *
 * It is strictly opt-in: [isEnabled] must be true (driven by the
 * `assistant_power_button` preference) before a long press is consumed, so we never
 * break the normal power menu for someone who did not ask for this.
 *
 * The reliable route for everyone else is [LyraVoiceInteractionService] plus the
 * `ROLE_ASSISTANT` role, which is how Gemini and ChatGPT are triggered by the
 * system's own assistant gesture.
 */
class LyraAccessibilityService : AccessibilityService() {

    private var powerDownAt = 0L

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
    }

    override fun onUnbind(intent: Intent?): Boolean {
        if (instance === this) instance = null
        return super.onUnbind(intent)
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) = Unit

    override fun onInterrupt() = Unit

    override fun onKeyEvent(event: KeyEvent): Boolean {
        if (event.keyCode != KeyEvent.KEYCODE_POWER) return super.onKeyEvent(event)
        if (!isEnabled(this)) return super.onKeyEvent(event)

        when (event.action) {
            KeyEvent.ACTION_DOWN -> {
                if (event.repeatCount == 0) powerDownAt = SystemClock.uptimeMillis()
            }

            KeyEvent.ACTION_UP -> {
                val held = SystemClock.uptimeMillis() - powerDownAt
                powerDownAt = 0L
                if (held >= LONG_PRESS_MS) {
                    openIslandAssistant()
                    return true // consume, so the power menu does not also open
                }
            }
        }
        return super.onKeyEvent(event)
    }

    private fun openIslandAssistant() {
        val intent = Intent(this, LyraDynamicService::class.java).apply {
            action = LyraDynamicService.ACTION_OPEN_ASSISTANT
        }
        runCatching { startForegroundService(intent) }
    }

    companion object {
        private const val LONG_PRESS_MS = 550L
        private const val PREFS = "nali_lyra_dynamic"

        @Volatile
        var instance: LyraAccessibilityService? = null
            private set

        /** True when the user enabled the power-button trigger. */
        fun isEnabled(context: Context): Boolean =
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getBoolean("assistant_power_button", false)

        /** True when the user has granted the accessibility permission. */
        fun isConnected(context: Context): Boolean {
            if (instance != null) return true
            val expected = "${context.packageName}/${LyraAccessibilityService::class.java.name}"
            val enabled = Settings.Secure.getString(
                context.contentResolver,
                Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
            ).orEmpty()
            return enabled.split(':').any { it.equals(expected, ignoreCase = true) }
        }

        /** Fires the assistant from anywhere in the app without a long press. */
        fun trigger(context: Context) {
            instance?.openIslandAssistant() ?: run {
                val intent = Intent(context, LyraDynamicService::class.java).apply {
                    action = LyraDynamicService.ACTION_OPEN_ASSISTANT
                }
                runCatching { context.startForegroundService(intent) }
            }
        }
    }
}
