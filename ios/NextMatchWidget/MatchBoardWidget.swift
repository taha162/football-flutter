//  How the match looks on the lock screen and in the Dynamic Island: a
//  countdown before kick-off, then the clock and the score. The phone runs
//  both clocks by itself; the site sends the goals.

import ActivityKit
import SwiftUI
import WidgetKit

private let lime = Color(red: 184.0 / 255, green: 242.0 / 255, blue: 63.0 / 255)
private let nightTop = Color(red: 15.0 / 255, green: 58.0 / 255, blue: 31.0 / 255)
private let night = Color(red: 6.0 / 255, green: 18.0 / 255, blue: 11.0 / 255)
private let pale = Color.white.opacity(0.72)

@available(iOS 16.2, *)
private typealias BoardState = MatchBoardAttributes.ContentState

private enum Phase { case before, playing, over, cancelled }

@available(iOS 16.2, *)
extension MatchBoardAttributes.ContentState {
  /// `stale`: the system says kick-off has come, before any word from the site.
  fileprivate func phase(stale: Bool) -> Phase {
    if phase == "cancelled" { return .cancelled }
    if phase == "over" { return .over }
    return stale || starts <= Date() ? .playing : .before
  }

  fileprivate var score: (home: Int, away: Int)? {
    guard let homeScore, let awayScore else { return nil }
    return (homeScore, awayScore)
  }

  fileprivate var homeName: String { home ?? "الفريق الأول" }
  fileprivate var awayName: String { away ?? "الفريق الثاني" }

  /// 8:00 م, in Baghdad, with the figures the app uses.
  fileprivate var kickOff: String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Baghdad") ?? .current
    let at = calendar.dateComponents([.hour, .minute], from: starts)
    let hour = at.hour ?? 0
    return "\(hour % 12 == 0 ? 12 : hour % 12):\(String(format: "%02d", at.minute ?? 0)) \(hour < 12 ? "ص" : "م")"
  }

  /// Read aloud as one sentence.
  fileprivate func spoken(_ phase: Phase) -> String {
    switch phase {
    case .cancelled: return "\(title)، أُلغيت المباراة"
    case .before: return "\(title)، تبدأ الساعة \(kickOff)"
    case .playing, .over:
      let state = phase == .over ? "انتهت المباراة" : "المباراة الآن"
      guard let score else { return "\(title)، \(state)" }
      return "\(state)، \(homeName) \(score.home)، \(awayName) \(score.away)"
    }
  }
}

/// A clock the phone runs: down to kick-off, or up from it to full time.
@available(iOS 16.2, *)
private struct BoardClock: View {
  let state: BoardState
  let phase: Phase
  var size: CGFloat = 17
  /// The clock takes all the width it is given: which end its figures keep to.
  var side: TextAlignment = .center

  var body: some View {
    Group {
      if phase == .before {
        Text(timerInterval: min(Date(), state.starts)...state.starts, countsDown: true)
      } else {
        // 72:05, as on a match clock, not 1:12:05.
        Text(timerInterval: state.starts...state.ends, countsDown: false, showsHours: false)
      }
    }
    .font(.system(size: size, weight: .bold))
    .fontWidth(.condensed)
    .monospacedDigit()
    .foregroundColor(lime)
    .lineLimit(1)
    .minimumScaleFactor(0.6)
    .multilineTextAlignment(side)
    // The same figures as the rest of the app.
    .environment(\.locale, Locale(identifier: "en_US_POSIX"))
    .environment(\.layoutDirection, .leftToRight)
  }
}

/// One side's goals.
private struct Goals: View {
  let count: Int
  let leads: Bool
  var size: CGFloat

  var body: some View {
    Text(verbatim: "\(count)")
      .font(.system(size: size, weight: .heavy))
      .fontWidth(.condensed)
      .monospacedDigit()
      .foregroundColor(leads ? lime : .white)
      .contentTransition(.numericText())
  }
}

private struct Dash: View {
  var width: CGFloat = 10

  var body: some View {
    Capsule().fill(Color.white.opacity(0.4)).frame(width: width, height: 3)
  }
}

/// Both scores on one line, the first team on the right as in the app.
private struct ScoreLine: View {
  let score: (home: Int, away: Int)
  var size: CGFloat

  var body: some View {
    HStack(spacing: 5) {
      Goals(count: score.home, leads: score.home > score.away, size: size)
      Dash(width: 6)
      Goals(count: score.away, leads: score.away > score.home, size: size)
    }
  }
}

/// The pitch at night: the centre circle and the halfway line, faint.
private struct NightPitch: View {
  var body: some View {
    ZStack {
      LinearGradient(colors: [nightTop, night], startPoint: .top, endPoint: .bottom)
      GeometryReader { box in
        Path { p in
          p.move(to: CGPoint(x: box.size.width / 2, y: 0))
          p.addLine(to: CGPoint(x: box.size.width / 2, y: box.size.height))
        }
        .stroke(Color.white.opacity(0.06), lineWidth: 1.5)
        Circle()
          .stroke(Color.white.opacity(0.06), lineWidth: 1.5)
          .frame(width: 108, height: 108)
          .position(x: box.size.width / 2, y: box.size.height / 2)
      }
    }
  }
}

@available(iOS 16.2, *)
private struct Players: View {
  let state: BoardState

  var body: some View {
    Label {
      Text(verbatim: "\(state.players)/\(state.total)").monospacedDigit()
    } icon: {
      Image(systemName: "person.2.fill")
    }
    .font(.caption2.weight(.bold))
    .foregroundColor(.black)
    .padding(.horizontal, 8)
    .padding(.vertical, 3)
    .background(Capsule().fill(lime))
  }
}

/// The lock screen.
@available(iOS 16.2, *)
private struct BoardView: View {
  let state: BoardState
  let phase: Phase

  var body: some View {
    VStack(spacing: 10) {
      HStack(spacing: 6) {
        Image(systemName: "soccerball").font(.caption.weight(.bold)).foregroundColor(lime)
        Text(state.title).font(.subheadline.weight(.bold)).foregroundColor(.white).lineLimit(1)
        Spacer(minLength: 8)
        if let place = state.place, !place.isEmpty {
          Text(place).font(.caption).foregroundColor(pale).lineLimit(1)
        }
      }
      if phase == .cancelled {
        Text("أُلغيت المباراة").font(.title3.weight(.heavy)).foregroundColor(.white).padding(.vertical, 8)
      } else if phase != .before, let score = state.score {
        HStack(alignment: .center, spacing: 8) {
          team(state.homeName)
          Goals(count: score.home, leads: score.home > score.away, size: 46)
          VStack(spacing: 5) {
            Dash(width: 12)
            if phase == .over {
              Text("انتهت").font(.caption.weight(.bold)).foregroundColor(lime)
            } else {
              BoardClock(state: state, phase: phase, size: 15).frame(width: 62)
            }
          }
          Goals(count: score.away, leads: score.away > score.home, size: 46)
          team(state.awayName)
        }
      } else {
        HStack(alignment: .center, spacing: 12) {
          VStack(alignment: .leading, spacing: 2) {
            Text(phase == .before ? "تبدأ بعد" : phase == .over ? "انتهت المباراة" : "المباراة الآن")
              .font(.caption.weight(.semibold)).foregroundColor(pale)
            if phase != .over {
              // Its figures run left to right, so the page's start is their end.
              BoardClock(state: state, phase: phase, size: 42, side: .trailing)
                .frame(maxWidth: 170, alignment: .leading)
            }
          }
          Spacer(minLength: 0)
          VStack(alignment: .trailing, spacing: 6) {
            Text(state.kickOff).font(.headline.weight(.heavy)).foregroundColor(.white)
            Players(state: state)
          }
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 14)
    .background(NightPitch())
    .environment(\.layoutDirection, .rightToLeft)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(state.spoken(phase))
  }

  private func team(_ name: String) -> some View {
    Text(name)
      .font(.caption.weight(.semibold))
      .foregroundColor(pale)
      .multilineTextAlignment(.center)
      .lineLimit(2)
      .minimumScaleFactor(0.8)
      .frame(maxWidth: .infinity)
  }
}

@available(iOS 16.2, *)
struct MatchBoardWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: MatchBoardAttributes.self) { context in
      BoardView(state: context.state, phase: context.state.phase(stale: context.isStale))
        .activityBackgroundTint(night)
        .activitySystemActionForegroundColor(.white)
        .widgetURL(link(context.attributes))
    } dynamicIsland: { context in
      let state = context.state
      let phase = state.phase(stale: context.isStale)
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          side(state.homeName, state.score?.home, leads: (state.score?.home ?? 0) > (state.score?.away ?? 0), shown: phase != .before && phase != .cancelled)
        }
        DynamicIslandExpandedRegion(.trailing) {
          side(state.awayName, state.score?.away, leads: (state.score?.away ?? 0) > (state.score?.home ?? 0), shown: phase != .before && phase != .cancelled)
        }
        DynamicIslandExpandedRegion(.center) {
          VStack(spacing: 2) {
            switch phase {
            case .cancelled: Text("أُلغيت المباراة").font(.headline.weight(.heavy)).foregroundColor(.white)
            case .over: Text("انتهت").font(.headline.weight(.heavy)).foregroundColor(lime)
            case .before:
              Text("تبدأ بعد").font(.caption2.weight(.semibold)).foregroundColor(pale)
              BoardClock(state: state, phase: phase, size: 32)
            case .playing: BoardClock(state: state, phase: phase, size: 24)
            }
          }
          .environment(\.layoutDirection, .rightToLeft)
        }
        DynamicIslandExpandedRegion(.bottom) {
          HStack(spacing: 8) {
            Text(state.title).font(.caption.weight(.semibold)).foregroundColor(.white).lineLimit(1)
            Spacer(minLength: 4)
            if phase == .before {
              Players(state: state)
            } else if let place = state.place {
              Text(place).font(.caption2).foregroundColor(pale).lineLimit(1)
            }
          }
          .environment(\.layoutDirection, .rightToLeft)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(state.spoken(phase))
        }
      } compactLeading: {
        Image(systemName: "soccerball").foregroundColor(lime).accessibilityHidden(true)
      } compactTrailing: {
        compact(state, phase).accessibilityLabel(state.spoken(phase))
      } minimal: {
        if let score = state.score, phase == .playing || phase == .over {
          ScoreLine(score: score, size: 13)
            .minimumScaleFactor(0.6)
            .environment(\.layoutDirection, .rightToLeft)
            .accessibilityLabel(state.spoken(phase))
        } else {
          Image(systemName: "soccerball").foregroundColor(lime).accessibilityLabel(state.spoken(phase))
        }
      }
      .widgetURL(link(context.attributes))
      .keylineTint(lime)
    }
  }

  @ViewBuilder private func compact(_ state: MatchBoardAttributes.ContentState, _ phase: Phase) -> some View {
    if let score = state.score, phase == .playing || phase == .over {
      ScoreLine(score: score, size: 16).environment(\.layoutDirection, .rightToLeft)
    } else if phase == .before || phase == .playing {
      BoardClock(state: state, phase: phase, size: 15).frame(width: 52)
    } else {
      Image(systemName: phase == .cancelled ? "xmark" : "flag.checkered").foregroundColor(.white)
    }
  }

  @ViewBuilder private func side(_ name: String, _ goals: Int?, leads: Bool, shown: Bool) -> some View {
    if shown, let goals {
      VStack(spacing: 0) {
        Goals(count: goals, leads: leads, size: 38)
        Text(name).font(.caption2.weight(.semibold)).foregroundColor(pale).lineLimit(1).minimumScaleFactor(0.7)
      }
      .frame(maxWidth: 96)
    }
  }

  private func link(_ attributes: MatchBoardAttributes) -> URL? {
    var parts = URLComponents()
    parts.scheme = "almalab"
    parts.host = "match"
    parts.queryItems = [URLQueryItem(name: "id", value: attributes.matchId), URLQueryItem(name: "homeWidget", value: nil)]
    return parts.url
  }
}
