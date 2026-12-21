package com.pokke.app

import android.app.*
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

class NaliFcmCallService : FirebaseMessagingService() {
 override fun onMessageReceived(message: RemoteMessage) {
   if (message.data["type"] == "private_call") {
     val id=message.data["call_id"] ?: return
     val caller=message.data["caller_name"] ?: "Llamada entrante"
     val manager=getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
     val channel="nali_native_calls"
     if(Build.VERSION.SDK_INT>=26) manager.createNotificationChannel(NotificationChannel(channel,"Llamadas Nali",NotificationManager.IMPORTANCE_HIGH).apply { lockscreenVisibility=Notification.VISIBILITY_PUBLIC })
     val full=PendingIntent.getActivity(this,id.hashCode(),Intent(this,NaliIncomingCallActivity::class.java).apply { flags=Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP; putExtra("call_id",id); putExtra("caller_name",caller) },PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
     val open=PendingIntent.getActivity(this,(id+"open").hashCode(),Intent(this,NaliIncomingCallActivity::class.java).apply { putExtra("call_id",id); putExtra("caller_name",caller) },PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
     val notification=NotificationCompat.Builder(this,channel).setSmallIcon(android.R.drawable.sym_call_incoming).setContentTitle("Llamada entrante").setContentText(caller).setCategory(NotificationCompat.CATEGORY_CALL).setPriority(NotificationCompat.PRIORITY_MAX).setVisibility(NotificationCompat.VISIBILITY_PUBLIC).setOngoing(true).setAutoCancel(true).setFullScreenIntent(full,true).setContentIntent(open).build()
     manager.notify(id.hashCode(),notification)
   }
 }
}
