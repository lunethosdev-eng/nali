package com.pokke.music.player.lyra

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.service.voice.VoiceInteractionService
import android.service.voice.VoiceInteractionSession
import android.service.voice.VoiceInteractionSessionService
import com.pokke.music.player.LyraDynamicService

/**
 * Makes Nali a first-class system assistant, the same way Gemini and ChatGPT do it.
 *
 * Declaring a [VoiceInteractionService] and asking the user to grant the
 * `ROLE_ASSISTANT` role is the *only* supported way for a third-party app to be
 * woken by the system's assistant gestures: long-press of the power button (on
 * OEMs that map it to the assistant) and the long-press-home / swipe-from-corner
 * navigation gesture. There is no public API to grab the power key directly.
 *
 * The service itself is intentionally empty. All of the UI lives in the floating
 * island, so when the system hands us a session we simply forward
 * [LyraDynamicService.ACTION_OPEN_ASSISTANT] and hide the session window again.
 */
class LyraVoiceInteractionService : VoiceInteractionService() {

    override fun onReady() {
        super.onReady()
        // The island runs as a foreground service, so there is nothing to warm up.
    }

    override fun onShutdown() {
        super.onShutdown()
    }
}

/**
 * Creates the (invisible) session the system asks for. We never draw inside the
 * session: the island *is* the surface, which is what keeps the assistant fused to
 * the Dynamic Island instead of appearing as a separate screen.
 */
class LyraVoiceInteractionSessionService : VoiceInteractionSessionService() {

    override fun onNewSession(args: Bundle?): VoiceInteractionSession =
        LyraVoiceInteractionSession(this)
}

/**
 * A session that opens the island and immediately hides itself. Because the session
 * hides in [onShow], the system never shows its own dimmed backdrop.
 */
class LyraVoiceInteractionSession(context: Context) : VoiceInteractionSession(context) {

    override fun onShow(args: Bundle?, showFlags: Int) {
        super.onShow(args, showFlags)
        openIslandAssistant(context)
        hide()
    }

    override fun onHide() {
        super.onHide()
    }

    private fun openIslandAssistant(context: Context) {
        val intent = Intent(context, LyraDynamicService::class.java).apply {
            action = LyraDynamicService.ACTION_OPEN_ASSISTANT
        }
        runCatching { context.startForegroundService(intent) }
    }
}
