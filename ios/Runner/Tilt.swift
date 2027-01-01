//  How the phone is held (the channel «malaab/tilt»), for the shine on the
//  player's card: the direction of gravity, sideways and towards the member,
//  -1 to 1, sixty times a second while the card is on the screen. It needs no
//  permission and is kept nowhere.

import CoreMotion
import Flutter

final class MalaabTilt: NSObject, FlutterPlugin, FlutterStreamHandler {
  private let motion = CMMotionManager()

  static func register(with registrar: FlutterPluginRegistrar) {
    FlutterEventChannel(name: "malaab/tilt", binaryMessenger: registrar.messenger()).setStreamHandler(MalaabTilt())
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    guard motion.isDeviceMotionAvailable else { return nil }
    motion.deviceMotionUpdateInterval = 1.0 / 60
    motion.startDeviceMotionUpdates(to: .main) { data, _ in
      guard let gravity = data?.gravity else { return }
      events([gravity.x, -gravity.y])
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    motion.stopDeviceMotionUpdates()
    return nil
  }
}
