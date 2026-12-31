import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_update.dart' show appVersion;
import '../../core/errors.dart';
import '../../core/links.dart';
import '../../core/session.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../core/upload.dart';
import '../../data/player_card.dart' show playerCardProvider;
import '../../data/repository.dart';
import '../../data/venues.dart' show cities;
import '../../ui/bits.dart';
import '../../ui/glass.dart';
import '../../ui/image_editor.dart';
import '../../ui/media_player.dart';
import '../../ui/glass_tab_bar.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/soon.dart';
import '../../core/unread.dart';
import '../../ui/layout.dart';
import '../season/season_layer.dart' show SeasonTop;
import 'player_card_screen.dart' show PlayerCardEntry;

SupabaseClient get _db => Supabase.instance.client;

/// The member's numbers on their card: matches played, organised, friends.
final _numbersProvider = FutureProvider.autoDispose<({int played, int organised, int friends, String? city})>((ref) async {
  final p = ref.watch(authProvider.select((a) => a.profile));
  final uid = p?.id;
  if (uid == null) return (played: 0, organised: 0, friends: 0, city: null);
  final r = await Future.wait<dynamic>([
    _db
        .from('match_participants')
        .select('id, match:matches!inner(status)')
        .eq('user_id', uid)
        .eq('status', 'confirmed')
        .eq('match.status', 'completed')
        .count(CountOption.exact),
    _db.from('matches').count(CountOption.exact).eq('organizer_id', uid),
    _db.from('friendships').count(CountOption.exact).eq('status', 'accepted').or('user_a.eq.$uid,user_b.eq.$uid'),
    cities(),
  ]);
  final list = r[3] as List<({String id, String name})>;
  return (
    played: (r[0] as PostgrestResponse).count,
    organised: r[1] as int,
    friends: r[2] as int,
    city: list.where((c) => c.id == p?.cityId).map((c) => c.name).firstOrNull,
  );
});

typedef _Item = ({IconData icon, String label, String route, int count});

/// The member's own page: a player card on the pitch (picture, name, city,
/// positions, level, numbers), then everything that is theirs, grouped as on
/// the site's menu, the look of the app, and leaving.
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  bool _uploading = false;
  String? _error;

  Future<void> _changePicture() async {
    final photo = publicUrl('avatars', ref.read(authProvider).profile?.avatarPath);
    final choice = await showSheet<Object>(
      context,
      title: 'صورتك الشخصية',
      builder: (context) => Column(
        children: [
          if (photo != null) SheetOption(icon: PhFill.eye, label: 'عرض الصورة', onTap: () => Navigator.pop(context, 'view')),
          SheetOption(icon: PhFill.image, label: 'اختر من المعرض', onTap: () => Navigator.pop(context, ImageSource.gallery)),
          SheetOption(icon: PhFill.camera, label: 'التقط صورة', onTap: () => Navigator.pop(context, ImageSource.camera)),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'view') return openPhoto(context, photo!);
    final source = choice as ImageSource;
    setState(() => _error = null);
    // The same checks as the site's (/api/app/avatar): a picture made small on the phone first.
    final raw = await pickPicture(source, max: 800);
    if (raw == null || !mounted) return;
    final picked = await editPicture(context, raw, square: true, action: 'استخدام الصورة');
    if (picked == null || !mounted) return;
    setState(() => _uploading = true);
    final res = await siteUpload('/api/app/avatar', field: 'avatar', file: picked);
    if (!mounted) return;
    setState(() => _uploading = false);
    if (!res.ok) return setState(() => _error = errorText(res.error));
    HapticFeedback.mediumImpact();
    await ref.read(authProvider).refreshProfile();
  }

  static const _builtHere = {'/onboarding', '/delete-account', '/legal/privacy', '/legal/terms'};

  void _go(String route) {
    // The organizer's own tournaments: the list, on «mine».
    if (route == '/tournaments?mine') {
      context.push('/tournaments', extra: 'mine');
      return;
    }
    if (screenBuilt(route) || _builtHere.contains(route)) {
      context.push(route);
    } else {
      showSoon(context, 'هذه الصفحة');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final p = ref.watch(authProvider.select((a) => a.profile));
    final unread = ref.watch(unreadProvider.select((u) => u.notifications));
    final top = MediaQuery.paddingOf(context).top + SeasonTop.roomOf(context);
    final groups = <({String title, List<_Item> items})>[
      (
        title: 'نشاطي',
        items: [
          (icon: PhFill.soccerBall, label: st('myMatches.title'), route: '/my-matches', count: 0),
          (icon: PhFill.usersThree, label: 'فرقي', route: '/teams', count: 0),
          (icon: PhFill.calendarCheck, label: st('bookings.mineTitle'), route: '/bookings', count: 0),
          (icon: PhFill.trophy, label: 'البطولات', route: '/tournaments', count: 0),
          (icon: PhFill.sword, label: 'التحديات بين الفرق', route: '/opponents', count: 0),
          (icon: PhFill.megaphone, label: 'فرق تبحث عن لاعبين', route: '/recruitment', count: 0),
        ],
      ),
      (
        title: 'حسابي',
        items: [
          (icon: PhFill.bell, label: 'الإشعارات', route: '/notifications', count: unread),
          (icon: PhFill.userCircleGear, label: 'تعديل ملفي', route: '/onboarding', count: 0),
          (icon: PhFill.users, label: 'الأصدقاء', route: '/friends', count: 0),
          (icon: PhFill.gear, label: 'الإعدادات', route: '/settings', count: 0),
          (icon: PhFill.shieldCheck, label: 'الأمان والتحقق بخطوتين', route: '/security', count: 0),
        ],
      ),
      if (p?.venueStaff ?? false)
        (
          title: 'ملاعبي',
          items: [
            (icon: PhFill.court, label: 'إدارة ملاعبي والحجوزات', route: '/manage', count: 0),
            (icon: PhFill.trophy, label: 'البطولات التي أنظّمها', route: '/tournaments?mine', count: 0),
          ],
        )
      else
        (title: 'لأصحاب الملاعب', items: [(icon: PhFill.plusCircle, label: st('venues.listVenue'), route: '/manage/venue-new', count: 0)]),
      if (p?.moderator ?? false) (title: 'الإدارة', items: [(icon: PhFill.crown, label: 'لوحة الإدارة', route: '/admin', count: 0)]),
      (
        title: 'عن الملعب',
        items: [
          (icon: PhFill.shield, label: 'سياسة الخصوصية', route: '/legal/privacy', count: 0),
          (icon: PhFill.fileText, label: 'الشروط', route: '/legal/terms', count: 0),
        ],
      ),
    ];

    return Scaffold(
      body: RefreshIndicator.adaptive(
        color: c.accentText,
        edgeOffset: top,
        onRefresh: () async {
          ref.invalidate(_numbersProvider);
          if (p != null) ref.invalidate(playerCardProvider(p.id));
          refreshUnread(ref);
          await ref.read(authProvider).refreshProfile();
        },
        child: ListView(
          padding: EdgeInsets.fromLTRB(20, top + 12, 20, GlassTabBar.spaceOf(context)),
          children: [
            Rise(
              child: _PlayerCard(profile: p, uploading: _uploading, onPicture: _changePicture, onNumber: _go),
            ),
            if (_error != null) ...[const SizedBox(height: 12), Notice(_error!)],
            if (p != null)
              Rise(
                index: 1,
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: PlayerCardEntry(id: p.id, mine: true),
                ),
              ),
            for (var g = 0; g < groups.length; g++) ...[
              const SizedBox(height: 22),
              Rise(
                index: g + 1,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsetsDirectional.only(start: 6, bottom: 8),
                      child: T(groups[g].title, muted: true, weight: FontWeight.w700, size: 13),
                    ),
                    _Group(items: groups[g].items, onTap: _go),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 22),
            Rise(
              index: groups.length + 1,
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsetsDirectional.only(start: 6, bottom: 8),
                    child: T('المظهر', muted: true, weight: FontWeight.w700, size: 13),
                  ),
                  _ThemePicker(),
                ],
              ),
            ),
            const SizedBox(height: 22),
            WideButton(
              icon: PhRegular.signOut,
              label: 'تسجيل الخروج',
              onTap: () async {
                final ok = await confirmDialog(
                  context,
                  title: 'تسجيل الخروج؟',
                  body: 'ستحتاج إلى كلمة المرور للدخول مرة أخرى.',
                  confirm: 'خروج',
                  destructive: true,
                );
                if (ok) await ref.read(authProvider).signOut();
              },
            ),
            // This version: what the admins' update notice compares.
            if (appVersion.isNotEmpty) ...[const SizedBox(height: 10), Center(child: T('الإصدار $appVersion', size: 11, color: c.faint))],
          ],
        ),
      ),
    );
  }
}

class _PlayerCard extends ConsumerWidget {
  const _PlayerCard({required this.profile, required this.uploading, required this.onPicture, required this.onNumber});

  final Profile? profile;
  final bool uploading;
  final VoidCallback onPicture;
  final ValueChanged<String> onNumber;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final p = profile;
    final numbers = ref.watch(_numbersProvider).value;
    final name = p?.displayName ?? '';
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: ShapeDecoration(
        shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(30)),
        gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF0F3A1F), Color(0xFF06120B)]),
      ),
      child: Stack(
        children: [
          // The centre circle, faint, behind the picture.
          PositionedDirectional(
            top: -70,
            start: -70,
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white.withValues(alpha: 0.07), width: 1.5),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LayoutBuilder(
                  builder: (context, box) {
                    final picture = Tap(
                      onTap: uploading ? null : onPicture,
                      depth: 0.92,
                      label: 'تغيير صورتك الشخصية',
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(shape: BoxShape.circle, color: c.accent),
                            child: Avatar(name: name.isEmpty ? '?' : name, url: publicUrl('avatars', p?.avatarPath), size: 84),
                          ),
                          PositionedDirectional(
                            bottom: 0,
                            end: 0,
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                              child: uploading
                                  ? const Padding(
                                      padding: EdgeInsets.all(7),
                                      child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF0F3A1F)),
                                    )
                                  : const Icon(PhFill.camera, size: 16, color: Color(0xFF0F3A1F)),
                            ),
                          ),
                        ],
                      ),
                    );
                    final who = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        T(name, size: 24, weight: FontWeight.w700, color: Colors.white, maxLines: 3),
                        if (p?.username != null)
                          Directionality(
                            textDirection: TextDirection.ltr,
                            child: Whole(T('@${p!.username}', weight: FontWeight.w600, color: c.accent, maxLines: 1)),
                          ),
                        if (numbers?.city != null)
                          Row(
                            children: [
                              Icon(PhFill.mapPin, size: 13, color: Colors.white.withValues(alpha: 0.6)),
                              const SizedBox(width: 4),
                              T(numbers!.city!, size: 13, color: Colors.white.withValues(alpha: 0.7)),
                            ],
                          ),
                      ],
                    );
                    // The name under the picture where there isn't room beside it.
                    return box.maxWidth < 106 + 150 * textScaleOf(context)
                        ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [picture, const SizedBox(height: 12), who])
                        : Row(
                            children: [
                              picture,
                              const SizedBox(width: 16),
                              Expanded(child: who),
                            ],
                          );
                  },
                ),
                if ((p?.positions.isNotEmpty ?? false) || p?.skillLevel != null) ...[
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final pos in p!.positions) Tag(st('enums.position.$pos'), tone: c.accent),
                      if (p.skillLevel != null) Tag(st('enums.skill.${p.skillLevel}'), onDark: true),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                // The numbers in glass over the pitch.
                LiquidGlass(
                  radius: 20,
                  onDark: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final (i, n) in [
                          (numbers?.played, 'مباراة لعبتها', '/my-matches'),
                          (numbers?.organised, 'نظّمتها', '/my-matches'),
                          (numbers?.friends, 'صديق', '/friends'),
                        ].indexed)
                          Expanded(
                            child: Tap(
                              onTap: () => onNumber(n.$3),
                              label: '${n.$1 ?? 0} ${n.$2}',
                              child: Container(
                                decoration: BoxDecoration(
                                  border: i == 0 ? null : BorderDirectional(start: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
                                ),
                                child: Column(
                                  children: [
                                    Text(
                                      n.$1 == null ? '–' : '${n.$1}',
                                      style: const TextStyle(
                                        fontFamily: Fonts.score,
                                        fontFeatures: Fonts.tabular,
                                        fontSize: 30,
                                        height: 1.2,
                                        color: Colors.white,
                                      ),
                                    ),
                                    T(n.$2, size: 12, weight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.6), align: TextAlign.center),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.items, required this.onTap});

  final List<_Item> items;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: ShapeDecoration(
        color: c.surface,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: c.line),
        ),
      ),
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++)
            Tap(
              onTap: () => onTap(items[i].route),
              depth: 0.99,
              label: items[i].count > 0 ? '${items[i].label}، ${items[i].count}' : items[i].label,
              child: Container(
                constraints: const BoxConstraints(minHeight: 56),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  border: i == 0 ? null : Border(top: BorderSide(color: c.line)),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: ShapeDecoration(
                        color: c.accent.withValues(alpha: 0.18),
                        shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(11)),
                      ),
                      child: Icon(items[i].icon, size: 19, color: c.accentText),
                    ),
                    const SizedBox(width: 14),
                    Expanded(child: T(items[i].label, size: 16, weight: FontWeight.w600)),
                    if (items[i].count > 0)
                      Container(
                        constraints: const BoxConstraints(minWidth: 22),
                        height: 22,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        alignment: Alignment.center,
                        decoration: ShapeDecoration(
                          color: c.danger,
                          shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(11)),
                        ),
                        child: T(items[i].count > 99 ? '99+' : '${items[i].count}', size: 12, weight: FontWeight.w700, color: Colors.white),
                      ),
                    const SizedBox(width: 6),
                    Icon(PhRegular.caretLeft, size: 16, color: c.faint),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Light, dark, or as the phone is set (تلقائي, the default); kept on this phone.
class _ThemePicker extends ConsumerWidget {
  const _ThemePicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final mode = ref.watch(themeModeProvider).mode;
    const modes = [(ThemeMode.system, 'تلقائي', PhFill.deviceMobile), (ThemeMode.light, 'فاتح', PhFill.sun), (ThemeMode.dark, 'داكن', PhFill.moon)];
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.line),
      ),
      child: Row(
        children: [
          for (final (m, label, icon) in modes)
            Expanded(
              child: Semantics(
                selected: mode == m,
                button: true,
                label: label,
                excludeSemantics: true,
                child: Tap(
                  depth: 0.95,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    ref.read(themeModeProvider).set(m);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    constraints: const BoxConstraints(minHeight: 46),
                    decoration: BoxDecoration(
                      color: mode == m ? c.surface : Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                      border: mode == m ? Border.all(color: c.line) : null,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(icon, size: 18, color: mode == m ? c.accentText : c.muted),
                        const SizedBox(width: 6),
                        // Whole on the narrowest phones too, a little smaller.
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: T(label, weight: mode == m ? FontWeight.w700 : FontWeight.w600, color: mode == m ? c.ink : c.muted),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
