import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../data/repository.dart' show dbCode;
import '../../data/teams.dart';
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/layout.dart';
import 'teams.dart' show TeamLogo;

const _positions = ['goalkeeper', 'defender', 'midfielder', 'forward'];

/// Teams looking for players (the site's /recruitment), by position;
/// applying opens the team.
class RecruitmentScreen extends StatefulWidget {
  const RecruitmentScreen({super.key});

  @override
  State<RecruitmentScreen> createState() => _RecruitmentScreenState();
}

class _RecruitmentScreenState extends State<RecruitmentScreen> {
  String? _position;
  List<({Recruitment ad, String teamId, String name, String? logo, String place})>? _rows;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final asked = _position;
    try {
      var q = Supabase.instance.client
          .from('team_recruitment')
          .select('*, team:teams(id, name, logo_path, city:cities(name_ar), area:areas(name_ar))')
          .eq('status', 'open')
          .gt('expires_at', DateTime.now().toUtc().toIso8601String());
      // An advert for any position counts for every position.
      if (asked != null) q = q.or('positions.cs.{$asked},positions.eq.{}');
      final data = await q.order('created_at', ascending: false).order('id', ascending: false).limit(50);
      if (!mounted || asked != _position) return;
      setState(() {
        _error = null;
        _rows = [
          for (final r in data)
            if (r['team'] is Map)
              (
                ad: Recruitment(r),
                teamId: (r['team'] as Map)['id'] as String,
                name: (r['team'] as Map)['name'] as String? ?? '',
                logo: (r['team'] as Map)['logo_path'] as String?,
                place: [((r['team'] as Map)['area'] as Map?)?['name_ar'], ((r['team'] as Map)['city'] as Map?)?['name_ar']].whereType<String>().join('، '),
              ),
        ];
      });
    } catch (e) {
      if (mounted) setState(() => _error = errorText(dbCode(e)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final rows = _rows;
    return FormPage(
      title: st('teams.recruiting'),
      gap: 12,
      children: [
        Choice<String>(
          options: [('', st('recruitment.any')), for (final p in _positions) (p, st('enums.position.$p'))],
          selected: {_position ?? ''},
          onChanged: (s) {
            setState(() {
              _position = s.first.isEmpty ? null : s.first;
              _rows = null;
            });
            _load();
          },
        ),
        if (_error != null) Notice(_error!),
        if (rows == null && _error == null)
          for (var i = 0; i < 3; i++) const Skeleton(height: 150, radius: 22)
        else if (rows != null && rows.isEmpty)
          EmptyState(icon: PhFill.megaphone, title: st('recruitment.empty'))
        else
          for (final (i, r) in (rows ?? const []).indexed)
            Rise(
              key: ValueKey(r.ad.id),
              index: i % 10,
              child: Panel(
                children: [
                  Tap(
                    depth: 0.99,
                    onTap: () => context.push('/team/${r.teamId}'),
                    label: r.name,
                    child: Row(
                      children: [
                        TeamLogo(path: r.logo, name: r.name, size: 44),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              T(r.name, weight: FontWeight.w700, maxLines: 2),
                              if (r.place.isNotEmpty) T(r.place, muted: true, size: 12, maxLines: 1),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  T(r.ad.title, size: 17, weight: FontWeight.w700),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (r.ad.positions.isEmpty) Tag(st('recruitment.anyPosition'), tone: c.accentText),
                      for (final p in r.ad.positions) Tag(st('enums.position.$p'), tone: c.accentText),
                      if (r.ad.skill != null) Tag(st('enums.skill.${r.ad.skill}'), tone: c.info),
                      Tag(st('recruitment.needed', {'count': r.ad.needed})),
                    ],
                  ),
                  if ((r.ad.description ?? '').trim().isNotEmpty) T(r.ad.description!.trim(), muted: true),
                  WithButtons(
                    min: 110,
                    buttons: [
                      SmallButton(
                        icon: PhBold.userPlus,
                        label: st('recruitment.apply'),
                        tone: ButtonTone.accent,
                        onTap: () => context.push('/team/${r.teamId}'),
                      ),
                    ],
                    child: T(st('recruitment.expires', {'date': formatDay(r.ad.expiresAt)}), size: 12, color: c.faint),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}
