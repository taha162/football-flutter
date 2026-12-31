//  Puts the match on the lock screen and in the Dynamic Island, and hands the
//  site each board's address (its push token), so goals reach it with the app
//  closed. The channel «malaab/board» is the app's side of it
//  (lib/core/match_board.dart); the watching starts with the app itself, also
//  when the system wakes it for a board the site put up (iOS 17.2 and later).

import ActivityKit
import Flutter
import UIKit

final class MalaabBoard: NSObject, FlutterPlugin {
  fileprivate static var channel: FlutterMethodChannel?

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "malaab/board", binaryMessenger: registrar.messenger())
    self.channel = channel
    registrar.addMethodCallDelegate(MalaabBoard(), channel: channel)
  }

  /// From the app's launch, with or without its screens.
  static func watch() {
    if #available(iOS 16.2, *) { MatchBoards.watchAll() }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard #available(iOS 16.2, *) else {
      result(call.method == "supported" ? false : nil)
      return
    }
    let args = call.arguments as? [String: Any]
    let matchId = args?["matchId"] as? String ?? ""
    switch call.method {
    case "supported":
      result(ActivityAuthorizationInfo().areActivitiesEnabled)
    case "active":
      result(MatchBoards.up().map { $0.attributes.matchId })
    case "dismissed":
      result(MatchBoards.dismissed)
    case "starter":
      result(UserDefaults.standard.string(forKey: MatchBoards.starterKey))
    case "show":
      guard let key = args?["key"] as? String, let report = args?["report"] as? String, let state = args?["state"] as? String, !matchId.isEmpty else {
        result(false)
        return
      }
      result(MatchBoards.show(MatchBoardAttributes(matchId: matchId, key: key, report: report), state: state))
    case "end":
      Task { @MainActor in
        await MatchBoards.end(matchId.isEmpty ? nil : matchId)
        result(nil)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

@available(iOS 16.2, *)
private enum MatchBoards {
  typealias Board = Activity<MatchBoardAttributes>

  static let starterKey = "malaab.board.starter"
  private static let dismissedKey = "malaab.board.dismissed"
  @MainActor private static var watched = Set<String>()
  private static var started = false

  /// The boards on the screen now.
  static func up() -> [Board] {
    Board.activities.filter { $0.activityState == .active || $0.activityState == .stale }
  }

  /// Matches whose board has gone (taken down by its owner, or over): not put up again by itself.
  static var dismissed: [String] { UserDefaults.standard.stringArray(forKey: dismissedKey) ?? [] }

  private static func remember(_ matchId: String) {
    var ids = dismissed.filter { $0 != matchId }
    ids.append(matchId)
    UserDefaults.standard.set(Array(ids.suffix(30)), forKey: dismissedKey)
  }

  static func show(_ attributes: MatchBoardAttributes, state: String) -> Bool {
    guard ActivityAuthorizationInfo().areActivitiesEnabled,
      let data = state.data(using: .utf8),
      let content = try? JSONDecoder().decode(MatchBoardAttributes.ContentState.self, from: data)
    else { return false }
    if up().contains(where: { $0.attributes.matchId == attributes.matchId }) { return true }
    do {
      let board = try Board.request(
        attributes: attributes, content: ActivityContent(state: content, staleDate: content.staleDate), pushType: .token)
      Task { @MainActor in watch(board) }
      return true
    } catch {
      NSLog("match board: \(error.localizedDescription)")
      return false
    }
  }

  /// One match's board, or every board (signing out).
  static func end(_ matchId: String?) async {
    for board in Board.activities where matchId == nil || board.attributes.matchId == matchId {
      await board.end(nil, dismissalPolicy: .immediate)
    }
  }

  static func watchAll() {
    guard !started else { return }
    started = true
    Task { @MainActor in
      for board in Board.activities { watch(board) }
    }
    // A board put up from now on, by the app or by the site.
    Task {
      for await board in Board.activityUpdates { await watch(board) }
    }
    if #available(iOS 17.2, *) {
      // This phone's own address for putting a board up with the app closed.
      Task {
        for await data in Board.pushToStartTokenUpdates {
          let token = hex(data)
          UserDefaults.standard.set(token, forKey: starterKey)
          await MainActor.run { MalaabBoard.channel?.invokeMethod("starter", arguments: token) }
        }
      }
    }
  }

  @MainActor private static func watch(_ board: Board) {
    guard watched.insert(board.id).inserted else { return }
    Task {
      for await data in board.pushTokenUpdates { await handOver(hex(data), of: board.attributes) }
    }
    Task {
      for await state in board.activityStateUpdates where state == .dismissed {
        remember(board.attributes.matchId)
      }
    }
  }

  private static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

  /// Tells the site where this board is reached. The key is the board's own:
  /// no sign-in goes with it, so it works while the app is closed.
  private static func handOver(_ token: String, of attributes: MatchBoardAttributes) async {
    guard let url = URL(string: attributes.report), url.scheme == "https",
      let body = try? JSONSerialization.data(withJSONObject: ["key": attributes.key, "token": token])
    else { return }
    let work = await MainActor.run { UIApplication.shared.beginBackgroundTask(withName: "match board") }
    var request = URLRequest(url: url, timeoutInterval: 15)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = body
    for pause in [0, 3, 8] as [UInt64] {
      if pause > 0 { try? await Task.sleep(nanoseconds: pause * 1_000_000_000) }
      if let (_, answer) = try? await URLSession.shared.data(for: request), let status = (answer as? HTTPURLResponse)?.statusCode,
        status < 500, status != 429
      {
        break
      }
    }
    await MainActor.run { UIApplication.shared.endBackgroundTask(work) }
  }
}
