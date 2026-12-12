package com.pokke.music.player

import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.content.Intent

/** User-authorized notification bridge. It forwards the original Notification so
 * Lyra can expose only the reply actions supplied by the source application. */
class LyraNotificationListener : NotificationListenerService() {
    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        val notification = sbn?.notification ?: return
        val extras = notification.extras ?: return
        val title = extras.getCharSequence(android.app.Notification.EXTRA_TITLE)?.toString().orEmpty()
        val text = extras.getCharSequence(android.app.Notification.EXTRA_TEXT)?.toString().orEmpty()
        val hasReply = notification.actions?.any { it.remoteInputs?.isNotEmpty() == true } == true
        val isMessage = notification.category == android.app.Notification.CATEGORY_MESSAGE || hasReply
        if (!isMessage || (title.isBlank() && text.isBlank())) return
        sendBroadcast(
            Intent("com.pokke.music.lyra.NOTIFICATION")
                .setPackage(packageName)
                .putExtra("notification", notification)
                // The Notification itself carries no package, but the island needs it for the
                // app label. Forward it alongside the payload.
                .putExtra("package", sbn.packageName)
        )
    }
}
