import AVFoundation
import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MalaabPush") {
      MalaabPush.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MalaabVideo") {
      MalaabVideo.register(with: registrar)
    }
  }
}

/// Notifications on this iPhone (the channel «malaab/push»): asks the member
/// once, hands the app this phone's APNs token for the site to send to,
/// shows a notification while the app is open, and says which page a tapped
/// one leads to (its `href`). An install without the push capability (an
/// unsigned or re-signed build) gets no token, and the app goes on without
/// notifications.
final class MalaabPush: NSObject, FlutterPlugin, UNUserNotificationCenterDelegate {
  private static var shared: MalaabPush?
  private var channel: FlutterMethodChannel?
  private var pendingToken: FlutterResult?
  private var initialHref: String?

  static func register(with registrar: FlutterPluginRegistrar) {
    let push = MalaabPush()
    shared = push
    let channel = FlutterMethodChannel(name: "malaab/push", binaryMessenger: registrar.messenger())
    push.channel = channel
    registrar.addMethodCallDelegate(push, channel: channel)
    registrar.addApplicationDelegate(push)
    UNUserNotificationCenter.current().delegate = push
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "token":
      askAndRegister(result)
    case "initialHref":
      result(initialHref)
      initialHref = nil
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func askAndRegister(_ result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
      DispatchQueue.main.async {
        guard granted else {
          result(nil)
          return
        }
        self.pendingToken?(nil)
        self.pendingToken = result
        UIApplication.shared.registerForRemoteNotifications()
      }
    }
  }

  func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    pendingToken?(deviceToken.map { String(format: "%02x", $0) }.joined())
    pendingToken = nil
  }

  func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    pendingToken?(nil)
    pendingToken = nil
  }

  // While the app is open, a notification still shows (the screen may be another one).
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list, .sound])
  }

  // A tap: the app opens the notification's page (now, or once it has started).
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if let href = response.notification.request.content.userInfo["href"] as? String {
      initialHref = href
      channel?.invokeMethod("tap", arguments: href)
    }
    completionHandler()
  }
}

/// A video picked to send (the channel «malaab/video»): an iPhone films HEVC,
/// often HDR, which many Android phones and browsers can't play. It becomes
/// an H.264 MP4 of at most 720p (smaller too), with a still of its first
/// half second. Whatever fails leaves the original as it was.
final class MalaabVideo: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "malaab/video", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(MalaabVideo(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "prepare", let args = call.arguments as? [String: Any], let path = args["path"] as? String else {
      result(FlutterMethodNotImplemented)
      return
    }
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let dir = FileManager.default.temporaryDirectory
    let stamp = UUID().uuidString
    var answer: [String: String] = ["path": path]

    let still = AVAssetImageGenerator(asset: asset)
    still.appliesPreferredTrackTransform = true
    still.maximumSize = CGSize(width: 720, height: 720)
    if let frame = try? still.copyCGImage(at: CMTime(seconds: 0.5, preferredTimescale: 600), actualTime: nil),
       let jpeg = UIImage(cgImage: frame).jpegData(compressionQuality: 0.8) {
      let url = dir.appendingPathComponent("poster-\(stamp).jpg")
      if (try? jpeg.write(to: url)) != nil { answer["poster"] = url.path }
    }

    guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1280x720) else {
      result(answer)
      return
    }
    let out = dir.appendingPathComponent("video-\(stamp).mp4")
    export.outputURL = out
    export.outputFileType = .mp4
    export.shouldOptimizeForNetworkUse = true
    let original = answer
    export.exportAsynchronously {
      let done = export.status == .completed
      DispatchQueue.main.async {
        var reply = original
        if done { reply["path"] = out.path }
        result(reply)
      }
    }
  }
}
