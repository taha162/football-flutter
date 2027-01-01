import 'format.dart';
import 'texts.dart';

String _str(Object? v) => v is String ? v : '';

const _venueStaffBookings = {
  'booking_requested',
  'booking_new_confirmed',
  'booking_awaiting_deposit',
  'booking_deposit_reported',
  'booking_deposit_refund_due',
};

/// The site's link for a notification (its src/lib/notifications.ts).
String notificationHref(String type, Map<String, dynamic> p) {
  // From the admins to everyone (the site's 0062): their link, a page of the
  // site ("/…", never "//…", another site) or a web address.
  if (type == 'broadcast') {
    final link = _str(p['link']);
    if (RegExp(r'^/(?!/)[A-Za-z0-9/_?=&.-]*$').hasMatch(link) || RegExp(r'^https://\S+$').hasMatch(link)) return link;
    return '/notifications';
  }
  if (type == 'friend_request' || type == 'friend_accepted') return '/friends';
  if (type == 'phone_changed' || type == 'email_changed') return '/settings';
  if (p['match_id'] != null) return '/matches/${_str(p['match_id'])}';
  if (p['conversation_id'] != null) return '/messages/${_str(p['conversation_id'])}';
  if (p['tournament_id'] != null) return '/tournaments/${_str(p['tournament_id'])}';
  if (type.startsWith('booking')) {
    return _venueStaffBookings.contains(type) || (type == 'booking_cancelled' && p['by'] == 'customer')
        ? '/manage/venues/${_str(p['venue_id'])}'
        : '/my/bookings';
  }
  if (type.startsWith('challenge')) return '/opponents';
  if (type == 'team_join_request' || type == 'recruitment_response') return '/teams/${_str(p['team_id'])}/manage';
  if (p['team_id'] != null) return '/teams/${_str(p['team_id'])}';
  if (type == 'venue_verification' || type == 'venue_staff_added') return '/manage/venues/${_str(p['venue_id'])}';
  if (type == 'review_received') return '/profile';
  if (type == 'security_alert') return '/admin/audit';
  return '/notifications';
}

const _id = '([0-9a-f-]{36})';

/// The app's screen for a site address (a notification, a shared link), as
/// the React Native app maps them.
String screenFor(String href) {
  final path = href.replaceFirst(RegExp(r'^/(ar|en)(?=/)'), '').split(RegExp(r'[?#]')).first;
  // A match's invite link keeps its code (…0058); nothing else of the query.
  final invite = RegExp(r'[?&]invite=([0-9a-f]{32})(?:&|#|$)').firstMatch(href)?.group(1);
  final matchId = RegExp('^/matches/$_id\$').firstMatch(path)?.group(1);
  if (invite != null && matchId != null) return '/match/$matchId?invite=$invite';
  final rules = <(RegExp, String Function(RegExpMatch))>[
    (RegExp('^/messages/$_id'), (m) => '/chat/${m[1]}'),
    (RegExp('^/matches/$_id'), (m) => '/match/${m[1]}'),
    (RegExp('^/venues/$_id'), (m) => '/venue/${m[1]}'),
    (RegExp('^/teams/$_id/manage'), (m) => '/team-manage/${m[1]}'),
    (RegExp('^/teams/$_id'), (m) => '/team/${m[1]}'),
    (RegExp('^/tournaments/$_id'), (m) => '/tournament/${m[1]}'),
    (RegExp('^/manage/venues/$_id'), (m) => '/manage/venue/${m[1]}'),
    (RegExp('^/players/$_id'), (m) => '/player/${m[1]}'),
    (RegExp(r'^/my/bookings'), (_) => '/bookings'),
    (RegExp(r'^/my/matches'), (_) => '/my-matches'),
    (RegExp(r'^/messages'), (_) => '/messages'),
    (RegExp(r'^/friends'), (_) => '/friends'),
    (RegExp(r'^/settings'), (_) => '/settings'),
    (RegExp(r'^/opponents'), (_) => '/opponents'),
    (RegExp(r'^/profile'), (_) => '/profile'),
    (RegExp(r'^/admin/([a-z]+)'), (m) => '/admin/${m[1]}'),
    (RegExp(r'^/admin'), (_) => '/admin'),
    (RegExp(r'^/notifications'), (_) => '/notifications'),
  ];
  for (final (re, to) in rules) {
    final m = re.firstMatch(path);
    if (m != null) return to(m);
  }
  return '/';
}

/// The screens the Flutter app has so far; the rest open «قريباً».
final _built = [
  RegExp(r'^/$'),
  RegExp(
    r'^/(matches|venues|messages|profile|notifications|settings|security|my-matches|bookings|new-match|friends|teams|team-new|recruitment|group-new|opponents|tournaments|tournament-new|manage|manage/venue-new|onboarding|delete-account)$',
  ),
  RegExp(r'^/admin(/(overview|reports|users|venues|content|bookings|promotions|audit|settings))?$'),
  RegExp(r'^/(chat|match|venue|player|card|team|team-manage|group|tournament|tournament-manage|manage/venue)/[0-9a-f-]{36}$'),
];

bool screenBuilt(String route) => _built.any((r) => r.hasMatch(route));

/// A notification's words, from the site's texts with its payload filled in.
String notificationText(String type, Map<String, dynamic> p) {
  final args = <String, Object?>{};
  for (final e in p.entries) {
    final v = e.value;
    if (v is num) {
      args[e.key] = v;
    } else if (v is bool) {
      args[e.key] = v ? 'yes' : 'no';
    } else if (v is String) {
      // The same words as the notice on the phone: the date itself ("بتاريخ …"), not "today".
      args[e.key] = e.key.endsWith('_at') ? '${formatDate(v)}، ${formatTime(v)}' : v;
    }
  }
  return st(hasText('notifications.$type') ? 'notifications.$type' : 'notifications.generic', args);
}
