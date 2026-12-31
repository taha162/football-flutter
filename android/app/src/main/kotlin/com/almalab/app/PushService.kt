package com.almalab.app

import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.telecom.Connection
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import com.hiennv.flutter_callkit_incoming.CallkitConnection
import com.hiennv.flutter_callkit_incoming.CallkitIncomingBroadcastReceiver
import com.hiennv.flutter_callkit_incoming.Data
import com.hiennv.flutter_callkit_incoming.getDataActiveCalls
import java.net.HttpURLConnection
import java.net.URL

/**
 * A notification that arrives while the app is open still shows (the
 * member may be on another screen); with the app closed, Android shows it
 * itself. A tap opens the app on the notification's page.
 */
class PushService : FirebaseMessagingService() {
  /**
   * Every push passes here, those Android shows itself with the app closed
   * too (onMessageReceived isn't called for them). A message's push carries a
   * receipt (`received`, a signed address of the site): calling it tells the
   * sender the message reached this phone, two ticks at once.
   */
  @SuppressLint("RestrictedApi")
  override fun handleIntent(intent: Intent) {
    super.handleIntent(intent)
    intent.getStringExtra("received")?.takeIf { it.startsWith("https://") }?.let(::confirm)
  }

  /** Off the main thread already (Firebase's own). Offline again: the app says so when it opens. */
  private fun confirm(address: String) {
    try {
      val connection = (URL(address).openConnection() as HttpURLConnection).apply {
        requestMethod = "POST"
        connectTimeout = 5_000
        readTimeout = 5_000
        setFixedLengthStreamingMode(0)
        doOutput = true
      }
      connection.outputStream.close()
      connection.responseCode
      connection.disconnect()
    } catch (_: Exception) {}
  }

  override fun onMessageReceived(message: RemoteMessage) {
    // A call (the site's data message, migration 0054): Android's own
    // incoming-call screen, even with the app closed; the app joins the call
    // when it is answered. "call_end": it stopped ringing before that.
    when (message.data["type"]) {
      "call" -> return ring(message.data)
      "call_end" -> return stopRinging(message.data["id"])
    }
    val title = message.notification?.title ?: return
    val body = message.notification?.body.orEmpty()
    val href = message.data["href"]
    // The admins' picture on a notification to everyone, shown large (with
    // the app closed Android shows it itself, from the notification's image).
    val picture = message.data["image"]?.takeIf { it.startsWith("https://") }?.let(::picture)
    ensureChannel(this)
    val open = Intent(this, MainActivity::class.java).apply {
      flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
      if (href != null) putExtra("href", href)
    }
    val tap = PendingIntent.getActivity(
        this, href.hashCode(), open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    val n = NotificationCompat.Builder(this, CHANNEL)
        .setSmallIcon(R.drawable.ic_stat_logo)
        .setContentTitle(title)
        .setContentText(body)
        .setStyle(
            if (picture != null) NotificationCompat.BigPictureStyle().bigPicture(picture).setSummaryText(body)
            else NotificationCompat.BigTextStyle().bigText(body))
        .setColor(0xFFBAFF1B.toInt())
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

  /** A picture for the notification: 6 MB at most, scaled to about a screen's width. Null on any trouble. */
  private fun picture(url: String): Bitmap? = try {
    val connection = (URL(url).openConnection() as HttpURLConnection).apply {
      connectTimeout = 5_000
      readTimeout = 5_000
    }
    val bytes = connection.inputStream.use { input ->
      val out = java.io.ByteArrayOutputStream()
      val chunk = ByteArray(16 * 1024)
      while (true) {
        val n = input.read(chunk)
        if (n < 0) break
        out.write(chunk, 0, n)
        if (out.size() > 6 * 1024 * 1024) throw IllegalStateException("too large")
      }
      out.toByteArray()
    }
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    var sample = 1
    while (bounds.outWidth / sample > 1440) sample *= 2
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample })
  } catch (_: Exception) {
    null
  }

  private fun ring(data: Map<String, String>) {
    val id = data["id"] ?: return
    // Already on this phone (the app rang it, or it was answered there): a
    // second ringing screen would ring an answered call again, and its time
    // running out would end it.
    if (MainActivity.knownCall(this, id)) return
    // The app is on the screen: it rings the call itself, once, rather than
    // the phone's screen on top of it.
    if (MainActivity.inFront && MainActivity.current?.tellCall(id) == true) return
    val caller = data["caller"].orEmpty().ifEmpty { "لاعب" }
    val call = Data(
        hashMapOf<String, Any?>(
            "id" to id,
            "nameCaller" to caller,
            "appName" to "الملعب",
            "avatar" to data["avatar"].orEmpty(),
            "handle" to if (data["group"] == "1") "مكالمة جماعية" else "مكالمة صوتية",
            "type" to 0,
            "duration" to 45000,
            "extra" to hashMapOf<String, Any?>("callerId" to data["caller_id"], "conversationId" to data["conversation_id"]),
            "missedCallNotification" to hashMapOf<String, Any?>("showNotification" to false),
            "callingNotification" to hashMapOf<String, Any?>(
                "showNotification" to true, "isShowCallback" to true, "subtitle" to "مكالمة جارية", "callbackText" to "إنهاء"),
            "android" to hashMapOf<String, Any?>(
                "isCustomNotification" to true,
                "isShowLogo" to false,
                "backgroundColor" to "#06120B",
                "actionColor" to "#B8F23F",
                "textColor" to "#FFFFFF",
                "incomingCallNotificationChannelName" to "مكالمات واردة",
                "missedCallNotificationChannelName" to "مكالمات فائتة",
                "isShowFullLockedScreen" to true,
                "isImportant" to true,
                "textAccept" to "رد",
                "textDecline" to "رفض"),
        ))
    call.from = "notification"
    sendBroadcast(CallkitIncomingBroadcastReceiver.getIntentIncoming(this, call.toBundle()))
  }

  /**
   * The site says a call stopped ringing (answered, declined, missed). Only a
   * call still ringing on this phone is taken away: the site says so when the
   * call is answered too, and on the phone that answered it the call goes on.
   * Ending it there hung the call up at once, and stopped the service that
   * keeps the microphone working outside the app.
   */
  private fun stopRinging(id: String?) {
    if (id == null) return
    val calls = try {
      getDataActiveCalls(this)
    } catch (_: Exception) {
      return
    }
    // In a call on this phone (this one or another): nothing to stop.
    if (calls.any { it.isAccepted }) return
    // Under way in Telecom (answered in the app, or a call it placed): goes on.
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
      val state = (CallkitConnection.find(id) ?: CallkitConnection.find(id.lowercase()))?.state
      if (state == Connection.STATE_ACTIVE || state == Connection.STATE_DIALING || state == Connection.STATE_HOLDING) return
    }
    val ringing = calls.firstOrNull { it.id.equals(id, ignoreCase = true) } ?: return
    sendBroadcast(CallkitIncomingBroadcastReceiver.getIntentEnded(this, Data(hashMapOf<String, Any?>("id" to ringing.id)).toBundle()))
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
