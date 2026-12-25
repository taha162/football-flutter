//  Runs for a moment when a notification arrives, before it shows, with the
//  app closed too (the site marks these notifications "mutable-content"):
//  - its picture (`image`, the admins' notifications to everyone) is fetched
//    and attached: an iPhone shows none otherwise;
//  - a message's receipt (`received`, a signed address of the site) is called,
//    so the sender sees two ticks the moment the message reaches this phone.
//  Whatever fails, the notification shows as it came.

import Foundation
import ImageIO
import UniformTypeIdentifiers
import UserNotifications

final class NotificationService: UNNotificationServiceExtension {
  private let lock = NSLock()
  private var show: ((UNNotificationContent) -> Void)?
  private var content = UNMutableNotificationContent()

  override func didReceive(
    _ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
  ) {
    guard let copy = request.content.mutableCopy() as? UNMutableNotificationContent else {
      contentHandler(request.content)
      return
    }
    content = copy
    show = contentHandler
    let info = request.content.userInfo
    let work = DispatchGroup()

    if let url = Self.address(info["received"]) {
      var post = URLRequest(url: url, timeoutInterval: 6)
      post.httpMethod = "POST"
      work.enter()
      URLSession.shared.dataTask(with: post) { _, _, _ in work.leave() }.resume()
    }

    if let url = Self.address(info["image"]) {
      work.enter()
      URLSession.shared.downloadTask(with: URLRequest(url: url, timeoutInterval: 20)) { file, _, _ in
        if let file = file, let picture = Self.attachment(file) {
          self.lock.lock()
          self.content.attachments = [picture]
          self.lock.unlock()
        }
        work.leave()
      }.resume()
    }

    work.notify(queue: .global()) { self.finish() }
  }

  /// iOS is about to stop this: the notification shows with what there is.
  override func serviceExtensionTimeWillExpire() {
    finish()
  }

  /// Once, whoever comes first: the work done, or the time over.
  private func finish() {
    lock.lock()
    let handler = show
    show = nil
    let ready = content
    lock.unlock()
    handler?(ready)
  }

  private static func address(_ value: Any?) -> URL? {
    guard let text = value as? String, let url = URL(string: text), url.scheme == "https" else { return nil }
    return url
  }

  /// The picture as a JPEG or PNG of at most 1200 pixels a side: a
  /// notification takes no WebP, and this process has little memory.
  private static func attachment(_ file: URL) -> UNNotificationAttachment? {
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
    let size: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: 1200,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, size as CFDictionary) else { return nil }
    let type: UTType = CGImageSourceGetType(source) as String? == UTType.png.identifier ? .png : .jpeg
    let out = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
      .appendingPathExtension(type == .png ? "png" : "jpg")
    guard let writer = CGImageDestinationCreateWithURL(out as CFURL, type.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    guard CGImageDestinationFinalize(writer) else { return nil }
    return try? UNNotificationAttachment(identifier: "picture", url: out)
  }
}
