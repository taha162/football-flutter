import AVFoundation
import AudioToolbox
import CallKit
import CoreText
import Flutter
import PushKit
import Security
import UIKit
import UserNotifications
import WidgetKit
import flutter_callkit_incoming

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, PKPushRegistryDelegate, CallkitIncomingAppDelegate {
  private var voip: PKPushRegistry?
  /// Only when the call plugin isn't there yet: Apple requires every VoIP
  /// push to show a call, or it stops waking the app.
  private lazy var fallbackProvider = CXProvider(configuration: CXProviderConfiguration())

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    let launched = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    // Calls ring with the app closed (the site's VoIP push, migration 0054).
    let registry = PKPushRegistry(queue: .main)
    registry.delegate = self
    registry.desiredPushTypes = [.voIP]
    voip = registry
    // The match on the lock screen: its boards' addresses, also when the system wakes the app for one.
    MalaabBoard.watch()
    return launched
  }

  // MARK: PushKit

  func pushRegistry(_ registry: PKPushRegistry, didUpdate credentials: PKPushCredentials, for type: PKPushType) {
    guard type == .voIP else { return }
    let token = credentials.token.map { String(format: "%02x", $0) }.joined()
    SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP(token)
    MalaabPush.voipTokenChanged(token)
  }

  func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
    guard type == .voIP else { return }
    SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP("")
    MalaabPush.voipTokenChanged("")
  }

  /// A call: CallKit's incoming-call screen at once (Apple's rule), named
  /// with the caller; the app joins the call when it is answered.
  func pushRegistry(
    _ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload, for type: PKPushType,
    completion: @escaping () -> Void
  ) {
    guard type == .voIP else { return completion() }
    let p = payload.dictionaryPayload
    let id = (p["id"] as? String) ?? UUID().uuidString
    let named = (p["nameCaller"] as? String) ?? ""
    let caller = named.isEmpty ? "لاعب" : named
    guard let plugin = SwiftFlutterCallkitIncomingPlugin.sharedInstance else {
      let uuid = UUID(uuidString: id) ?? UUID()
      let update = CXCallUpdate()
      update.localizedCallerName = caller
      fallbackProvider.reportNewIncomingCall(with: uuid, update: update) { _ in
        self.fallbackProvider.reportCall(with: uuid, endedAt: nil, reason: .failed)
        completion()
      }
      return
    }
    let call = flutter_callkit_incoming.Data(id: id, nameCaller: caller, handle: caller, type: 0)
    call.appName = "الملعب"
    call.avatar = (p["avatar"] as? String) ?? ""
    call.duration = 45000
    call.extra = ["callerId": (p["callerId"] as? String) ?? "", "conversationId": (p["conversationId"] as? String) ?? ""] as NSDictionary
    call.handleType = "generic"
    call.supportsVideo = false
    call.maximumCallGroups = 1
    call.maximumCallsPerCallGroup = 1
    call.supportsDTMF = false
    call.supportsHolding = false
    call.supportsGrouping = false
    call.supportsUngrouping = false
    call.includesCallsInRecents = true
    call.configureAudioSession = true
    call.audioSessionMode = "voiceChat"
    call.isShowMissedCallNotification = false
    plugin.showCallkitIncoming(call, fromPushKit: true) { completion() }
  }

  // MARK: CallKit ↔ WebRTC: the call's sound starts when CallKit hands over the audio session.

  func onAccept(_ call: Call, _ action: CXAnswerCallAction) { action.fulfill() }
  func onDecline(_ call: Call, _ action: CXEndCallAction) { action.fulfill() }
  func onEnd(_ call: Call, _ action: CXEndCallAction) { action.fulfill() }
  func onTimeOut(_ call: Call) {}
  func providerDidReset() {}

  func didActivateAudioSession(_ audioSession: AVAudioSession) {
    webRTCAudio("audioSessionDidActivate:", audioSession, enabled: true)
  }

  func didDeactivateAudioSession(_ audioSession: AVAudioSession) {
    webRTCAudio("audioSessionDidDeactivate:", audioSession, enabled: false)
  }

  /// WebRTC's RTCAudioSession, reached by name (the app doesn't link WebRTC itself).
  private func webRTCAudio(_ selector: String, _ session: AVAudioSession, enabled: Bool) {
    guard let type = NSClassFromString("RTCAudioSession") as? NSObject.Type,
      let shared = type.perform(NSSelectorFromString("sharedInstance"))?.takeUnretainedValue() as? NSObject
    else { return }
    let sel = NSSelectorFromString(selector)
    if shared.responds(to: sel) { shared.perform(sel, with: session) }
    let toggle = NSSelectorFromString("setIsAudioEnabled:")
    if shared.responds(to: toggle) { shared.setValue(enabled, forKey: "isAudioEnabled") }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MalaabPush") {
      MalaabPush.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MalaabAlert") {
      MalaabAlert.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MalaabGlass") {
      MalaabGlass.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MalaabFont") {
      MalaabFont.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MalaabVideo") {
      MalaabVideo.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MalaabWidget") {
      MalaabWidget.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MalaabOpening") {
      MalaabOpening.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MalaabBoard") {
      MalaabBoard.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MalaabTilt") {
      MalaabTilt.register(with: registrar)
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
  private static let voipKey = "malaab.voipToken"

  /// This iPhone's PushKit token changed: kept, and handed to the app.
  static func voipTokenChanged(_ token: String) {
    UserDefaults.standard.set(token, forKey: voipKey)
    shared?.channel?.invokeMethod("voipToken", arguments: token)
  }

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
    case "voipToken":
      result(UserDefaults.standard.string(forKey: MalaabPush.voipKey))
    case "status":
      // Whether this phone lets the app show notifications (Settings → Notifications).
      UNUserNotificationCenter.current().getNotificationSettings { settings in
        let allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        DispatchQueue.main.async { result(["configured": true, "allowed": allowed]) }
      }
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

  func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Foundation.Data) {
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

/// The app's alerts as the iPhone's own (the channel «malaab/alert»): Apple's
/// alert controller, with its title, message, an optional text field and its
/// buttons. The first button is the way out (Cancel's style) when there are
/// several; a destructive one is red; the last one is the preferred action.
/// Answers the index of the button pressed and the field's text.
final class MalaabAlert: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "malaab/alert", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(MalaabAlert(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "show", let args = call.arguments as? [String: Any],
          let actions = args["actions"] as? [[String: Any]], !actions.isEmpty,
          let top = MalaabAlert.topController() else {
      result(FlutterMethodNotImplemented)
      return
    }
    let title = args["title"] as? String
    let message = args["message"] as? String
    // The app is Arabic whatever the iPhone's language: the title and the
    // message start from the right, and the way out is the button on the right.
    UIView.appearance(whenContainedInInstancesOf: [UIAlertController.self]).semanticContentAttribute = .forceRightToLeft
    let alert = UIAlertController(title: title, message: (message?.isEmpty ?? true) ? nil : message, preferredStyle: .alert)
    if #available(iOS 17.0, *) { alert.traitOverrides.layoutDirection = .rightToLeft }
    let field = args["field"] as? [String: Any]
    if let field = field {
      alert.addTextField { text in
        text.text = field["text"] as? String
        text.placeholder = field["placeholder"] as? String
        text.clearButtonMode = .whileEditing
        text.textAlignment = .right
      }
    }
    var answered = false
    for (i, a) in actions.enumerated() {
      let label = (a["label"] as? String) ?? ""
      let destructive = (a["destructive"] as? Bool) ?? false
      let style: UIAlertAction.Style = destructive ? .destructive : (i == 0 && actions.count > 1 ? .cancel : .default)
      let action = UIAlertAction(title: label, style: style) { _ in
        guard !answered else { return }
        answered = true
        result(["index": i, "text": alert.textFields?.first?.text ?? ""])
      }
      alert.addAction(action)
      if i == actions.count - 1 && actions.count > 1 && !destructive { alert.preferredAction = action }
    }
    top.present(alert, animated: true)
  }

  /// The controller on top (a sheet or another page may be over the app's).
  private static func topController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let window = scenes.flatMap { $0.windows }.first { $0.isKeyWindow } ?? scenes.first?.windows.first
    var top = window?.rootViewController
    while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
    return top
  }
}

/// Apple's own Liquid Glass behind the app's sheets and menus (the view
/// «malaab/glass», asked for on iOS 26 or later): the system's effect, which
/// bends and lights what is behind it; Flutter draws the words over it. It
/// follows Reduce Transparency and Increase Contrast by itself.
final class MalaabGlass: NSObject, FlutterPlatformViewFactory {
  static func register(with registrar: FlutterPluginRegistrar) {
    registrar.register(MalaabGlass(), withId: "malaab/glass")
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    MalaabGlassView(frame: frame, args: args as? [String: Any] ?? [:])
  }
}

final class MalaabGlassView: NSObject, FlutterPlatformView {
  private let glass: UIVisualEffectView

  init(frame: CGRect, args: [String: Any]) {
    glass = UIVisualEffectView(frame: frame)
    super.init()
    glass.isUserInteractionEnabled = false
    glass.overrideUserInterfaceStyle = (args["dark"] as? Bool ?? false) ? .dark : .light
    let radius = args["radius"] as? Double
    #if compiler(>=6.2)
    if #available(iOS 26.0, *) {
      glass.cornerConfiguration = radius.map { .corners(radius: .fixed($0)) } ?? .capsule()
      glass.effect = UIGlassEffect()
      return
    }
    #endif
    // Older systems have no Liquid Glass (the app draws its own there): a plain material.
    glass.effect = UIBlurEffect(style: .systemMaterial)
    glass.layer.cornerRadius = radius ?? 22
    glass.layer.cornerCurve = .continuous
    glass.clipsToBounds = true
  }

  func view() -> UIView { glass }
}

/// The iPhone's own Arabic letters for the app's text (the channel
/// «malaab/font»). Flutter finds the system font for Latin letters but falls
/// back to an old one (Geeza Pro) for Arabic, so the app's Arabic looked
/// unlike the rest of the phone. This hands the app the font the phone itself
/// writes Arabic with, read from the phone each time and kept nowhere.
final class MalaabFont: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "malaab/font", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(MalaabFont(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "load" else {
      result(FlutterMethodNotImplemented)
      return
    }
    let system = UIFont.systemFont(ofSize: 14)
    DispatchQueue.global(qos: .userInitiated).async {
      let arabic = MalaabFont.arabic(in: system)
      DispatchQueue.main.async {
        guard let arabic = arabic else {
          result(nil)
          return
        }
        result(["family": system.familyName, "arabic": FlutterStandardTypedData(bytes: arabic)])
      }
    }
  }

  /// The font CoreText writes Arabic with inside [system], as a font file.
  private static func arabic(in system: UIFont) -> Foundation.Data? {
    let sample = "الملعب" as CFString
    let font = CTFontCreateForString(system as CTFont, sample, CFRange(location: 0, length: CFStringGetLength(sample)))
    guard let tags = CTFontCopyAvailableTables(font, []) else { return nil }
    var tables = [(tag: UInt32, data: Foundation.Data)]()
    for i in 0..<CFArrayGetCount(tags) {
      // The array holds the tags themselves, not objects.
      let tag = UInt32(truncatingIfNeeded: UInt(bitPattern: CFArrayGetValueAtIndex(tags, i)))
      if let data = CTFontCopyTable(font, tag, []) { tables.append((tag, data as Foundation.Data)) }
    }
    guard !tables.isEmpty, tables.count < 4096 else { return nil }
    return fontFile(tables.sorted { $0.tag < $1.tag })
  }

  /// A font file (sfnt) made of its [tables], sorted by tag.
  private static func fontFile(_ tables: [(tag: UInt32, data: Foundation.Data)]) -> Foundation.Data {
    func padded(_ length: Int) -> Int { (length + 3) & ~3 }
    var header = Foundation.Data()
    func put16(_ value: Int) { header.append(contentsOf: [UInt8(value >> 8 & 0xff), UInt8(value & 0xff)]) }
    func put32(_ value: UInt32) { for shift in [24, 16, 8, 0] as [UInt32] { header.append(UInt8(value >> shift & 0xff)) } }

    let count = tables.count
    var power = 1
    var log = 0
    while power * 2 <= count {
      power *= 2
      log += 1
    }
    let cff = tables.contains { $0.tag == 0x4346_4620 || $0.tag == 0x4346_4632 }  // «CFF » or «CFF2»
    put32(cff ? 0x4F54_544F : 0x0001_0000)
    put16(count)
    put16(power * 16)
    put16(log)
    put16(count * 16 - power * 16)

    var offset = 12 + count * 16
    for table in tables {
      put32(table.tag)
      put32(checksum(table.data))
      put32(UInt32(offset))
      put32(UInt32(table.data.count))
      offset += padded(table.data.count)
    }
    var file = header
    file.reserveCapacity(offset)
    for table in tables {
      file.append(table.data)
      file.append(contentsOf: [UInt8](repeating: 0, count: padded(table.data.count) - table.data.count))
    }
    return file
  }

  private static func checksum(_ data: Foundation.Data) -> UInt32 {
    data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
      var sum: UInt32 = 0
      var i = 0
      while i < bytes.count {
        var word: UInt32 = 0
        for j in 0..<4 { word = word << 8 | (i + j < bytes.count ? UInt32(bytes[i + j]) : 0) }
        sum = sum &+ word
        i += 4
      }
      return sum
    }
  }
}

/// The opening's kick (the channel «malaab/opening»): a system sound, so it is
/// silent when the iPhone is, and any music goes on.
final class MalaabOpening: NSObject, FlutterPlugin {
  private let assetKey: (String) -> String
  private var kick: SystemSoundID = 0

  init(assetKey: @escaping (String) -> String) {
    self.assetKey = assetKey
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "malaab/opening", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(MalaabOpening(assetKey: { registrar.lookupKey(forAsset: $0) }), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "load":
      if kick == 0, let asset = call.arguments as? String,
         let url = Bundle.main.url(forResource: assetKey(asset), withExtension: nil) {
        AudioServicesCreateSystemSoundID(url as CFURL, &kick)
      }
    case "play":
      let sound = kick
      kick = 0
      if sound != 0 {
        AudioServicesPlaySystemSoundWithCompletion(sound) { AudioServicesDisposeSystemSoundID(sound) }
      }
    default:
      result(FlutterMethodNotImplemented)
      return
    }
    result(nil)
  }
}

/// The home-screen widget's next match (the channel «malaab/widget»), left
/// where the widget can read it on this install (see WidgetStore), then the
/// widget redrawn.
final class MalaabWidget: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "malaab/widget", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(MalaabWidget(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "save", let raw = call.arguments as? [String: Any] else {
      result(FlutterMethodNotImplemented)
      return
    }
    var values = [String: String]()
    for (key, value) in raw {
      if let text = value as? String { values[key] = text }
    }
    DispatchQueue.global(qos: .utility).async {
      let saved = WidgetStore.save(values)
      DispatchQueue.main.async {
        WidgetCenter.shared.reloadAllTimelines()
        result(saved)
      }
    }
  }
}

/// Where the app leaves the widget its next match, and the widget reads it.
/// The App Group, when the install grants it (Xcode, AltStore). An install
/// re-signed with a certificate (ESign, Scarlet) grants no App Group, and
/// UserDefaults(suiteName:) then quietly keeps what is written to the app
/// alone: the widget stayed empty. Such an install does share the
/// certificate team's keychain between the app and its widget, so the match
/// is left there too.
enum WidgetStore {
  static let appGroup = "group.com.almalab.app"
  private static let service = "com.almalab.widget"
  private static let account = "next_match"

  /// The install's provisioning profile (embedded.mobileprovision: a signed
  /// wrapper around a property list), or nil (the simulator, the App Store).
  private static func provision() -> [String: Any]? {
    guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
      let data = try? Foundation.Data(contentsOf: url),
      let start = data.range(of: Foundation.Data("<?xml".utf8)),
      let end = data.range(of: Foundation.Data("</plist>".utf8), in: start.lowerBound..<data.endIndex)
    else { return nil }
    let plist = data.subdata(in: start.lowerBound..<end.upperBound)
    return (try? PropertyListSerialization.propertyList(from: plist, options: [], format: nil)) as? [String: Any]
  }

  /// The App Groups this install really has: the app's own, and any its
  /// profile grants under another name (re-signing tools rename them).
  static func groups() -> [String] {
    var names = [appGroup]
    if let entitlements = provision()?["Entitlements"] as? [String: Any],
      let granted = entitlements["com.apple.security.application-groups"] as? [String]
    {
      names += granted.filter { !$0.contains("*") && $0 != appGroup }
    }
    return names.filter { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil }
  }

  /// The certificate's team: from the profile, or from the keychain, whose
  /// default group for this app starts with it.
  private static func team() -> String? {
    if let profile = provision() {
      if let id = (profile["TeamIdentifier"] as? [String])?.first, !id.isEmpty { return id }
      if let id = (profile["ApplicationIdentifierPrefix"] as? [String])?.first, !id.isEmpty { return id }
    }
    let probe: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "com.almalab.team",
      kSecAttrAccount as String: "probe",
    ]
    var found: CFTypeRef?
    var read = probe
    read[kSecReturnAttributes as String] = true
    var status = SecItemCopyMatching(read as CFDictionary, &found)
    if status == errSecItemNotFound {
      var add = probe
      add[kSecValueData as String] = Foundation.Data()
      add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
      SecItemAdd(add as CFDictionary, nil)
      status = SecItemCopyMatching(read as CFDictionary, &found)
    }
    guard status == errSecSuccess, let attributes = found as? [String: Any],
      let group = attributes[kSecAttrAccessGroup as String] as? String,
      let prefix = group.split(separator: ".").first
    else { return nil }
    return String(prefix)
  }

  /// The keychain group the app and the widget share: the team's (a
  /// certificate's profile grants the team's whole keychain, "TEAM.*").
  private static func keychainGroup() -> String? {
    team().map { "\($0).com.almalab.shared" }
  }

  private static func query(_ group: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecAttrAccessGroup as String: group,
    ]
  }

  /// The app: the match ([values], empty for none) in every place the
  /// widget may read. True when at least one place took it.
  @discardableResult
  static func save(_ values: [String: String]) -> Bool {
    var saved = false
    for group in groups() {
      guard let defaults = UserDefaults(suiteName: group) else { continue }
      for key in keys {
        if let value = values[key] { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
      }
      saved = true
    }
    if let group = keychainGroup(), let data = try? JSONSerialization.data(withJSONObject: values) {
      let item = query(group)
      let change: [String: Any] = [
        kSecValueData as String: data,
        kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
      ]
      var status = SecItemUpdate(item as CFDictionary, change as CFDictionary)
      if status == errSecItemNotFound {
        let added = item.merging(change) { _, new in new }
        status = SecItemAdd(added as CFDictionary, nil)
      }
      if status == errSecSuccess { saved = true }
    }
    return saved
  }

  /// The widget: what the app last left, from the App Group, else the keychain.
  static func load() -> [String: String]? {
    for group in groups() {
      guard let defaults = UserDefaults(suiteName: group), defaults.string(forKey: "match_id") != nil else { continue }
      var values = [String: String]()
      for key in keys { if let v = defaults.string(forKey: key) { values[key] = v } }
      return values
    }
    guard let group = keychainGroup() else { return nil }
    var read = query(group)
    read[kSecReturnData as String] = true
    read[kSecMatchLimit as String] = kSecMatchLimitOne
    var found: CFTypeRef?
    guard SecItemCopyMatching(read as CFDictionary, &found) == errSecSuccess, let data = found as? Foundation.Data else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: String]
  }

  static let keys = [
    "match_id", "match_title", "match_date", "match_time", "match_place", "match_players", "match_starts", "match_ends",
  ]
}
