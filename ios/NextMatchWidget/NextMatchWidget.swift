//  The home-screen and lock-screen widget: the member's next match, written
//  by the app (lib/core/home_widget_sync.dart) into the shared App Group, or
//  the team's shared keychain where the install has no App Group (see
//  WidgetStore below, the same as in the app's AppDelegate.swift).
//  A tap opens that match. On iOS 26 the system draws it as Liquid Glass in
//  the clear and tinted home-screen styles; the parts marked accentable keep
//  their emphasis there. The extension needs iOS 16 (lock-screen widgets);
//  the app itself still runs on iOS 15.

import Security
import SwiftUI
import WidgetKit

private let lime = Color(red: 184.0 / 255, green: 242.0 / 255, blue: 63.0 / 255)
private let pitch = Color(red: 47.0 / 255, green: 138.0 / 255, blue: 76.0 / 255)
private let pitchDeep = Color(red: 29.0 / 255, green: 94.0 / 255, blue: 50.0 / 255)

struct NextMatch {
  let id: String
  let title: String
  let date: String
  let time: String
  let place: String
  let players: String
  let starts: Date
  let ends: Date

  var link: URL? {
    var parts = URLComponents()
    parts.scheme = "almalab"
    parts.host = "match"
    parts.queryItems = [URLQueryItem(name: "id", value: id), URLQueryItem(name: "homeWidget", value: nil)]
    return parts.url
  }

  /// What the app last wrote, or nothing (signed out, no match, or an
  /// install where neither the App Group nor the keychain is shared).
  static func stored() -> NextMatch? {
    guard let data = WidgetStore.load(),
      let id = data["match_id"], !id.isEmpty,
      let starts = data["match_starts"].flatMap(Double.init),
      let ends = data["match_ends"].flatMap(Double.init)
    else { return nil }
    return NextMatch(
      id: id,
      title: data["match_title"] ?? "مباراة",
      date: data["match_date"] ?? "",
      time: data["match_time"] ?? "",
      place: data["match_place"] ?? "",
      players: data["match_players"] ?? "",
      starts: Date(timeIntervalSince1970: starts / 1000),
      ends: Date(timeIntervalSince1970: ends / 1000))
  }

  static let sample = NextMatch(
    id: "", title: "مباراة الخميس", date: "الخميس 31/12/2026", time: "8:00 م",
    place: "ملعب الشعب، بغداد", players: "8/10",
    starts: Date().addingTimeInterval(3 * 3600), ends: Date().addingTimeInterval(5 * 3600))
}

struct MatchEntry: TimelineEntry {
  let date: Date
  let match: NextMatch?
}

struct Provider: TimelineProvider {
  func placeholder(in context: Context) -> MatchEntry {
    MatchEntry(date: Date(), match: .sample)
  }

  func getSnapshot(in context: Context, completion: @escaping (MatchEntry) -> Void) {
    let match = NextMatch.stored()
    completion(MatchEntry(date: Date(), match: match ?? (context.isPreview ? .sample : nil)))
  }

  /// The match until it ends, then the empty state, without waiting for
  /// the app to be opened again.
  func getTimeline(in context: Context, completion: @escaping (Timeline<MatchEntry>) -> Void) {
    let now = Date()
    guard let match = NextMatch.stored(), match.ends > now else {
      completion(Timeline(entries: [MatchEntry(date: now, match: nil)], policy: .never))
      return
    }
    completion(
      Timeline(
        entries: [MatchEntry(date: now, match: match), MatchEntry(date: match.ends, match: nil)],
        policy: .never))
  }
}

/// The pitch: deep green, a faint halfway line and centre circle.
struct PitchBackground: View {
  var body: some View {
    ZStack {
      LinearGradient(colors: [pitchDeep, pitch], startPoint: .topLeading, endPoint: .bottomTrailing)
      GeometryReader { box in
        let side = min(box.size.width, box.size.height)
        Path { p in
          p.move(to: CGPoint(x: box.size.width / 2, y: 0))
          p.addLine(to: CGPoint(x: box.size.width / 2, y: box.size.height))
        }
        .stroke(Color.white.opacity(0.07), lineWidth: 1.5)
        Circle()
          .stroke(Color.white.opacity(0.07), lineWidth: 1.5)
          .frame(width: side * 0.55, height: side * 0.55)
          .position(x: box.size.width / 2, y: box.size.height / 2)
      }
    }
  }
}

struct Countdown: View {
  let match: NextMatch

  var body: some View {
    if match.starts > Date() {
      (Text("بعد ") + Text(match.starts, style: .relative))
        .font(.caption2.weight(.semibold))
        .monospacedDigit()
    } else {
      Text("بدأت الآن").font(.caption2.weight(.semibold))
    }
  }
}

struct PlayersChip: View {
  let players: String

  var body: some View {
    Label(players, systemImage: "person.2.fill")
      .font(.caption2.weight(.bold))
      .foregroundColor(.black)
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background(Capsule().fill(lime))
      .widgetAccentable()
  }
}

struct NoMatchView: View {
  var body: some View {
    VStack(spacing: 4) {
      Image(systemName: "soccerball").font(.title2).foregroundColor(lime).widgetAccentable().accessibilityHidden(true)
      Text("لا مباريات قادمة").font(.subheadline.weight(.bold)).foregroundColor(.white)
      Text("اضغط للبحث عن مباراة").font(.caption2).foregroundColor(.white.opacity(0.75))
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

struct SmallView: View {
  let match: NextMatch

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      Text("مباراتك القادمة").font(.caption2.weight(.bold)).foregroundColor(lime).widgetAccentable()
      Text(match.title).font(.headline).foregroundColor(.white).lineLimit(2)
      Text(match.date).font(.caption).foregroundColor(.white.opacity(0.85)).lineLimit(1)
      Text(match.time).font(.title3.weight(.heavy)).foregroundColor(.white).minimumScaleFactor(0.7)
      Spacer(minLength: 0)
      HStack {
        PlayersChip(players: match.players)
        Spacer(minLength: 0)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

struct MediumView: View {
  let match: NextMatch

  var body: some View {
    HStack(spacing: 14) {
      VStack(alignment: .leading, spacing: 4) {
        Text("مباراتك القادمة").font(.caption.weight(.bold)).foregroundColor(lime).widgetAccentable()
        Text(match.title).font(.headline).foregroundColor(.white).lineLimit(2)
        if !match.place.isEmpty {
          Label(match.place, systemImage: "mappin.and.ellipse")
            .font(.caption).foregroundColor(.white.opacity(0.8)).lineLimit(1)
        }
        Spacer(minLength: 0)
        PlayersChip(players: match.players)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      // The kick-off board: time, day, countdown.
      VStack(spacing: 2) {
        Text(match.time).font(.title.weight(.heavy)).foregroundColor(.white)
          .minimumScaleFactor(0.6).lineLimit(1)
        Text(match.date).font(.caption2).foregroundColor(.white.opacity(0.85)).lineLimit(1)
          .minimumScaleFactor(0.8)
        Countdown(match: match).foregroundColor(lime).widgetAccentable()
      }
      // The countdown takes the whole width, whatever it says: centred inside it.
      .multilineTextAlignment(.center)
      .padding(10)
      .frame(width: 118)
      .frame(maxHeight: .infinity)
      .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.22)))
    }
  }
}

struct LockScreenView: View {
  let entry: MatchEntry
  let family: WidgetFamily

  var body: some View {
    switch family {
    case .accessoryInline:
      if let m = entry.match {
        Text("⚽︎ \(m.time) · \(m.title)")
      } else {
        Text("لا مباريات قادمة")
      }
    case .accessoryCircular:
      ZStack {
        AccessoryWidgetBackground()
        if let m = entry.match {
          VStack(spacing: 0) {
            Image(systemName: "soccerball").font(.caption).accessibilityHidden(true)
            Text(m.time.components(separatedBy: " ").first ?? m.time)
              .font(.footnote.weight(.bold)).minimumScaleFactor(0.6)
          }
        } else {
          Image(systemName: "soccerball").accessibilityLabel("لا مباريات قادمة")
        }
      }
    default:
      if let m = entry.match {
        VStack(alignment: .leading, spacing: 1) {
          Text(m.title).font(.headline).lineLimit(1).widgetAccentable()
          Text("\(m.date) · \(m.time)").font(.caption).lineLimit(1)
          Countdown(match: m)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        Text("لا مباريات قادمة").font(.headline)
      }
    }
  }
}

struct NextMatchWidgetView: View {
  var entry: MatchEntry
  @Environment(\.widgetFamily) var family

  var content: some View {
    Group {
      if let match = entry.match {
        if family == .systemSmall {
          SmallView(match: match)
        } else {
          MediumView(match: match)
        }
      } else {
        NoMatchView()
      }
    }
  }

  @ViewBuilder var body: some View {
    let link = entry.match?.link ?? URL(string: "almalab://home?homeWidget")
    if family.isAccessory {
      LockScreenView(entry: entry, family: family)
        .widgetURL(link)
        .modifier(GlassBackground())
    } else {
      content
        .widgetURL(link)
        .modifier(PitchContainer())
    }
  }
}

extension WidgetFamily {
    var isAccessory: Bool {
    self == .accessoryInline || self == .accessoryCircular || self == .accessoryRectangular
  }
}

/// iOS 17+: the system's container background (removed for Liquid Glass and
/// StandBy styles); before that, the pitch drawn under padded content.
struct PitchContainer: ViewModifier {
  func body(content: Content) -> some View {
    if #available(iOSApplicationExtension 17.0, *) {
      content.containerBackground(for: .widget) { PitchBackground() }
    } else {
      content.padding().background(PitchBackground())
    }
  }
}

struct GlassBackground: ViewModifier {
  func body(content: Content) -> some View {
    if #available(iOSApplicationExtension 17.0, *) {
      content.containerBackground(for: .widget) { Color.clear }
    } else {
      content
    }
  }
}

struct NextMatchWidget: Widget {
  let kind = "NextMatchWidget"

  private var families: [WidgetFamily] {
    [.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline, .accessoryCircular]
  }

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: Provider()) { entry in
      NextMatchWidgetView(entry: entry)
        .environment(\.layoutDirection, .rightToLeft)
        .environment(\.locale, Locale(identifier: "ar"))
    }
    .configurationDisplayName("مباراتك القادمة")
    .description("الوقت والملعب وعدد اللاعبين لمباراتك القادمة.")
    .supportedFamilies(families)
  }
}

@main
struct NextMatchWidgetBundle: WidgetBundle {
  var body: some Widget {
    NextMatchWidget()
    if #available(iOS 16.2, *) {
      MatchBoardWidget()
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
      let data = try? Data(contentsOf: url),
      let start = data.range(of: Data("<?xml".utf8)),
      let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex)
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
      add[kSecValueData as String] = Data()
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
    guard SecItemCopyMatching(read as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: String]
  }

  static let keys = [
    "match_id", "match_title", "match_date", "match_time", "match_place", "match_players", "match_starts", "match_ends",
  ]
}
