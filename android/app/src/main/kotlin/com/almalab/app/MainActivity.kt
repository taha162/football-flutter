package com.almalab.app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.AudioAttributes
import android.media.MediaMetadataRetriever
import android.media.SoundPool
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.telecom.CallAudioState
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.google.firebase.FirebaseApp
import com.hiennv.flutter_callkit_incoming.CallkitConnection
import com.hiennv.flutter_callkit_incoming.CallkitConstants
import com.hiennv.flutter_callkit_incoming.CallkitNotificationService
import com.hiennv.flutter_callkit_incoming.CallkitIncomingBroadcastReceiver
import com.hiennv.flutter_callkit_incoming.getDataActiveCalls
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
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

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    askForSmoothScreen()
  }

  /**
   * As smooth as the screen can be (90 or 120 Hz, where it has them): many
   * phones keep an app that says nothing at 60. The phone still decides, as
   * in its battery saver.
   */
  private fun askForSmoothScreen() {
    try {
      @Suppress("DEPRECATION") val display = windowManager.defaultDisplay
      val now = display.mode
      val best = display.supportedModes
          .filter { it.physicalWidth == now.physicalWidth && it.physicalHeight == now.physicalHeight && it.refreshRate < 121f }
          .maxOfOrNull { it.refreshRate } ?: return
      if (best > 61f) window.attributes = window.attributes.apply { preferredRefreshRate = best }
    } catch (_: Exception) {
      // The phone's own rate.
    }
  }

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    current = this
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
    // The call on the phone's own screens (the call plugin, in Android's
    // Telecom): its sound, loudspeaker or earpiece, and answering it.
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "malaab/call").setMethodCallHandler { call, result ->
      val id = call.argument<String>("id")
      if (id == null) {
        result.notImplemented()
        return@setMethodCallHandler
      }
      when (call.method) {
        "route" -> result.success(route(id, call.argument<Boolean>("speaker") ?: false))
        "accept" -> result.success(acceptRinging(id))
        "known" -> result.success(knownCall(this, id))
        "keep" -> result.success(keepCallService(id))
        else -> result.notImplemented()
      }
    }
    // The opening's kick (lib/features/opening): one of the phone's own
    // interface sounds, so it is silent when the phone is, and any music goes on.
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "malaab/opening").setMethodCallHandler { call, result ->
      try {
        when (call.method) {
          "load" -> loadKick(call.arguments as String)
          "play" -> playKick()
        }
      } catch (_: Exception) {
        // No sound, never a failed start.
      }
      result.success(null)
    }
    // How the phone is held, while the player's card is on the screen.
    EventChannel(flutterEngine.dartExecutor.binaryMessenger, "malaab/tilt").setStreamHandler(Tilt(applicationContext))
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

  private var kick: SoundPool? = null
  private var kickId = 0

  private fun loadKick(asset: String) {
    if (kick != null) return
    val pool = SoundPool.Builder()
        .setMaxStreams(1)
        .setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build())
        .build()
    kick = pool
    assets.openFd(FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(asset)).use { kickId = pool.load(it, 1) }
  }

  /// Once per opening, then its memory is given back.
  private fun playKick() {
    val pool = kick ?: return
    pool.play(kickId, 0.8f, 0.8f, 1, 0, 1f)
    Handler(Looper.getMainLooper()).postDelayed({
      pool.release()
      if (kick === pool) kick = null
    }, 2000)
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

  /**
   * The call's sound to the loudspeaker or the earpiece. Telecom owns the
   * route of a call it hosts: it is asked through the call's connection, or
   * a change made elsewhere is undone at once.
   */
  private fun route(id: String, speaker: Boolean): Boolean {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
    val connection = CallkitConnection.find(id) ?: CallkitConnection.find(id.lowercase()) ?: CallkitConnection.find(id.uppercase()) ?: return false
    return try {
      @Suppress("DEPRECATION")
      connection.setAudioRoute(if (speaker) CallAudioState.ROUTE_SPEAKER else CallAudioState.ROUTE_WIRED_OR_EARPIECE)
      true
    } catch (_: Exception) {
      false
    }
  }

  /**
   * Answered in the app while the phone's own screen rings the same call
   * (the site's push): that call is answered, as its own answer button
   * would. Ending it instead made the plugin report a refusal, which the
   * app passed on to the site, and the call ended as it was answered. The
   * phone's call then carries on, with the service that keeps its sound
   * outside the app. False: the phone doesn't ring it.
   */
  private fun acceptRinging(id: String): Boolean {
    val ringing = try {
      getDataActiveCalls(this).firstOrNull { it.id.equals(id, ignoreCase = true) }
    } catch (_: Exception) {
      null
    } ?: return false
    if (ringing.isAccepted) return true
    sendBroadcast(CallkitIncomingBroadcastReceiver.getIntentAccept(this, ringing.toBundle()))
    return true
  }

  /**
   * The call is connected with the app on the screen: the plugin's service
   * that keeps the microphone and the sound going outside the app is
   * started (again), in case anything stopped it before: without it Android
   * silences the microphone and freezes the app once it leaves the screen.
   * Only from the front, where Android allows a microphone service to start.
   */
  private fun keepCallService(id: String): Boolean {
    if (!inFront) return false
    val call = try {
      getDataActiveCalls(this).firstOrNull { it.id.equals(id, ignoreCase = true) }
    } catch (_: Exception) {
      null
    } ?: return false
    return try {
      CallkitNotificationService.startServiceWithAction(this, CallkitConstants.ACTION_CALL_START, call.toBundle())
      true
    } catch (_: Exception) {
      false
    }
  }

  override fun onDestroy() {
    if (current === this) current = null
    inFront = false
    super.onDestroy()
  }

  override fun onResume() {
    super.onResume()
    inFront = true
  }

  override fun onPause() {
    inFront = false
    super.onPause()
  }

  /**
   * The site's push says a call rings while the app is on the screen: the
   * app rings it itself (once), rather than the phone's screen on top of it.
   * False when the app can't be told.
   */
  fun tellCall(id: String): Boolean {
    val ch = channel ?: return false
    Handler(Looper.getMainLooper()).post { ch.invokeMethod("call", id) }
    return true
  }

  companion object {
    private const val ASK = 4711

    /** The app on the screen (resumed): calls ring in it. */
    @Volatile var inFront = false

    @Volatile var current: MainActivity? = null

    /** Whether the phone already knows this call (ringing, answered or under way). */
    fun knownCall(context: android.content.Context, id: String): Boolean {
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && (CallkitConnection.find(id) != null || CallkitConnection.find(id.lowercase()) != null)) return true
      return try {
        getDataActiveCalls(context).any { it.id.equals(id, ignoreCase = true) }
      } catch (_: Exception) {
        false
      }
    }
  }
}
