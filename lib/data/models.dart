/// What the screens show, read from the same tables and functions as the site
/// and the React Native app.
library;

String? _name(dynamic v) => v is Map ? v['name_ar'] as String? : null;
num _num(dynamic v) => v is num ? v : num.tryParse('$v') ?? 0;

/// What a match card shows (the site's MATCH_CARD_SELECT, trimmed).
const matchCardSelect =
    'id, title, status, starts_at, ends_at, format, total_players, reserved_spots, confirmed_count, waitlist_count, price_per_player, currency, join_policy, area:areas(name_ar), city:cities(name_ar), venue:venues(id, name)';

/// A match that has been played out: marked completed, or its time has passed
/// (its organizer may not have marked it yet). Never a cancelled one or a draft.
bool isOver(String status, String endsAt, [DateTime? now]) =>
    status == 'completed' || (const {'open', 'full', 'confirmed', 'in_progress'}.contains(status) && !DateTime.parse(endsAt).isAfter(now ?? DateTime.now()));

/// Where a match stands by the clock too: its organizer rarely marks it as
/// started or ended.
String matchPhase(String status, String startsAt, String endsAt, [DateTime? now]) {
  final at = now ?? DateTime.now();
  if (isOver(status, endsAt, at)) return 'completed';
  if (const {'open', 'full', 'confirmed'}.contains(status) && !DateTime.parse(startsAt).isAfter(at)) return 'in_progress';
  return status;
}

class MatchCard {
  const MatchCard({
    required this.id,
    required this.title,
    required this.status,
    required this.startsAt,
    required this.endsAt,
    required this.format,
    required this.totalPlayers,
    required this.reservedSpots,
    required this.confirmedCount,
    required this.pricePerPlayer,
    required this.currency,
    this.area,
    this.city,
    this.venueName,
  });

  factory MatchCard.fromJson(Map<String, dynamic> j) => MatchCard(
    id: j['id'] as String,
    title: j['title'] as String? ?? '',
    status: j['status'] as String? ?? '',
    startsAt: j['starts_at'] as String,
    endsAt: j['ends_at'] as String? ?? j['starts_at'] as String,
    format: j['format'] as String? ?? '',
    totalPlayers: _num(j['total_players']).toInt(),
    reservedSpots: _num(j['reserved_spots']).toInt(),
    confirmedCount: _num(j['confirmed_count']).toInt(),
    pricePerPlayer: _num(j['price_per_player']),
    currency: j['currency'] as String? ?? 'IQD',
    area: _name(j['area']),
    city: _name(j['city']),
    venueName: j['venue'] is Map ? j['venue']['name'] as String? : null,
  );

  final String id, title, status, startsAt, endsAt, format, currency;
  final int totalPlayers, reservedSpots, confirmedCount;
  final num pricePerPlayer;
  final String? area, city, venueName;

  bool over([DateTime? now]) => isOver(status, endsAt, now);
  String phase([DateTime? now]) => matchPhase(status, startsAt, endsAt, now);
  int get openSpots => (totalPlayers - reservedSpots - confirmedCount).clamp(0, 1 << 30);
  int get seats => (totalPlayers - reservedSpots).clamp(0, 1 << 30);
  String get place => [venueName, area ?? city].whereType<String>().where((s) => s.isNotEmpty).join('، ');
}

class Face {
  const Face({required this.id, required this.name, this.avatarPath});

  final String id, name;
  final String? avatarPath;
}

/// A venue card: cover, name, area, the lowest active court price.
class VenueCard {
  const VenueCard({required this.id, required this.name, this.coverPath, this.area, this.city, this.minPrice, this.verified = false});

  factory VenueCard.fromJson(Map<String, dynamic> j) {
    final prices = ((j['fields'] as List?) ?? const []).whereType<Map>().where((f) => f['is_active'] == true).map((f) => _num(f['price_per_hour'])).toList();
    return VenueCard(
      id: j['id'] as String,
      name: j['name'] as String? ?? '',
      coverPath: j['cover_image_path'] as String?,
      area: _name(j['area']),
      city: _name(j['city']),
      minPrice: prices.isEmpty ? null : prices.reduce((a, b) => a < b ? a : b),
      verified: j['verification_status'] == 'verified',
    );
  }

  final String id, name;
  final String? coverPath, area, city;
  final num? minPrice;
  final bool verified;
}

class Invitation {
  const Invitation({required this.id, required this.isMatch, required this.targetId, required this.title, this.startsAt});

  final String id, targetId, title;
  final bool isMatch;
  final String? startsAt;
}

class HomeData {
  const HomeData({
    required this.upcoming,
    required this.suggested,
    required this.faces,
    required this.invitations,
    required this.pendingBookings,
    required this.venues,
    required this.played,
    required this.friends,
    required this.teams,
    this.banners = const [],
  });

  /// The admins' picture banners (…0058), in their order.
  final List<HomeBanner> banners;

  final List<MatchCard> upcoming, suggested;
  final Map<String, List<Face>> faces;
  final List<Invitation> invitations;
  final int pendingBookings, played, friends, teams;
  final List<VenueCard> venues;
}

/// A picture banner on home (2:1), and where a tap leads: a page of the app
/// (`/venues/…`) or a web address.
class HomeBanner {
  const HomeBanner({required this.id, required this.imagePath, this.link});

  factory HomeBanner.fromJson(Map<String, dynamic> j) => HomeBanner(id: j['id'] as String, imagePath: j['image_path'] as String, link: j['link'] as String?);

  final String id, imagePath;
  final String? link;
}

/// One row of `my_conversations` (the site's list).
class Conversation {
  const Conversation({
    required this.id,
    required this.kind,
    this.title,
    this.lastMessageAt,
    this.lastMessage,
    this.lastKind,
    this.unread = 0,
    this.pinned = false,
    this.muted = false,
    this.favorite = false,
    this.nickname,
    this.locked = false,
  });

  factory Conversation.fromJson(Map<String, dynamic> j) => Conversation(
    id: j['conversation_id'] as String,
    kind: j['kind'] as String? ?? 'direct',
    title: j['title'] as String?,
    lastMessageAt: j['last_message_at'] as String?,
    lastMessage: j['last_message'] as String?,
    lastKind: j['last_kind'] as String?,
    unread: _num(j['unread_count']).toInt(),
    pinned: j['pinned'] == true,
    muted: j['muted'] == true,
    favorite: j['favorite'] == true,
    nickname: j['nickname'] as String?,
    locked: j['is_locked'] == true,
  );

  final String id, kind;
  final String? title, lastMessageAt, lastMessage, lastKind, nickname;
  final int unread;
  final bool pinned, muted, favorite, locked;
}

const messageColumns =
    'id, sender_id, body, image_path, voice_path, video_path, location_lat, location_lng, call_outcome, call_seconds, deleted_at, created_at';

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.senderId,
    required this.body,
    required this.createdAt,
    this.imagePath,
    this.voicePath,
    this.videoPath,
    this.lat,
    this.lng,
    this.callOutcome,
    this.callSeconds,
    this.deleted = false,
    this.imageUrl,
    this.fullUrl,
    this.voiceUrl,
    this.videoUrl,
    this.posterUrl,
    this.replyToId,
  });

  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(
    id: _num(j['id']).toInt(),
    senderId: j['sender_id'] as String?,
    body: j['body'] as String? ?? '',
    createdAt: j['created_at'] as String,
    imagePath: j['image_path'] as String?,
    voicePath: j['voice_path'] as String?,
    videoPath: j['video_path'] as String?,
    lat: j['location_lat'] == null ? null : _num(j['location_lat']).toDouble(),
    lng: j['location_lng'] == null ? null : _num(j['location_lng']).toDouble(),
    callOutcome: j['call_outcome'] as String?,
    callSeconds: j['call_seconds'] == null ? null : _num(j['call_seconds']).toInt(),
    deleted: j['deleted_at'] != null,
    replyToId: j['reply_to_id'] == null ? null : _num(j['reply_to_id']).toInt(),
  );

  /// The same message with its files' signed links.
  ChatMessage withUrls({String? thumb, String? full, String? voice, String? video, String? poster}) => ChatMessage(
    id: id,
    senderId: senderId,
    body: body,
    createdAt: createdAt,
    imagePath: imagePath,
    voicePath: voicePath,
    videoPath: videoPath,
    lat: lat,
    lng: lng,
    callOutcome: callOutcome,
    callSeconds: callSeconds,
    deleted: deleted,
    imageUrl: thumb ?? full,
    fullUrl: full ?? thumb,
    voiceUrl: voice,
    videoUrl: video,
    posterUrl: poster,
    replyToId: replyToId,
  );

  final int id;
  final String? senderId, imagePath, voicePath, videoPath, callOutcome;

  /// How long an answered call lasted.
  final int? callSeconds;
  final double? lat, lng;

  /// The small copy for the bubble, and the picture itself for the full view (signed links).
  final String? imageUrl, fullUrl;

  /// A voice note's and a video's signed links, and the video's still.
  final String? voiceUrl, videoUrl, posterUrl;
  final String body, createdAt;
  final bool deleted;

  /// The earlier message this one answers (swiped to reply).
  final int? replyToId;

  bool get hasLocation => lat != null && lng != null;
  bool get call => callOutcome != null;

  /// The same message with new text (after editing it).
  ChatMessage edited(String text) => ChatMessage(
    id: id,
    senderId: senderId,
    body: text,
    createdAt: createdAt,
    imagePath: imagePath,
    voicePath: voicePath,
    videoPath: videoPath,
    lat: lat,
    lng: lng,
    callOutcome: callOutcome,
    callSeconds: callSeconds,
    imageUrl: imageUrl,
    fullUrl: fullUrl,
    voiceUrl: voiceUrl,
    videoUrl: videoUrl,
    posterUrl: posterUrl,
    replyToId: replyToId,
  );

  /// The same message, deleted (it shows as «رسالة محذوفة»).
  ChatMessage removed() => ChatMessage(id: id, senderId: senderId, body: '', createdAt: createdAt, deleted: true);

  /// Only text: what can be edited.
  bool get plain => imagePath == null && voicePath == null && videoPath == null && !hasLocation && !call;
}
