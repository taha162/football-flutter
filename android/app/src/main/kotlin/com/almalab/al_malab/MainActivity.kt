package com.almalab.al_malab

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import android.telecom.CallAudioState
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.google.firebase.FirebaseApp
import com.hiennv.flutter_callkit_incoming.CallkitConnection
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.UUID

/**
 * The app, and its notifications' side (the channel «malaab/push»): this
 * phone's FCM token for the site to send to, and the page a tapped
 * notification leads to (its `href`).
 */
class MainActivity : FlutterActivity() {
  private var channel: MethodChannel? = null
  private var pendingToken: MethodChannel.Result? = null

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    PushService.ensureChannel(this)
    channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "malaab/push").apply {
      setMethodCallHandler { call, result ->
        when (call.method) {
          "token" -> token(result)
          // Whether notifications can reach this phone: the build has Firebase's
          // settings, and the member hasn't turned the app's notifications off.
          // (Inside `apply`, a bare `this` is the channel: the activity is named.)
          "status" -> {
            val activity = this@MainActivity
            result.success(
                mapOf(
                    "configured" to (FirebaseApp.getApps(activity).isNotEmpty() || FirebaseApp.initializeApp(activity) != null),
                    "allowed" to NotificationManagerCompat.from(activity).areNotificationsEnabled(),
                ))
          }
          "initialHref" -> {
            result.success(intent?.getStringExtra("href") ?: sharedLink(intent))
            intent?.removeExtra("href")
            // Opened once: not again when the screen is recreated.
            if (sharedLink(intent) != null) intent?.data = null
          }
          else -> result.notImplemented()
        }
      }
    }
    // The call's sound: loudspeaker or earpiece. A call runs in Android's
    // Telecom (the call plugin), which owns the route: it is asked through
    // the call's connection, or a change made elsewhere is undone.
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "malaab/audio").setMethodCallHandler { call, result ->
      val id = call.argument<String>("id")
      val speaker = call.argument<Boolean>("speaker") ?: false
      if (call.method != "route" || id == null) {
        result.notImplemented()
        return@setMethodCallHandler
      }
      val connection = CallkitConnection.find(id) ?: CallkitConnection.find(id.lowercase()) ?: CallkitConnection.find(id.uppercase())
      if (connection == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
        result.success(false)
        return@setMethodCallHandler
      }
      try {
        @Suppress("DEPRECATION")
        connection.setAudioRoute(if (speaker) CallAudioState.ROUTE_SPEAKER else CallAudioState.ROUTE_WIRED_OR_EARPIECE)
        result.success(true)
      } catch (_: Exception) {
        result.success(false)
      }
    }
    // A video picked to send: a still of its first half second (the video stays as it is).
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "malaab/video").setMethodCallHandler { call, result ->
      val path = call.argument<String>("path")
      if (call.method != "prepare" || path == null) {
        result.notImplemented()
        return@setMethodCallHandler
      }
      Thread {
        val answer = hashMapOf("path" to path)
        val retriever = MediaMetadataRetriever()
        try {
          retriever.setDataSource(path)
          val frame = retriever.getFrameAtTime(500_000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
          if (frame != null) {
            val scale = minOf(1f, 720f / maxOf(frame.width, frame.height))
            val small = if (scale < 1f) Bitmap.createScaledBitmap(frame, (frame.width * scale).toInt(), (frame.height * scale).toInt(), true) else frame
            val out = File(cacheDir, "poster-${UUID.randomUUID()}.jpg")
            FileOutputStream(out).use { small.compress(Bitmap.CompressFormat.JPEG, 80, it) }
            answer["poster"] = out.path
          }
        } catch (_: Exception) {
        } finally {
          try { retriever.release() } catch (_: Exception) {}
        }
        runOnUiThread { result.success(answer) }
      }.start()
    }
  }

  private fun token(result: MethodChannel.Result) {
    // A build without the app's Firebase settings has no notifications.
    if (FirebaseApp.getApps(this).isEmpty() && FirebaseApp.initializeApp(this) == null) {
      result.success(null)
      return
    }
    if (Build.VERSION.SDK_INT >= 33 &&
        ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
      pendingToken = result
      ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.POST_NOTIFICATIONS), ASK)
      return
    }
    fetch(result)
  }

  private fun fetch(result: MethodChannel.Result) {
    try {
      FirebaseMessaging.getInstance().token.addOnCompleteListener { task ->
        result.success(if (task.isSuccessful) task.result else null)
      }
    } catch (_: Exception) {
      result.success(null)
    }
  }

  override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
    super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    if (requestCode != ASK) return
    val result = pendingToken ?: return
    pendingToken = null
    if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) fetch(result) else result.success(null)
  }

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    val href = intent.getStringExtra("href") ?: sharedLink(intent) ?: return
    channel?.invokeMethod("tap", href)
  }

  /**
   * A link shared from the app and opened on the site (almalab://open?to=/venues/…):
   * the page it leads to. The app maps it to one of its own screens.
   */
  private fun sharedLink(intent: Intent?): String? {
    val data = intent?.data ?: return null
    if (intent.action != Intent.ACTION_VIEW) return null
    if (data.scheme == "almalab" && data.host == "open") return data.getQueryParameter("to")?.takeIf { it.startsWith("/") }
    // The site's own link (App Links): /ar/matches/<id>?invite=… → /matches/<id>?invite=…
    if (data.scheme == "https" && data.host == "al-malab.vercel.app") {
      val path = (data.path ?: return null).replace(Regex("^/(ar|en)(?=/)"), "")
      val invite = data.getQueryParameter("invite")?.takeIf { Regex("^[0-9a-f]{32}$").matches(it) }
      return if (invite != null) "$path?invite=$invite" else path
    }
    return null
  }

  companion object {
    private const val ASK = 4711
  }
}
