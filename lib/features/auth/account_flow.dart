import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;
import 'package:url_launcher/url_launcher.dart';

import '../../core/errors.dart';
import '../../core/session.dart';
import '../../core/site_api.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../ui/bits.dart';
import '../../ui/form.dart';
import 'step_page.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/resend_button.dart';

/// Where a code is waiting: the e-mail it went to and why.
/// "signup", "recovery" (a forgotten password) or "change" (the signed-in
/// member's own, from settings).
typedef EmailCode = ({String email, String purpose});

/// A code to send from the number's WhatsApp: the site's ticket, the code, and
/// the link that opens WhatsApp with it typed in. [phone]: the number typed,
/// for a password reset, so a new code can be asked for.
typedef WhatsappCode = ({String ticket, String code, String link, String purpose, String? phone});

/// The WhatsApp code in a site answer (`next: whatsapp`), or null.
WhatsappCode? whatsappCodeOf(Map<String, dynamic> d, {required String purpose, String? phone}) {
  final ticket = d['ticket'], code = d['code'], link = d['link'];
  if (ticket is! String || code is! String || link is! String) return null;
  return (ticket: ticket, code: code, link: link, purpose: purpose, phone: phone);
}

/// What a password-reset code opened. It only chooses the new password: it
/// lives in this screen's memory, never as the phone's sign-in, so closing the
/// app at any point leaves the member signed out.
typedef ResetSession = ({String accessToken, String refreshToken, bool secondStep});

/// The reset session in a site answer, or null when it holds none.
ResetSession? resetSessionOf(Map<String, dynamic> d) {
  final access = d['accessToken'], refresh = d['refreshToken'];
  if (d['next'] != 'new_password' || access is! String || refresh is! String) return null;
  return (accessToken: access, refreshToken: refresh, secondStep: d['secondStep'] == true);
}

/// A new account, as on the site: by WhatsApp number (the main way; the code is
/// then sent from that number's WhatsApp) or by e-mail (then the e-mailed
/// code). The site checks everything (/api/app/sign-up).
class SignUpScreen extends ConsumerStatefulWidget {
  const SignUpScreen({super.key});

  @override
  ConsumerState<SignUpScreen> createState() => _SignUpScreenState();
}

class _SignUpScreenState extends ConsumerState<SignUpScreen> {
  String _method = 'whatsapp';
  final _name = TextEditingController();
  final _username = TextEditingController();
  final _login = TextEditingController();
  final _password = TextEditingController();
  bool _terms = false;
  bool _busy = false;
  String? _error;
  ({String name, String error})? _field;

  @override
  void initState() {
    super.initState();
    for (final c in [_name, _username, _login, _password]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _username, _login, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _err(String n) => _field?.name == n ? fieldText(_field!.error) : null;

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _field = null;
    });
    final res = await siteApi('/api/app/sign-up', {
      'method': _method,
      'display_name': _name.text.trim(),
      'username': _username.text.trim(),
      _method == 'whatsapp' ? 'phone' : 'email': _login.text.trim(),
      'password': _password.text,
      'accept_terms': _terms,
    });
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (res.fieldName != null) _field = (name: res.fieldName!, error: res.fieldError ?? 'invalid');
      if (res.error != null && res.fieldName == null) _error = res.error;
    });
    if (!res.ok) return;
    final d = res.data;
    if (d['next'] == 'whatsapp') {
      context.push(
        '/verify-whatsapp',
        extra: (ticket: d['ticket'] as String, code: d['code'] as String, link: d['link'] as String, purpose: 'signup', phone: null),
      );
    } else if (d['next'] == 'email_code') {
      context.push('/verify-email', extra: (email: d['email'] as String? ?? _login.text.trim(), purpose: 'signup'));
    } else if (d['accessToken'] is String && d['refreshToken'] is String) {
      if (await ref.read(authProvider).adoptSession(d['accessToken'] as String, d['refreshToken'] as String) && mounted) context.go('/onboarding');
    }
  }

  // The steps: who you are, how we reach you, a password; then the code (its own page).
  int _step = 0;
  bool _forward = true;
  static const _fieldStep = {'display_name': 0, 'username': 0, 'phone': 1, 'email': 1, 'password': 2, 'accept_terms': 2};

  bool get _stepReady => switch (_step) {
    0 => _name.text.trim().isNotEmpty && _username.text.trim().isNotEmpty,
    1 => _login.text.trim().isNotEmpty,
    _ => _password.text.isNotEmpty && _terms,
  };

  void _toStep(int s) {
    FocusScope.of(context).unfocus();
    setState(() {
      _forward = s > _step;
      _step = s;
    });
  }

  Future<void> _advance() async {
    if (_step < 2) return _toStep(_step + 1);
    await _submit();
    // A field the site refused: back to the step that has it.
    final at = _fieldStep[_field?.name];
    if (mounted && at != null && at != _step) _toStep(at);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final whatsapp = _method == 'whatsapp';
    final (art, title, subtitle) = switch (_step) {
      0 => ('assets/images/welcome/card.webp', 'شنو اسمك؟', 'هذا الاسم يشوفه اللاعبون بالمباريات والفرق.'),
      1 =>
        whatsapp
            ? ('assets/images/welcome/phone.webp', 'رقم واتساب مالتك', 'نرسل لك رمز التحقق على واتساب.')
            : ('assets/images/welcome/envelope.webp', 'بريدك الإلكتروني', 'نرسل لك رمزًا من 6 أرقام على بريدك.'),
      _ => ('assets/images/welcome/card.webp', 'اختر كلمة مرور', st('auth.passwordHint')),
    };
    final fields = switch (_step) {
      0 => [
        Field(label: 'الاسم الظاهر', controller: _name, autofill: const [AutofillHints.name], maxLength: 40, error: _err('display_name')),
        Field(
          label: 'اسم المستخدم',
          controller: _username,
          ltr: true,
          maxLength: 20,
          keyboardType: TextInputType.visiblePassword,
          autofill: const [AutofillHints.newUsername],
          hint: 'حروف إنجليزية وأرقام و _',
          error: _err('username'),
          formatters: [_LowerNoAt()],
        ),
      ],
      1 => [
        Segmented<String>(
          options: const [('whatsapp', 'واتساب'), ('email', 'البريد الإلكتروني')],
          value: _method,
          onChanged: (m) => setState(() {
            _method = m;
            _login.clear();
          }),
        ),
        const SizedBox(height: 14),
        whatsapp
            ? Field(
                key: const ValueKey('phone'),
                label: 'رقم واتساب',
                controller: _login,
                placeholder: '07XXXXXXXXX',
                keyboardType: TextInputType.phone,
                ltr: true,
                autofill: const [AutofillHints.telephoneNumber],
                error: _err('phone'),
              )
            : Field(
                key: const ValueKey('email'),
                label: 'البريد الإلكتروني',
                controller: _login,
                keyboardType: TextInputType.emailAddress,
                ltr: true,
                autofill: const [AutofillHints.email],
                error: _err('email'),
              ),
        if (whatsapp) ...[
          const SizedBox(height: 8),
          const T('بالتسجيل بواتساب تصلك عروض الملاعب وأخبار التطبيق على واتساب، وتگدر توقفها من الإعدادات.', muted: true, size: 13),
        ],
      ],
      _ => [
        Field(
          label: 'كلمة المرور',
          controller: _password,
          password: true,
          autofill: const [AutofillHints.newPassword],
          error: _err('password'),
          action: TextInputAction.done,
        ),
        const SizedBox(height: 6),
        SwitchRow(label: 'أوافق على الشروط وسياسة الخصوصية', value: _terms, onChanged: (v) => setState(() => _terms = v)),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: () => context.push('/legal/terms'),
            child: T('اقرأ الشروط وسياسة الخصوصية', color: c.accentText, weight: FontWeight.w600),
          ),
        ),
        if (_err('accept_terms') != null) T(_err('accept_terms')!, color: c.danger),
      ],
    };
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _step > 0) _toStep(_step - 1);
      },
      child: StepPage(
        step: _step,
        total: 4,
        forward: _forward,
        art: art,
        title: title,
        subtitle: subtitle,
        onBack: _step > 0 ? () => _toStep(_step - 1) : null,
        action: _step < 2 ? 'متابعة' : (whatsapp ? 'أرسل الرمز على واتساب' : 'أرسل الرمز على بريدي'),
        busy: _busy,
        onAction: _stepReady ? _advance : null,
        footer: _step == 0 ? const HaveAccount() : null,
        children: [
          if (_error != null) ...[Notice(errorText(_error)), const SizedBox(height: 12)],
          ...fields,
        ],
      ),
    );
  }
}

/// Usernames: lower case, no leading @.
class _LowerNoAt extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final t = newValue.text.replaceFirst(RegExp(r'^@+'), '').toLowerCase();
    if (t == newValue.text) return newValue;
    return TextEditingValue(
      text: t,
      selection: TextSelection.collapsed(offset: t.length),
    );
  }
}

/// A forgotten password: by the account's WhatsApp number (a code sent from
/// it) or its e-mail (a code e-mailed).
class ForgotScreen extends StatefulWidget {
  const ForgotScreen({super.key});

  @override
  State<ForgotScreen> createState() => _ForgotScreenState();
}

class _ForgotScreenState extends State<ForgotScreen> {
  String _method = 'phone';
  final _login = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _login.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _login.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final res = await siteApi('/api/app/forgot', {_method: _login.text.trim()});
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (res.fieldError != null) {
        _error = fieldText(res.fieldError!);
      } else if (res.error != null) {
        _error = errorText(res.error);
      }
    });
    if (!res.ok) return;
    final d = res.data;
    if (d['next'] == 'whatsapp') {
      final code = whatsappCodeOf(d, purpose: 'reset', phone: _login.text.trim());
      if (code != null) context.push('/verify-whatsapp', extra: code);
    } else {
      context.push('/verify-email', extra: (email: _login.text.trim(), purpose: 'recovery'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final phone = _method == 'phone';
    return FormPage(
      title: 'نسيت كلمة المرور',
      children: [
        Segmented<String>(
          options: const [('phone', 'رقم واتساب'), ('email', 'البريد الإلكتروني')],
          value: _method,
          onChanged: (m) => setState(() {
            _method = m;
            _login.clear();
          }),
        ),
        if (_error != null) Notice(_error!),
        phone
            ? Field(
                key: const ValueKey('phone'),
                label: 'رقم واتساب الحساب',
                controller: _login,
                placeholder: '07XXXXXXXXX',
                keyboardType: TextInputType.phone,
                ltr: true,
                action: TextInputAction.go,
                onSubmitted: (_) => _submit(),
              )
            : Field(
                key: const ValueKey('email'),
                label: 'بريد الحساب',
                controller: _login,
                keyboardType: TextInputType.emailAddress,
                ltr: true,
                action: TextInputAction.go,
                onSubmitted: (_) => _submit(),
              ),
        PrimaryButton(label: 'متابعة', busy: _busy, onPressed: _login.text.trim().isEmpty ? null : _submit),
      ],
    );
  }
}

/// The code e-mailed for a new account or a password reset (/api/app/email-code),
/// and sending another.
class VerifyEmailScreen extends ConsumerStatefulWidget {
  const VerifyEmailScreen({super.key, required this.target});

  final EmailCode target;

  @override
  ConsumerState<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends ConsumerState<VerifyEmailScreen> {
  final _code = TextEditingController();
  bool _busy = false;
  bool _resending = false;
  ({Tone tone, String text})? _message;

  @override
  void initState() {
    super.initState();
    _code.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  /// A new password is what follows (forgotten, or changed from settings).
  bool get _recovery => widget.target.purpose != 'signup';

  Future<void> _submit() async {
    if (_code.text.replaceAll(RegExp(r'\D'), '').length < 6 || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final res = await siteApi('/api/app/email-code', {'email': widget.target.email, 'code': _code.text.trim(), 'purpose': _recovery ? 'recovery' : 'signup'});
    if (!mounted) return;
    setState(() => _busy = false);
    final access = res.data['accessToken'], refresh = res.data['refreshToken'];
    if (res.fieldError != null) return setState(() => _message = (tone: Tone.danger, text: fieldText(res.fieldError!)));
    if (!res.ok || access is! String || refresh is! String) return setState(() => _message = (tone: Tone.danger, text: errorText(res.error)));
    if (_recovery) {
      // Not a sign-in: what the code opened goes to the next screen only.
      final session = resetSessionOf(res.data);
      if (session == null) return setState(() => _message = (tone: Tone.danger, text: errorText(null)));
      context.pushReplacement('/new-password', extra: session);
      return;
    }
    if (await ref.read(authProvider).adoptSession(access, refresh) && mounted) context.go('/onboarding');
  }

  /// True when a new code is on its way.
  Future<bool> _resend() async {
    if (_resending) return false;
    setState(() {
      _resending = true;
      _message = null;
    });
    // A password reset's code is asked for again as the first time.
    final res = _recovery
        ? await siteApi('/api/app/forgot', {'email': widget.target.email})
        : await siteApi('/api/app/email-code', {'email': widget.target.email, 'resend': true});
    if (!mounted) return false;
    final sent = res.data['ok'] == true || (_recovery && res.data['next'] == 'email_code');
    setState(() {
      _resending = false;
      if (sent) {
        // Forgotten: the same words whether or not the address has an account.
        _message = (tone: Tone.success, text: widget.target.purpose == 'recovery' ? st('success.reset_sent') : 'أرسلنا رمزاً جديداً.');
      } else {
        _message = (tone: Tone.danger, text: errorText(_recovery && res.error == 'rate_limited' ? 'resend_too_soon' : res.error));
      }
    });
    return sent;
  }

  @override
  Widget build(BuildContext context) {
    final ready = _code.text.replaceAll(RegExp(r'\D'), '').length >= 6;
    // Creating an account: the code is its fourth step.
    if (widget.target.purpose == 'signup') {
      return StepPage(
        step: 3,
        total: 4,
        art: 'assets/images/welcome/envelope.webp',
        title: 'تأكيد بريدك',
        subtitle: 'اكتب الرمز اللي وصلك على ${widget.target.email}.',
        action: 'تأكيد',
        busy: _busy,
        onAction: ready ? _submit : null,
        footer: TextButton(
          onPressed: _resend,
          child: const T('ما وصلني؟ أرسل رمزًا جديدًا', weight: FontWeight.w600),
        ),
        children: [
          if (_message != null) ...[Notice(_message!.text, tone: _message!.tone), const SizedBox(height: 12)],
          CodeField(controller: _code, onDone: _submit),
        ],
      );
    }
    final own = widget.target.purpose == 'change';
    return FormPage(
      title: own ? st('settings.changePassword') : 'رمز استعادة كلمة المرور',
      children: [
        T(
          own
              ? 'أرسلنا رمزاً إلى بريدك ${widget.target.email}. اكتبه هنا لتختار كلمة مرور جديدة.'
              : 'إذا كان هناك حساب بالبريد ${widget.target.email}، فسيصلك رمز خلال دقائق. اكتبه هنا لتختار كلمة مرور جديدة.',
          muted: true,
        ),
        if (_message != null) Notice(_message!.text, tone: _message!.tone),
        CodeField(controller: _code, onDone: _submit),
        PrimaryButton(label: 'تأكيد', busy: _busy, onPressed: ready ? _submit : null),
        Center(
          child: ResendButton(label: 'إعادة إرسال الرمز', onResend: _resend),
        ),
      ],
    );
  }
}

/// A one-time code: large digits, the phone offers the code from its messages.
class CodeField extends StatelessWidget {
  const CodeField({super.key, required this.controller, this.onDone, this.length = 10, this.label = 'الرمز'});

  final TextEditingController controller;
  final VoidCallback? onDone;
  final int length;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      label: label,
      child: TextField(
        controller: controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        autofillHints: const [AutofillHints.oneTimeCode],
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(length)],
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => onDone?.call(),
        style: TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontSize: 30, letterSpacing: 8, fontWeight: FontWeight.w700, color: c.ink),
        decoration: const InputDecoration(hintText: '••••••'),
      ),
    );
  }
}

const _whatsappStates = {
  'expired': 'انتهت صلاحية الرمز. ابدأ من جديد.',
  'phone_taken': 'هذا الرقم مرتبط بحساب آخر في الملعب.',
  'no_account': 'لا يوجد حساب بهذا الرقم.',
  'missing': 'لم نجد هذا التحقق. ابدأ من جديد.',
};

/// Waiting for the code from the number's WhatsApp (as the site's
/// /verify-whatsapp): the code, a button that opens WhatsApp with it typed in,
/// and a quiet check every two seconds (/api/app/whatsapp). Then onboarding
/// after a sign-up, a new password after a reset, or back to settings after
/// a number change.
class VerifyWhatsappScreen extends ConsumerStatefulWidget {
  const VerifyWhatsappScreen({super.key, required this.target});

  final WhatsappCode target;

  @override
  ConsumerState<VerifyWhatsappScreen> createState() => _VerifyWhatsappScreenState();
}

class _VerifyWhatsappScreenState extends ConsumerState<VerifyWhatsappScreen> {
  Timer? _timer;
  bool _done = false;

  /// The code was accepted and the next screen is opening.
  bool _opened = false;
  bool _asking = false;
  bool _copied = false;
  String? _problem;
  ({Tone tone, String text})? _message;

  /// The code on the screen: a password reset may ask for another.
  late WhatsappCode _target = widget.target;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  void _wait() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _check());
  }

  /// A new code for the same number (the first one expired, or was lost).
  Future<bool> _renew() async {
    final res = await siteApi('/api/app/forgot', {'phone': _target.phone});
    if (!mounted) return false;
    final next = whatsappCodeOf(res.data, purpose: _target.purpose, phone: _target.phone);
    if (next == null || _opened) {
      if (!_opened) setState(() => _message = (tone: Tone.danger, text: errorText(res.error)));
      return false;
    }
    setState(() {
      _target = next;
      _problem = null;
      _copied = false;
      _done = false;
      _message = (tone: Tone.success, text: st('success.wa_new_code'));
    });
    _wait();
    return true;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    if (_done || _asking) return;
    _asking = true;
    final ticket = _target.ticket;
    final res = await siteApi('/api/app/whatsapp', {'ticket': ticket});
    _asking = false;
    // An answer about a code that was replaced meanwhile says nothing about the new one.
    if (!mounted || _done || ticket != _target.ticket) return;
    final state = res.data['state'] as String?;
    if (state == 'pending' || !res.ok) return;
    _done = true;
    _timer?.cancel();
    final d = res.data;
    if (state == 'done' && d['next'] == 'settings') {
      // A new number for this account: it is the account's now; the session learns it.
      try {
        await Supabase.instance.client.auth.refreshSession();
      } catch (_) {}
      if (mounted) context.go('/settings', extra: 'phone');
      return;
    }
    if (state == 'done' && d['accessToken'] is String && d['refreshToken'] is String) {
      _opened = true;
      HapticFeedback.mediumImpact();
      // A new password: not a sign-in, what the code opened goes to the next screen only.
      final reset = resetSessionOf(d);
      if (reset != null) {
        context.pushReplacement('/new-password', extra: reset);
      } else if (await ref.read(authProvider).adoptSession(d['accessToken'] as String, d['refreshToken'] as String) && mounted) {
        context.go('/onboarding');
      }
      return;
    }
    setState(() => _problem = _whatsappStates[state] ?? _whatsappStates['missing']);
  }

  Widget _codeBox(Palette c, WhatsappCode t) {
    return Panel(
      children: [
        const T('الرمز', muted: true, size: 13, align: TextAlign.center),
        Semantics(
          button: true,
          label: 'الرمز ${t.code}، اضغط للنسخ',
          excludeSemantics: true,
          child: Tap(
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: t.code));
              HapticFeedback.selectionClick();
              if (mounted) setState(() => _copied = true);
            },
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                t.code,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: Fonts.score,
                  fontFeatures: Fonts.tabular,
                  fontSize: 38,
                  letterSpacing: 4,
                  fontWeight: FontWeight.w700,
                  color: c.accentText,
                ),
              ),
            ),
          ),
        ),
        T(_copied ? 'نُسخ الرمز' : 'اضغط على الرمز لنسخه', muted: true, size: 12, align: TextAlign.center),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = _target;
    final renew = t.phone == null
        ? null
        : Center(
            child: ResendButton(label: st('auth.waNewCode'), onResend: _renew),
          );
    if (t.purpose == 'signup' && _problem == null) {
      return StepPage(
        step: 3,
        total: 4,
        art: 'assets/images/welcome/phone.webp',
        title: 'أرسل الرمز من واتساب',
        subtitle: 'اضغط الزر، يفتح واتساب والرمز مكتوب، بس اضغط إرسال. نكمل وحدنا لمّا يوصل.',
        action: 'افتح واتساب وأرسل الرمز',
        onAction: () => launchUrl(Uri.parse(t.link), mode: LaunchMode.externalApplication),
        footer: const Padding(
          padding: EdgeInsets.only(top: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(width: 16, height: 16, child: CircularProgressIndicator.adaptive(strokeWidth: 2)),
              SizedBox(width: 10),
              Flexible(child: T('ننتظر وصول الرمز', muted: true)),
            ],
          ),
        ),
        children: [_codeBox(c, t)],
      );
    }
    return FormPage(
      title: 'التحقق بواتساب',
      children: [
        if (_problem != null) ...[
          Notice(_problem!),
          ?renew,
          WideButton(icon: PhRegular.arrowRight, label: 'رجوع', onTap: () => context.pop()),
        ] else ...[
          const T('أرسل هذا الرمز من واتساب رقمك', size: 20, weight: FontWeight.w700),
          const T('اضغط الزر: يفتح واتساب والرمز مكتوب، فقط اضغط إرسال. نكمل وحدنا حين يصل.', muted: true),
          if (_message != null) Notice(_message!.text, tone: _message!.tone),
          _codeBox(c, t),
          PrimaryButton(
            label: 'افتح واتساب وأرسل الرمز',
            onPressed: () => launchUrl(Uri.parse(t.link), mode: LaunchMode.externalApplication),
          ),
          const Center(child: CircularProgressIndicator.adaptive()),
          const T('ننتظر وصول الرمز…', muted: true, align: TextAlign.center),
          ?renew,
        ],
      ],
    );
  }
}

/// The new password, with what the code opened (/api/app/password, recorded as
/// on the site). A forgotten one: every session of the account ends and the
/// member signs in with it. From settings: this phone stays signed in, alone.
class NewPasswordScreen extends ConsumerStatefulWidget {
  const NewPasswordScreen({super.key, required this.session});

  final ResetSession session;

  @override
  ConsumerState<NewPasswordScreen> createState() => _NewPasswordScreenState();
}

class _NewPasswordScreenState extends ConsumerState<NewPasswordScreen> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _appCode = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final c in [_password, _confirm, _appCode]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [_password, _confirm, _appCode]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _ready => _password.text.isNotEmpty && _confirm.text.isNotEmpty && (!widget.session.secondStep || _appCode.text.length >= 6);

  Future<void> _submit() async {
    if (!_ready || _busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final auth = ref.read(authProvider);
    final signedIn = auth.signedIn;
    final res = await siteApi('/api/app/password', {
      'password': _password.text,
      'confirm': _confirm.text,
      'accessToken': widget.session.accessToken,
      'refreshToken': widget.session.refreshToken,
      if (widget.session.secondStep) 'app_code': _appCode.text,
      'reset': !signedIn,
    });
    if (!mounted) return;
    if (res.data['ok'] != true) {
      return setState(() {
        _busy = false;
        _error = res.fieldError != null ? fieldText(res.fieldError!) : errorText(res.error == 'not_authenticated' ? 'reset_link_expired' : res.error);
      });
    }
    HapticFeedback.mediumImpact();
    if (!signedIn) return context.go('/sign-in', extra: 'password');
    // Changed from settings: the old session ended with the change; this one carries on.
    final next = res.data['session'];
    final kept = next is Map && await auth.adoptSession('${next['accessToken']}', '${next['refreshToken']}');
    if (!kept) await auth.signOut();
    if (mounted) kept ? context.go('/settings', extra: 'password') : context.go('/sign-in', extra: 'password');
  }

  @override
  Widget build(BuildContext context) {
    return FormPage(
      title: 'كلمة مرور جديدة',
      children: [
        if (_error != null) Notice(_error!),
        Field(label: 'كلمة المرور الجديدة', controller: _password, password: true, autofill: const [AutofillHints.newPassword], hint: st('auth.passwordHint')),
        Field(label: 'أعد كتابتها', controller: _confirm, password: true, autofill: const [AutofillHints.newPassword], action: TextInputAction.done),
        if (widget.session.secondStep)
          Field(
            label: st('auth.appCode'),
            hint: st('auth.appCodeHint'),
            controller: _appCode,
            keyboardType: TextInputType.number,
            ltr: true,
            maxLength: 6,
            formatters: [FilteringTextInputFormatter.digitsOnly],
          ),
        PrimaryButton(label: 'حفظ كلمة المرور', busy: _busy, onPressed: _ready ? _submit : null),
      ],
    );
  }
}

/// Settings → «تغيير كلمة المرور»: a code first, as for a forgotten one, to the
/// member's own e-mail or from their own WhatsApp number.
class ChangePasswordScreen extends ConsumerStatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  ConsumerState<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends ConsumerState<ChangePasswordScreen> {
  String? _busy;
  String? _error;

  Future<void> _send({String? email, String? phone}) async {
    if (_busy != null) return;
    setState(() {
      _busy = email != null ? 'email' : 'phone';
      _error = null;
    });
    final res = await siteApi('/api/app/forgot', {'email': ?email, 'phone': ?phone});
    if (!mounted) return;
    setState(() => _busy = null);
    if (email != null && res.data['next'] == 'email_code') {
      context.push('/verify-email', extra: (email: email, purpose: 'change'));
      return;
    }
    final code = phone == null ? null : whatsappCodeOf(res.data, purpose: 'change', phone: phone);
    if (code != null) {
      context.push('/verify-whatsapp', extra: code);
      return;
    }
    setState(() => _error = errorText(res.error == 'rate_limited' ? 'resend_too_soon' : res.error));
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).session?.user;
    final address = user?.email ?? '', number = user?.phone ?? '';
    final email = address.isEmpty || address.endsWith('@phone.malaab.invalid') ? null : address;
    final phone = number.isEmpty ? null : number;
    return FormPage(
      title: st('settings.changePassword'),
      children: [
        if (_error != null) Notice(_error!),
        if (email == null && phone == null) T(st('settings.passwordChangeUnavailable'), muted: true),
        if (email != null)
          Panel(
            children: [
              T(st('settings.passwordCodeEmail', {'email': email}), muted: true),
              PrimaryButton(
                label: st('settings.passwordSendEmail'),
                busy: _busy == 'email',
                onPressed: () => _send(email: email),
              ),
            ],
          ),
        if (phone != null)
          Panel(
            children: [
              T(st('settings.passwordCodeWhatsapp', {'phone': '\u2066+$phone\u2069'}), muted: true),
              PrimaryButton(
                label: st('settings.passwordSendWhatsapp'),
                busy: _busy == 'phone',
                onPressed: () => _send(phone: '+$phone'),
              ),
            ],
          ),
      ],
    );
  }
}

/// The site's policy pages (the same texts), inside the app.
class LegalScreen extends StatelessWidget {
  const LegalScreen({super.key, required this.page});

  final String page;

  static const _keys = {'terms': 'terms', 'privacy': 'privacy', 'safety': 'safety', 'account-deletion': 'accountDeletion'};

  @override
  Widget build(BuildContext context) {
    final key = _keys[page];
    final content = key == null ? null : Texts.instance.node('legal.$key');
    if (content is! Map) {
      return const FormPage(
        title: 'الصفحة غير موجودة',
        children: [EmptyState(icon: PhFill.fileX, title: 'الصفحة غير موجودة')],
      );
    }
    final sections = (content['sections'] as List? ?? const []).whereType<Map>();
    return FormPage(
      title: content['title'] as String? ?? '',
      gap: 18,
      children: [
        T(content['intro'] as String? ?? '', muted: true),
        for (final s in sections)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              T(s['heading'] as String? ?? '', size: 17, weight: FontWeight.w700),
              const SizedBox(height: 6),
              T(s['body'] as String? ?? '', muted: true),
            ],
          ),
      ],
    );
  }
}
