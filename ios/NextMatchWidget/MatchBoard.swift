//  The match on the lock screen and in the Dynamic Island (a Live Activity):
//  what it is made of. Compiled into the app, which puts it up, and into the
//  widget extension, which draws it. The site writes the same names in its
//  pushes (src/lib/push/apns.ts, private.match_board_state in migration 0073):
//  change them together.

import ActivityKit
import Foundation

@available(iOS 16.2, *)
struct MatchBoardAttributes: ActivityAttributes {
  /// Where the match stands. Times are seconds since 1970, as the site sends them.
  struct ContentState: Codable, Hashable {
    var title: String
    var place: String?
    var home: String?
    var away: String?
    var startsAt: Double
    var endsAt: Double
    var players: Int
    var total: Int
    /// Absent while nobody keeps the score: none is shown then.
    var homeScore: Int?
    var awayScore: Int?
    /// on, over or cancelled.
    var phase: String

    var starts: Date { Date(timeIntervalSince1970: startsAt) }
    var ends: Date { Date(timeIntervalSince1970: max(endsAt, startsAt + 60)) }

    /// When the board draws itself again with no word from the site: at
    /// kick-off the countdown becomes the clock.
    var staleDate: Date { starts > Date() ? starts : ends.addingTimeInterval(45 * 60) }
  }

  var matchId: String
  /// This board's own key, and where its address (its push token) is handed over with it.
  var key: String
  var report: String
}
