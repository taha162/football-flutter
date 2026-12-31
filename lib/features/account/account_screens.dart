import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ui/toast.dart';
import '../../core/push.dart';
import '../../core/errors.dart';
import '../../core/session.dart';
import '../../core/site_api.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../data/repository.dart' show dbCode, publicUrl;
import '../../data/venues.dart' show cities;
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/person.dart';
import '../../ui/resend_button.dart';
import '../auth/account_flow.dart' show CodeField;

SupabaseClient get _db => Supabase.instance.client;

const _positions = ['goalkeeper', 'defender', 'midfielder', 'forward'];
const _skills = ['beginner', 'intermediate', 'advanced'];
const _formats = ['5v5', '6v6', '7v7', '8v8', '9v9', '11v11'];

/// The first visit after signing up (as the site's /onboarding): the name, the
/// city, and how the member plays; saved with update_my_profile, which marks
/// the profile complete. The same screen edits the profile later.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final _name = TextEditingController();
  final _username = TextEditingController();
  final _bio = TextEditingController();
  String? _usernameError;
  List<({String id, String name})>? _cities;
  String? _city;
  Set<String> _positionsSel = {};
  String? _skill;
  Set<String> _formatsSel = {'5v5'};
  bool _busy = false;
  String? _error;
  late final bool _editing = ref.read(authProvider).profile?.onboarded ?? false;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
    _username.text = ref.read(authProvider).profile?.username ?? '';
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _bio.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final id = ref.read(authProvider).userId;
    try {
      final r = await Future.wait<dynamic>([
        cities(),
        if (id != null) _db.from('profiles').select('display_name, city_id, bio, positions, skill_level, preferred_formats').eq('id', id).maybeSingle(),
      ]);
      if (!mounted) return;
      final p = r.length > 1 ? r[1] as Map<String, dynamic>? : null;
      setState(() {
        _cities = r[0] as List<({String id, String name})>;
        if (p != null) {
          _name.text = p['display_name'] as String? ?? '';
          _city = p['city_id'] as String?;
          _bio.text = p['bio'] as String? ?? '';
          _positionsSel = ((p['positions'] as List?) ?? const []).whereType<String>().toSet();
          _skill = p['skill_level'] as String?;
          final f = ((p['preferred_formats'] as List?) ?? const []).whereType<String>().toSet();
          if (f.isNotEmpty) _formatsSel = f;
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = errorText(dbCode(e)));
    }
  }

  Future<void> _save() async {
    if (_city == null) return setState(() => _error = 'اختر مدينتك.');
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _usernameError = null;
    });
    // The username first: its own checks (taken, its form, how often).
    final username = _username.text.trim().replaceFirst(RegExp(r'^@+'), '');
    if (username.isNotEmpty && username != ref.read(authProvider).profile?.username) {
      try {
        await _db.rpc('set_username', params: {'p_username': username});
      } catch (e) {
        final code = dbCode(e);
        if (mounted) {
          setState(() {
            _busy = false;
            code == 'generic' || code == 'forbidden' ? _error = errorText(code) : _usernameError = fieldText(code);
          });
        }
        return;
      }
    }
    try {
      await _db.rpc(
        'update_my_profile',
        params: {
          'p_display_name': _name.text.trim(),
          'p_city_id': _city,
          'p_bio': _bio.text.trim().isEmpty ? null : _bio.text.trim(),
          // In the order the member put them (the first is their usual one).
          'p_positions': [
            for (final p in _positions)
              if (_positionsSel.contains(p)) p,
          ],
          'p_skill_level': _skill,
          'p_preferred_formats': [
            for (final f in _formats)
              if (_formatsSel.contains(f)) f,
          ],
          'p_show_match_history': true,
          'p_complete_onboarding': !_editing,
        },
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = errorText(dbCode(e));
        });
      }
      return;
    }
    await ref.read(authProvider).refreshProfile();
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    _editing ? context.pop() : context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final list = _cities;
    return FormPage(
      title: _editing ? 'تعديل ملفي' : 'أهلاً بك',
      gap: 18,
      children: [
        if (!_editing) const T('أهلاً بك في الملعب! أخبرنا كيف تلعب.', size: 22, weight: FontWeight.w700),
        if (_error != null) Notice(_error!),
        if (list == null) ...[
          const Skeleton(height: 60, radius: 16),
          const Skeleton(height: 120, radius: 16),
        ] else ...[
          Field(label: 'الاسم الظاهر', controller: _name, maxLength: 40, autofill: const [AutofillHints.name]),
          Field(
            label: 'اسم المستخدم',
            controller: _username,
            ltr: true,
            maxLength: 20,
            placeholder: '@',
            keyboardType: TextInputType.visiblePassword,
            error: _usernameError,
          ),
          const T('المدينة', weight: FontWeight.w700),
          Choice<String>(options: [for (final c in list) (c.id, c.name)], selected: {?_city}, onChanged: (v) => setState(() => _city = v.firstOrNull)),
          const T('مراكزك', weight: FontWeight.w700),
          Choice<String>(
            multiple: true,
            options: [for (final p in _positions) (p, st('enums.position.$p'))],
            selected: _positionsSel,
            onChanged: (v) => setState(() => _positionsSel = v),
          ),
          const T('مستواك', weight: FontWeight.w700),
          Choice<String>(
            options: [for (final s in _skills) (s, st('enums.skill.$s'))],
            selected: {?_skill},
            onChanged: (v) => setState(() => _skill = v.firstOrNull),
          ),
          Field(label: 'نبذة (اختياري)', controller: _bio, maxLength: 500, lines: 4),
          PrimaryButton(label: _editing ? 'حفظ' : 'ابدأ', busy: _busy, onPressed: _name.text.trim().length < 2 ? null : _save),
        ],
      ],
    );
  }
}

/// The notifications a member may switch off (the site's OPTIONAL_NOTIFICATION_TYPES).
const optionalNotifications = [
  'friend_request',
  'friend_accepted',
  'group_added',
  'match_participant_joined',
  'match_participant_left',
  'match_reminder',
  'match_invitation',
  'match_confirmed',
  'match_result_reported',
  'team_invitation',
  'team_join_request',
  'recruitment_response',
  'challenge_received',
  'team_match_scheduled',
  'tournament_update',
  'review_received',
];

/// Settings, as the site's: the account's e-mail and number, the username,
/// which notifications to get, WhatsApp messages, whether friends see when
/// you were active, and the people you blocked. Each saves through the same
/// database functions as the site.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, this.changed});

  /// "email", "phone" or "password" when the member comes back from changing it.
  final String? changed;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _testing = false;

  Future<void> _testPush() async {
    setState(() => _testing = true);
    String message;
    var tone = Tone.danger;
    final status = await pushStatus();
    if (status != null && !status.configured) {
      message = 'هذه النسخة من التطبيق بلا إشعارات (ينقصها إعداد Firebase). ثبّت أحدث نسخة.';
    } else if (status != null && !status.allowed) {
      message = 'الإشعارات مغلقة لهذا التطبيق. افتح إعدادات الهاتف ← التطبيقات ← الملعب ← الإشعارات، وفعّلها ثم جرّب مرة أخرى.';
    } else if (!await registerForPush()) {
      // An iPhone install without Apple's notification capability (installed
      // with a certificate, without the app's Apple developer account) has no
      // notifications with the app closed: Apple gives it none.
      message = defaultTargetPlatform == TargetPlatform.iOS
          ? 'على الآيفون تصلك الإشعارات وأنت داخل التطبيق. إشعارات الآيفون والتطبيق مغلق تحتاج نسخة موقّعة بحساب Apple للمطوّرين.'
          : 'تعذّر تسجيل هذا الهاتف للإشعارات. تأكد من الاتصال ثم جرّب مرة أخرى.';
      if (defaultTargetPlatform == TargetPlatform.iOS) tone = Tone.info;
    } else {
      try {
        await Supabase.instance.client.rpc('send_test_notification');
        message = 'أُرسل إشعار تجريبي ويصلك خلال ثوانٍ. اخرج من التطبيق لتراه في أعلى الشاشة.';
        tone = Tone.success;
      } catch (e) {
        message = errorText(dbCode(e));
      }
    }
    if (!mounted) return;
    setState(() => _testing = false);
    showToast(context, message, tone: tone, duration: const Duration(seconds: 6));
  }

  Set<String>? _muted;
  bool _hidden = false;
  ({bool bookings, bool promos})? _whatsapp;
  List<({String id, String name, String? avatar})> _blocked = const [];
  ({Tone tone, String text})? _message;

  @override
  void initState() {
    super.initState();
    if (widget.changed == 'email') _message = (tone: Tone.success, text: st('settings.emailChanged'));
    if (widget.changed == 'password') _message = (tone: Tone.success, text: st('settings.passwordChanged'));
    if (widget.changed == 'phone') _message = (tone: Tone.success, text: st('settings.phoneChanged'));
    _load();
  }

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _load() async {
    final auth = ref.read(authProvider);
    final id = auth.userId;
    if (id == null) return;
    try {
      final r = await Future.wait<dynamic>([
        _db.from('user_preferences').select('notification_prefs').eq('user_id', id).maybeSingle(),
        _db.rpc('my_presence_hidden'),
        _db.from('user_blocks').select('blocked_id, profile:profiles!user_blocks_blocked_id_fkey(display_name, avatar_path)').eq('blocker_id', id),
        _db
            .from('whatsapp_consent')
            .select('opted_in_at, opted_out_at, bookings_off_at')
            .eq('user_id', id)
            .maybeSingle()
            .then<Object?>((v) => v, onError: (_) => false),
      ]);
      if (!mounted) return;
      final prefs = ((r[0] as Map?)?['notification_prefs'] as Map?) ?? const {};
      final consent = r[3];
      final user = auth.session?.user;
      // WhatsApp messages: for accounts with a confirmed number (a consent row, or signing in by number).
      final phoneAccount = (user?.email ?? '').endsWith('@phone.malaab.invalid') || (user?.phone ?? '').isNotEmpty;
      setState(() {
        _muted = {
          for (final e in prefs.entries)
            if (e.value == false) e.key as String,
        };
        _hidden = r[1] == true;
        _blocked = [
          for (final b in (r[2] as List? ?? const []))
            (
              id: b['blocked_id'] as String,
              name: (b['profile'] as Map?)?['display_name'] as String? ?? '?',
              avatar: (b['profile'] as Map?)?['avatar_path'] as String?,
            ),
        ];
        _whatsapp = consent != false && (consent is Map || phoneAccount)
            ? (
                bookings: consent is! Map || consent['bookings_off_at'] == null,
                promos: consent is Map && consent['opted_in_at'] != null && consent['opted_out_at'] == null,
              )
            : null;
      });
    } catch (e) {
      if (mounted) setState(() => _message = (tone: Tone.danger, text: errorText(dbCode(e))));
    }
  }

  Future<void> _rpc(String fn, Map<String, dynamic> params) async {
    try {
      await _db.rpc(fn, params: params);
    } catch (e) {
      if (mounted) setState(() => _message = (tone: Tone.danger, text: errorText(dbCode(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final auth = ref.watch(authProvider);
    final user = auth.session?.user;
    final email = (user?.email ?? '').endsWith('@phone.malaab.invalid') ? null : user?.email;
    final phone = (user?.phone ?? '').isEmpty ? null : user!.phone;
    final muted = _muted;
    return FormPage(
      title: 'الإعدادات',
      children: [
        if (_message != null) Notice(_message!.text, tone: _message!.tone),
        Section(
          title: st('settings.account'),
          children: [
            Panel(
              children: [
                if (email != null) _Line(label: st('settings.email'), value: email),
                if (phone != null) _Line(label: st('settings.phone'), value: '+$phone'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    SmallButton(
                      icon: PhRegular.envelope,
                      label: email != null ? st('settings.changeEmail') : st('settings.addEmail'),
                      onTap: () => context.push('/account-contact/email'),
                    ),
                    SmallButton(
                      icon: PhRegular.whatsappLogo,
                      label: phone != null ? st('settings.changePhone') : st('settings.addPhone'),
                      onTap: () => context.push('/account-contact/phone'),
                    ),
                    SmallButton(icon: PhRegular.lock, label: st('settings.changePassword'), onTap: () => context.push('/change-password')),
                  ],
                ),
              ],
            ),
          ],
        ),
        if (muted == null)
          const Skeleton(height: 300, radius: 22)
        else ...[
          Section(
            title: 'الخصوصية',
            children: [
              Panel(
                children: [
                  SwitchRow(
                    label: 'إظهار متى كنت نشطاً',
                    sub: 'يراه أصدقاؤك ومن تراسلهم فقط.',
                    value: !_hidden,
                    onChanged: (show) {
                      setState(() => _hidden = !show);
                      _rpc('set_presence_hidden', {'p_hidden': !show});
                    },
                  ),
                ],
              ),
            ],
          ),
          Section(
            title: 'الإشعارات',
            children: [
              Panel(
                gap: 0,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                children: [
                  for (var i = 0; i < optionalNotifications.length; i++)
                    SwitchRow(
                      label: st('notificationTypes.${optionalNotifications[i]}'),
                      value: !muted.contains(optionalNotifications[i]),
                      divider: i > 0,
                      onChanged: (on) {
                        final next = {...muted};
                        on ? next.remove(optionalNotifications[i]) : next.add(optionalNotifications[i]);
                        setState(() => _muted = next);
                        _rpc('update_my_preferences', {
                          'p_notification_prefs': {for (final k in next) k: false},
                        });
                      },
                    ),
                ],
              ),
              // Do notifications reach this phone? A test that goes the whole way: the
              // phone's permission, its registration, the site, and back.
              WideButton(
                icon: PhFill.bell,
                label: _testing ? 'جارٍ الإرسال…' : 'أرسل إشعاراً تجريبياً',
                onTap: () {
                  if (!_testing) _testPush();
                },
              ),
            ],
          ),
          if (_whatsapp != null)
            Section(
              title: st('settings.whatsapp'),
              children: [
                Panel(
                  gap: 0,
                  children: [
                    SwitchRow(
                      label: st('settings.whatsappBookings'),
                      value: _whatsapp!.bookings,
                      onChanged: (on) {
                        final next = (bookings: on, promos: _whatsapp!.promos);
                        setState(() => _whatsapp = next);
                        _rpc('set_my_whatsapp_settings', {'p_bookings': next.bookings, 'p_promos': next.promos});
                      },
                    ),
                    SwitchRow(
                      label: st('settings.whatsappPromos'),
                      value: _whatsapp!.promos,
                      divider: true,
                      onChanged: (on) {
                        final next = (bookings: _whatsapp!.bookings, promos: on);
                        setState(() => _whatsapp = next);
                        _rpc('set_my_whatsapp_settings', {'p_bookings': next.bookings, 'p_promos': next.promos});
                      },
                    ),
                  ],
                ),
              ],
            ),
          Section(
            title: st('settings.secondFactor'),
            children: [WideButton(icon: PhFill.shieldCheck, label: 'الأمان والتحقق بخطوتين', onTap: () => context.push('/security'))],
          ),
          Section(
            title: 'المحظورون',
            children: [
              Panel(
                children: [
                  if (_blocked.isEmpty) const T('لم تحظر أحداً.', muted: true),
                  for (final b in _blocked)
                    Row(
                      children: [
                        Expanded(
                          child: PersonTap(
                            id: b.id,
                            name: b.name,
                            child: Row(
                              children: [
                                Avatar(name: b.name, url: publicUrl('avatars', b.avatar), size: 40),
                                const SizedBox(width: 12),
                                Expanded(child: T(b.name, maxLines: 1)),
                              ],
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () async {
                            await _rpc('unblock_user', {'p_user_id': b.id});
                            await _load();
                          },
                          child: T('إلغاء الحظر', color: c.accentText, weight: FontWeight.w600),
                        ),
                      ],
                    ),
                ],
              ),
            ],
          ),
          // The last thing on the page: deleting the account, away from everything else.
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 12),
            child: Center(
              child: TextButton(
                onPressed: () => context.push('/delete-account'),
                child: T('حذف الحساب', color: c.danger, weight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.label, required this.value});

  final String label, value;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(width: 110, child: T(label, muted: true)),
      Expanded(
        child: Text(
          value,
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.end,
          style: TextStyle(fontFamily: Fonts.text, color: context.colors.ink),
        ),
      ),
    ],
  );
}

/// Security (the site's «التحقق بخطوتين»): an authenticator app's code after
/// the password. On the phone, a button adds the account to the authenticator
/// app directly; the key is there to copy too.
class SecurityScreen extends StatefulWidget {
  const SecurityScreen({super.key});

  @override
  State<SecurityScreen> createState() => _SecurityScreenState();
}

class _SecurityScreenState extends State<SecurityScreen> {
  bool? _on;
  ({String factorId, String secret, String uri})? _setup;
  final _code = TextEditingController();
  bool _busy = false;
  bool _copied = false;
  ({Tone tone, String text})? _notice;

  @override
  void initState() {
    super.initState();
    _code.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final on = await hasSecondFactor();
    if (mounted) setState(() => _on = on);
  }

  Future<void> _run(String step) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _notice = null;
    });
    final res = await secondFactor(step, code: step == 'start' ? null : _code.text, factorId: _setup?.factorId);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!res.ok) return setState(() => _notice = (tone: Tone.danger, text: errorText(res.error)));
    if (step == 'start') {
      final d = res.data['data'];
      if (d is Map) setState(() => _setup = (factorId: d['factorId'] as String, secret: d['secret'] as String, uri: d['uri'] as String));
      return;
    }
    HapticFeedback.mediumImpact();
    _code.clear();
    setState(() {
      _setup = null;
      _notice = (tone: Tone.success, text: st('success.${step == 'confirm' ? 'second_factor_on' : 'second_factor_off'}'));
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final on = _on;
    final setup = _setup;
    return FormPage(
      title: 'الأمان',
      gap: 20,
      children: [
        if (_notice != null) Notice(_notice!.text, tone: _notice!.tone),
        if (on == null)
          const Skeleton(height: 200, radius: 22)
        else ...[
          Section(
            title: st('settings.secondFactor'),
            children: [
              Panel(
                children: [
                  Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: ShapeDecoration(
                          color: on ? c.success.withValues(alpha: 0.14) : c.surface2,
                          shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(16)),
                        ),
                        child: Icon(on ? PhFill.sealCheck : PhFill.lock, size: 26, color: on ? c.success : c.muted),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            T(on ? st('settings.secondFactorOn') : st('settings.secondFactor'), size: 16, weight: FontWeight.w700),
                            T(on ? st('settings.secondFactorOnHint') : st('settings.secondFactorIntro'), muted: true, size: 13),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              if (on)
                Panel(
                  children: [
                    T(st('settings.secondFactorOffLabel'), weight: FontWeight.w600),
                    CodeField(controller: _code, length: 6, label: st('settings.secondFactorCodeLabel')),
                    _DangerButton(label: st('settings.secondFactorTurnOff'), busy: _busy, onTap: _code.text.length == 6 ? () => _run('off') : null),
                  ],
                )
              else if (setup != null)
                Panel(
                  gap: 14,
                  children: [
                    T('1. ${st('settings.secondFactorStep1')}'),
                    PrimaryButton(
                      label: 'فتح تطبيق المصادقة وإضافة الحساب',
                      onPressed: () async {
                        final opened = await launchUrl(Uri.parse(setup.uri), mode: LaunchMode.externalApplication).catchError((_) => false);
                        if (!opened && mounted) setState(() => _notice = (tone: Tone.danger, text: st('settings.secondFactorStep1')));
                      },
                    ),
                    T('2. ${st('settings.secondFactorKeyHint')}', muted: true, size: 13),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: ShapeDecoration(
                        color: c.surface2,
                        shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: SelectableText(
                              setup.secret,
                              textDirection: TextDirection.ltr,
                              style: TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontSize: 16, letterSpacing: 1, color: c.ink),
                            ),
                          ),
                          SmallButton(
                            icon: _copied ? PhBold.check : PhRegular.copy,
                            label: _copied ? st('settings.secondFactorCopied') : st('settings.secondFactorCopy'),
                            onTap: () async {
                              await Clipboard.setData(ClipboardData(text: setup.secret));
                              HapticFeedback.selectionClick();
                              if (mounted) setState(() => _copied = true);
                            },
                          ),
                        ],
                      ),
                    ),
                    T('3. ${st('settings.secondFactorStep3')}'),
                    CodeField(
                      controller: _code,
                      length: 6,
                      label: st('settings.secondFactorCodeLabel'),
                      onDone: () => _code.text.length == 6 ? _run('confirm') : null,
                    ),
                    PrimaryButton(label: st('settings.secondFactorConfirm'), busy: _busy, onPressed: _code.text.length == 6 ? () => _run('confirm') : null),
                    TextButton(
                      onPressed: () => setState(() {
                        _setup = null;
                        _code.clear();
                      }),
                      child: T(st('settings.secondFactorCancel'), color: c.muted),
                    ),
                  ],
                )
              else
                PrimaryButton(label: st('settings.secondFactorTurnOn'), busy: _busy, onPressed: () => _run('start')),
            ],
          ),
          Section(
            title: 'كلمة المرور',
            children: [WideButton(icon: PhFill.lock, label: 'تغيير كلمة المرور', onTap: () => context.push('/forgot'))],
          ),
        ],
      ],
    );
  }
}

class _DangerButton extends StatelessWidget {
  const _DangerButton({required this.label, required this.onTap, this.busy = false});

  final String label;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tap(
      onTap: busy ? null : onTap,
      haptic: true,
      label: label,
      child: LiquidGlass(
        radius: null,
        tint: onTap == null ? c.lineStrong : c.danger,
        tintStrength: 0.92,
        interactive: onTap != null,
        child: Container(
          height: 54,
          alignment: Alignment.center,
          child: busy
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
              : T(label, weight: FontWeight.w700, size: 16, color: Colors.white),
        ),
      ),
    );
  }
}

/// Adding or changing the account's e-mail or phone number (the site's
/// settings, through /api/app/account with the same checks): the password
/// first; then the code e-mailed to the new address (and, when asked, to the
/// current one), or the code sent from the new number's WhatsApp.
class AccountContactScreen extends ConsumerStatefulWidget {
  const AccountContactScreen({super.key, required this.kind});

  final String kind;

  @override
  ConsumerState<AccountContactScreen> createState() => _AccountContactScreenState();
}

class _AccountContactScreenState extends ConsumerState<AccountContactScreen> {
  final _value = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  bool _codeStep = false;
  String _left = 'new';
  bool _busy = false;
  ({Tone tone, String text})? _notice;
  Map<String, String> _fields = const {};

  @override
  void initState() {
    super.initState();
    for (final c in [_value, _password, _code]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [_value, _password, _code]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _email => widget.kind != 'phone';

  /// One step; the whole session goes with it (changing the address needs it)
  /// and the one that comes back is kept.
  Future<SiteResult?> _call(Map<String, dynamic> input) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _notice = null;
      _fields = const {};
    });
    final s = _db.auth.currentSession;
    final res = await siteApi('/api/app/account', {...input, 'accessToken': s?.accessToken, 'refreshToken': s?.refreshToken});
    final next = res.data['session'];
    if (next is Map && next['accessToken'] is String && next['refreshToken'] is String) {
      try {
        await _db.auth.setSession(next['refreshToken'] as String, accessToken: next['accessToken'] as String);
      } catch (_) {}
    }
    if (!mounted) return null;
    setState(() {
      _busy = false;
      if (res.fieldName != null) {
        _fields = {res.fieldName!: fieldText(res.fieldError ?? 'invalid')};
      } else if (res.error != null) {
        _notice = (tone: Tone.danger, text: errorText(res.error));
      }
    });
    return res.ok ? res : null;
  }

  Future<void> _start() async {
    if (_email) {
      if (await _call({'op': 'email_start', 'email': _value.text.trim(), 'current_password': _password.text}) != null) {
        setState(() {
          _codeStep = true;
          _left = 'new';
          _password.clear();
        });
      }
      return;
    }
    final res = await _call({'op': 'phone_start', 'phone': _value.text.trim(), 'current_password': _password.text});
    final ticket = res?.data['ticket'];
    if (ticket is String && mounted) {
      context.push(
        '/verify-whatsapp',
        extra: (ticket: ticket, code: res!.data['code'] as String? ?? '', link: res.data['link'] as String? ?? '', purpose: 'phone_change', phone: null),
      );
    }
  }

  Future<void> _confirm() async {
    final res = await _call({'op': 'email_confirm', 'code': _code.text, 'left': _left});
    if (res == null) return;
    _code.clear();
    if (res.data['done'] != true) {
      setState(() => _left = res.data['left'] as String? ?? 'current');
      return;
    }
    try {
      await _db.auth.refreshSession();
    } catch (_) {}
    if (mounted) context.go('/settings', extra: 'email');
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).session?.user;
    final phoneAccount = (user?.email ?? '').endsWith('@phone.malaab.invalid');
    final current = phoneAccount ? null : user?.email;
    final title = _email
        ? (current != null ? st('settings.changeEmail') : st('settings.addEmail'))
        : ((user?.phone ?? '').isNotEmpty ? st('settings.changePhone') : st('settings.addPhone'));
    return FormPage(
      title: title,
      children: [
        if (_notice != null) Notice(_notice!.text, tone: _notice!.tone),
        if (!_codeStep) ...[
          Field(
            label: _email ? st('settings.newEmail') : st('settings.newPhone'),
            hint: _email ? null : st('settings.newPhoneHint'),
            controller: _value,
            keyboardType: _email ? TextInputType.emailAddress : TextInputType.phone,
            ltr: true,
            placeholder: _email ? 'name@example.com' : '07xx xxx xxxx',
            error: _fields['email'] ?? _fields['phone'],
          ),
          Field(
            label: st('settings.currentPassword'),
            hint: st('settings.currentPasswordHint'),
            controller: _password,
            password: true,
            autofill: const [AutofillHints.password],
            error: _fields['current_password'],
            action: TextInputAction.done,
          ),
          PrimaryButton(
            label: _email ? st('settings.sendEmailCode') : st('settings.verifyPhone'),
            busy: _busy,
            onPressed: _value.text.trim().isEmpty || _password.text.isEmpty ? null : _start,
          ),
        ] else ...[
          T(_left == 'new' ? st('settings.emailCodeSent', {'email': _value.text.trim()}) : st('settings.emailCodeCurrent', {'email': current ?? ''})),
          CodeField(controller: _code, label: st('settings.emailCode'), onDone: () => _code.text.length >= 6 ? _confirm() : null),
          if (_fields['code'] != null) T(_fields['code']!, color: context.colors.danger),
          PrimaryButton(label: st('settings.confirmEmail'), busy: _busy, onPressed: _code.text.length < 6 ? null : _confirm),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ResendButton(
                label: st('settings.resendEmailCode'),
                onResend: () async {
                  final sent = await _call({'op': 'email_resend'}) != null;
                  if (sent && mounted) setState(() => _notice = (tone: Tone.success, text: st('success.code_sent')));
                  return sent;
                },
              ),
              SmallButton(
                icon: PhRegular.pencilSimple,
                label: st('settings.otherEmail'),
                onTap: () => setState(() {
                  _codeStep = false;
                  _code.clear();
                }),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Deleting the account (the stores require it in the app): the same steps
/// and checks as the site's Settings → «حذف الحساب» (/api/app/delete-account).
class DeleteAccountScreen extends ConsumerStatefulWidget {
  const DeleteAccountScreen({super.key});

  @override
  ConsumerState<DeleteAccountScreen> createState() => _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends ConsumerState<DeleteAccountScreen> {
  Map<String, dynamic>? _preview;
  bool _loaded = false;
  final _reason = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;
  ({String name, String error})? _field;

  @override
  void initState() {
    super.initState();
    _password.addListener(() => setState(() {}));
    _confirm.addListener(() => setState(() {}));
    _db
        .rpc('my_account_deletion_preview')
        .then(
          (d) {
            if (mounted) {
              setState(() {
                _preview = d is Map<String, dynamic> ? d : null;
                _loaded = true;
              });
            }
          },
          onError: (_) {
            if (mounted) setState(() => _loaded = true);
          },
        );
  }

  @override
  void dispose() {
    _reason.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  String? _err(String n) => _field?.name == n ? fieldText(_field!.error) : null;

  Future<void> _submit() async {
    final ok = await confirmDialog(context, title: 'حذف حسابك نهائياً؟', body: 'لا يمكن التراجع عن هذا.', confirm: 'حذف', destructive: true);
    if (!ok || !mounted) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _field = null;
    });
    final auth = ref.read(authProvider)..leaving = true;
    final res = await siteApi('/api/app/delete-account', {'reason': _reason.text, 'password': _password.text, 'confirm': _confirm.text}, withSession: true);
    if (res.data['ok'] == true) return auth.left();
    auth.leaving = false;
    if (!mounted) return;
    setState(() => _busy = false);
    if (res.fieldName != null) return setState(() => _field = (name: res.fieldName!, error: res.fieldError ?? 'invalid'));
    setState(() => _error = res.error ?? 'generic');
  }

  @override
  Widget build(BuildContext context) {
    final p = _preview;
    final owns = ((p?['owns_venues'] as List?) ?? const []).whereType<String>().toList();
    final blocked = p?['admin'] == true
        ? 'أنت مدير في الموقع. اطلب من مدير آخر إزالة دور المدير عنك أولاً، ثم احذف حسابك.'
        : owns.isNotEmpty
        ? 'أنت مالك ملعب: ${owns.join('، ')}. انقل ملكيته إلى شخص آخر أو تواصل مع الإدارة أولاً.'
        : null;
    return FormPage(
      title: 'حذف الحساب',
      children: [
        if (!_loaded)
          const Skeleton(height: 160, radius: 22)
        else ...[
          Panel(
            children: [
              const T('يُحذف حسابك نهائياً، ولا يمكن استرجاعه.', weight: FontWeight.w700),
              T(
                'يُحذف معه: ملفك وصورتك ورقمك وبريدك، ورسائلك بصورها وتسجيلاتها، وأصدقاؤك ومكانك في المجموعات والفرق، والمباريات (${p?['matches'] ?? 0}) والبطولات (${p?['tournaments'] ?? 0}) التي نظّمتها.',
                muted: true,
              ),
              T(
                'يبقى دون اسمك: حجوزاتك في سجل الملاعب (${p?['bookings'] ?? 0}). القادمة منها (${p?['upcoming_bookings'] ?? 0}) تُلغى ويُبلَّغ الملعب.',
                muted: true,
              ),
            ],
          ),
          if (p == null) Notice(errorText('feature_not_ready'), tone: Tone.info),
          if (blocked != null)
            Notice(blocked, tone: Tone.info)
          else if (p != null) ...[
            if (_error != null) Notice(errorText(_error)),
            Field(label: 'سبب الحذف (اختياري)', controller: _reason, lines: 3, maxLength: 500),
            Field(
              label: 'كلمة المرور الحالية',
              controller: _password,
              password: true,
              autofill: const [AutofillHints.password],
              error: _err('current_password'),
            ),
            Field(label: 'اكتب كلمة حذف للتأكيد', controller: _confirm, error: _err('confirm'), action: TextInputAction.done),
            _DangerButton(label: 'حذف حسابي نهائياً', busy: _busy, onTap: _password.text.isEmpty || _confirm.text.isEmpty ? null : _submit),
          ],
        ],
      ],
    );
  }
}
