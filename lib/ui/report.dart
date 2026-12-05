import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/errors.dart';
import '../core/texts.dart';
import '../core/theme.dart';
import '../data/repository.dart' show dbCode;
import 'form.dart';
import 'glass.dart';
import 'icons.dart';
import 'kit.dart';

const _categories = ['spam', 'harassment', 'fake_listing', 'fraudulent_booking', 'inappropriate_content', 'unsafe_behavior', 'other'];

/// «إبلاغ»: a quiet link that opens the report sheet (the site's ReportButton).
class ReportLink extends StatelessWidget {
  const ReportLink({super.key, required this.target, required this.id});

  /// match, user, venue, team, message, tournament.
  final String target;
  final String id;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return TextButton.icon(
      onPressed: () => openReport(context, target, id),
      icon: Icon(PhRegular.flag, size: 16, color: c.faint),
      label: T(st('report.open'), color: c.faint),
    );
  }
}

/// Opens the report sheet for [target] [id] (a message from its menu, say).
Future<void> openReport(BuildContext context, String target, String id) => showGlassSheet<void>(
  context,
  builder: (_) => _ReportSheet(target: target, id: id),
);

/// Reporting something to the moderators (create_report); the person
/// reported is never told who.
class _ReportSheet extends StatefulWidget {
  const _ReportSheet({required this.target, required this.id});

  final String target, id;

  @override
  State<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<_ReportSheet> {
  String? _category;
  final _details = TextEditingController();
  bool _busy = false, _done = false;
  String? _error;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await Supabase.instance.client.rpc(
        'create_report',
        params: {
          'p_target_type': widget.target,
          'p_target_id': widget.id,
          'p_category': _category,
          if (_details.text.trim().isNotEmpty) 'p_details': _details.text.trim(),
        },
      );
      HapticFeedback.mediumImpact();
      if (mounted) setState(() => _done = true);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(dbCode(e)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            T(st('report.title'), size: 18, weight: FontWeight.w700),
            const SizedBox(height: 12),
            if (_done) ...[
              Notice(st('success.report_submitted'), tone: Tone.success),
              const SizedBox(height: 12),
              PrimaryButton(label: 'تم', onPressed: () => Navigator.pop(context)),
            ] else ...[
              T(st('report.description'), muted: true),
              if (_error != null) ...[const SizedBox(height: 12), Notice(_error!)],
              const SizedBox(height: 14),
              T(st('report.category'), weight: FontWeight.w700),
              const SizedBox(height: 8),
              Choice<String>(
                options: [for (final x in _categories) (x, st('report.categories.$x'))],
                selected: {?_category},
                onChanged: (s) => setState(() => _category = s.firstOrNull),
              ),
              const SizedBox(height: 14),
              Field(label: st('report.details'), controller: _details, lines: 4, maxLength: 1000),
              const SizedBox(height: 14),
              Tap(
                onTap: _category == null || _busy ? null : _send,
                haptic: true,
                label: st('report.submit'),
                child: LiquidGlass(
                  radius: null,
                  tint: _category == null ? c.lineStrong : c.danger,
                  tintStrength: 0.92,
                  interactive: _category != null,
                  child: Container(
                    height: 52,
                    alignment: Alignment.center,
                    child: _busy
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                        : T(st('report.submit'), weight: FontWeight.w700, color: Colors.white),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
