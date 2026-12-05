package com.almalab.al_malab

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

/**
 * A notification that arrives while the app is open still shows (the
 * member may be on another screen); with the app closed, Android shows it
 * itself. A tap opens the app on the notification's page.
 */
class PushService : FirebaseMessagingService() {
  override fun onMessageReceived(message: RemoteMessage) {
    val title = message.notification?.title ?: return
    val body = message.notification?.body.orEmpty()
    val href = message.data["href"]
    ensureChannel(this)
    val open = Intent(this, MainActivity::class.java).apply {
      flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
      if (href != null) putExtra("href", href)
    }
    val tap = PendingIntent.getActivity(
        this, href.hashCode(), open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    val n = NotificationCompat.Builder(this, CHANNEL)
        .setSmallIcon(R.mipmap.ic_launcher)
        .setContentTitle(title)
        .setContentText(body)
        .setStyle(NotificationCompat.BigTextStyle().bigText(body))
        .setColor(0xFFB8F23F.toInt())
        .setAutoCancel(true)
        .setPriority(NotificationCompat.PRIORITY_HIGH)
        .setContentIntent(tap)
        .build()
    try {
      NotificationManagerCompat.from(this).notify(message.messageId?.hashCode() ?: System.currentTimeMillis().toInt(), n)
    } catch (_: SecurityException) {
      // Notifications turned off for the app.
    }
  }

  // The app sends the token again each time it opens after sign-in.
  override fun onNewToken(token: String) {}

  companion object {
    const val CHANNEL = "default"

    fun ensureChannel(context: Context) {
      if (Build.VERSION.SDK_INT < 26) return
      val manager = context.getSystemService(NotificationManager::class.java) ?: return
      if (manager.getNotificationChannel(CHANNEL) != null) return
      manager.createNotificationChannel(
          NotificationChannel(CHANNEL, "الإشعارات", NotificationManager.IMPORTANCE_HIGH).apply { lightColor = 0xFFB8F23F.toInt() })
    }
  }
}
