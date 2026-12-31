import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:go_router/go_router.dart';

import '../../core/errors.dart';
import '../../core/session.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../ui/bits.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/logo.dart';
import '../../ui/form.dart';

/// Is this text an e-mail or a phone number? An "@", or a Latin letter at the
/// start, means an e-mail; digits, spaces, dashes and a leading "+" a phone.
String detectMethod(String login) {
  final t = login.trim();
  if (t.isEmpty) return 'phone';
  if (t.contains('@')) return 'email';
  if (RegExp(r'^[A-Za-z]').hasMatch(t)) return 'email';
  if (RegExp(r'^[+\d\s\-٠-٩]+$').hasMatch(t)) return 'phone';
  return 'email';
}

/// Signing in: one field that takes a WhatsApp number or an e-mail; the app
/// works out which from the text itself.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key, this.passwordChanged = false});

  /// Just chose a new password with a code: it is typed here once.
  final bool passwordChanged;

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _login = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _busy = false;
  bool _hidden = true;
  String? _error;
  ({String name, String error})? _field;

  @override
  void initState() {
    super.initState();
    _login.addListener(() => setState(() {}));
    _password.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _login.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || _login.text.trim().isEmpty || _password.text.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _field = null;
    });
    final r = await ref.read(authProvider).signIn(detectMethod(_login.text), _login.text.trim(), _password.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r.fieldName != null && r.fieldError != null) {
        _field = (name: r.fieldName!, error: r.fieldError!);
      } else if (r.error != null) {
        _error = r.error;
      }
    });
    if (r.error == null) HapticFeedback.mediumImpact();
    // On success the router moves on by itself (it listens to the session).
  }

  String? _fieldErr(List<String> names) => _field != null && names.contains(_field!.name) ? fieldText(_field!.error) : null;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final phone = detectMethod(_login.text) == 'phone';
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Rise(child: const Center(child: BrandLogo(height: 216))),
                    const SizedBox(height: 26),
                    // Signed out a moment ago, by the admins or by deleting the account: why.
                    ValueListenableBuilder(
                      valueListenable: accountEndedBy,
                      builder: (_, ended, _) => ended == null
                          ? const SizedBox.shrink()
                          : Padding(
                              padding: const EdgeInsets.only(bottom: 16),
                              child: ended == 'self'
                                  ? Notice(st('auth.accountDeleted'), tone: Tone.success)
                                  : Notice(st(ended == 'deleted' ? 'auth.accountDeletedByAdmin' : 'auth.accountSuspendedByAdmin')),
                            ),
                    ),
                    if (_error != null) ...[
                      Notice(errorText(_error)),
                      const SizedBox(height: 16),
                    ] else if (widget.passwordChanged) ...[
                      Notice(st('auth.passwordChangedSignIn'), tone: Tone.success),
                      const SizedBox(height: 16),
                    ],
                    _Label('رقم واتساب أو البريد الإلكتروني'),
                    TextField(
                      controller: _login,
                      // One keyboard for both: letters, digits and @, and it never changes
                      // while typing (a number pad has no letters, so an e-mail could not be
                      // written once the first character was a digit).
                      keyboardType: TextInputType.emailAddress,
                      autofillHints: [phone ? AutofillHints.telephoneNumber : AutofillHints.email, AutofillHints.username],
                      autocorrect: false,
                      enableSuggestions: false,
                      textCapitalization: TextCapitalization.none,
                      textInputAction: TextInputAction.next,
                      textDirection: _login.text.isEmpty ? null : TextDirection.ltr,
                      onSubmitted: (_) => _passwordFocus.requestFocus(),
                      decoration: InputDecoration(hint: const Hint('07XXXXXXXXX أو name@example.com'), errorText: _fieldErr(['phone', 'email'])),
                    ),
                    const SizedBox(height: 16),
                    _Label('كلمة المرور'),
                    TextField(
                      controller: _password,
                      focusNode: _passwordFocus,
                      obscureText: _hidden,
                      autofillHints: const [AutofillHints.password],
                      textInputAction: TextInputAction.go,
                      onSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        errorText: _fieldErr(['password']),
                        suffixIcon: IconButton(
                          tooltip: _hidden ? 'إظهار كلمة المرور' : 'إخفاء كلمة المرور',
                          icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined, color: c.muted),
                          onPressed: () => setState(() => _hidden = !_hidden),
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
                    PrimaryButton(label: 'تسجيل الدخول', busy: _busy, onPressed: _login.text.trim().isEmpty || _password.text.isEmpty ? null : _submit),
                    const SizedBox(height: 6),
                    TextButton(
                      onPressed: () => context.push('/forgot'),
                      child: T('نسيت كلمة المرور؟', color: c.accentText, weight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    WideButton(icon: PhFill.userPlus, label: 'إنشاء حساب جديد', onTap: () => context.push('/sign-up')),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6, right: 4, left: 4),
    child: T(text, weight: FontWeight.w600, size: 14),
  );
}

/// The code from the authenticator app, for members who turned it on.
class SecondStepScreen extends ConsumerStatefulWidget {
  const SecondStepScreen({super.key});

  @override
  ConsumerState<SecondStepScreen> createState() => _SecondStepScreenState();
}

class _SecondStepScreenState extends ConsumerState<SecondStepScreen> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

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

  bool get _ready => _code.text.replaceAll(RegExp(r'\D'), '').length >= 6;

  Future<void> _submit() async {
    if (!_ready || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final e = await ref.read(authProvider).verifySecondStep(_code.text.replaceAll(RegExp(r'\D'), ''));
    if (mounted) {
      setState(() {
        _busy = false;
        _error = e;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const T('التحقق بخطوتين', size: 24, weight: FontWeight.w700),
                  const SizedBox(height: 6),
                  const T('افتح تطبيق المصادقة واكتب الرمز المكوّن من 6 أرقام.', muted: true),
                  const SizedBox(height: 18),
                  if (_error != null) ...[Notice(fieldText(_error!)), const SizedBox(height: 12)],
                  TextField(
                    controller: _code,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    maxLength: 8,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontSize: 28, letterSpacing: 6),
                    onSubmitted: (_) => _submit(),
                    decoration: const InputDecoration(hintText: 'الرمز', counterText: ''),
                  ),
                  const SizedBox(height: 18),
                  PrimaryButton(label: 'تأكيد', busy: _busy, onPressed: _ready ? _submit : null),
                  TextButton(onPressed: () => ref.read(authProvider).signOut(), child: const T('الخروج', muted: true)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
