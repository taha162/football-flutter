import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/session.dart';
import '../../core/theme.dart';
import '../../data/repository.dart' show dbCode, publicUrl;
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';

SupabaseClient get _db => Supabase.instance.client;

/// One member found by name or username.
class PersonResult {
  const PersonResult({required this.id, required this.name, this.username, this.avatar, this.city});

  final String id, name;
  final String? username, avatar, city;

  factory PersonResult.fromJson(Map<String, dynamic> j) => PersonResult(
    id: j['id'] as String,
    name: j['display_name'] as String? ?? '',
    username: j['username'] as String?,
    avatar: j['avatar_path'] as String?,
    city: (j['city'] as Map?)?['name_ar'] as String?,
  );
}

/// Members whose username starts with [query] or whose name contains it,
/// usernames first. Wildcards typed by the member are taken literally; each
/// column is filtered on its own (never a filter expression built from the
/// text), so nothing typed can add conditions.
Future<List<PersonResult>> searchPeople(String query, {String? exclude}) async {
  final q = query.trim().replaceFirst(RegExp(r'^@+'), '').replaceAll(RegExp(r'[%_\\*]'), '');
  if (q.length < 2) return const [];
  const select = 'id, display_name, username, avatar_path, city:cities(name_ar)';
  final results = await Future.wait([
    _db.from('profiles').select(select).eq('status', 'active').ilike('username', '${q.toLowerCase()}%').order('username').limit(15),
    _db.from('profiles').select(select).eq('status', 'active').ilike('display_name', '%$q%').order('display_name').limit(15),
  ]);
  final seen = <String>{?exclude};
  return [
    for (final rows in results)
      for (final r in rows)
        if (seen.add(r['id'] as String)) PersonResult.fromJson(r),
  ];
}

/// Anyone, by the start of their username ([start]: see [usernameStart]).
Future<List<PersonResult>> searchUsernames(String start, {String? exclude}) async {
  // «_» is a username's own letter, and a wildcard to the database.
  final pattern = start.replaceAll('_', r'\_');
  final rows = await _db
      .from('profiles')
      .select('id, display_name, username, avatar_path, city:cities(name_ar)')
      .eq('status', 'active')
      .ilike('username', '$pattern%')
      .order('username')
      .limit(12);
  return [
    for (final r in rows)
      if (r['id'] != exclude) PersonResult.fromJson(r),
  ];
}

/// Find a player (home's shortcut): type a name or a username, see who
/// matches, open their page. Results follow the typing (a short pause, and a
/// late answer to an older text is dropped).
class PeopleSearchScreen extends ConsumerStatefulWidget {
  const PeopleSearchScreen({super.key});

  @override
  ConsumerState<PeopleSearchScreen> createState() => _PeopleSearchScreenState();
}

class _PeopleSearchScreenState extends ConsumerState<PeopleSearchScreen> {
  final _query = TextEditingController();
  Timer? _debounce;
  int _gen = 0;
  List<PersonResult>? _found;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _changed(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _run);
  }

  Future<void> _run() async {
    final text = _query.text;
    final gen = ++_gen;
    if (text.trim().replaceFirst(RegExp(r'^@+'), '').length < 2) {
      setState(() {
        _found = null;
        _loading = false;
        _error = null;
      });
      return;
    }
    setState(() => _loading = true);
    try {
      final found = await searchPeople(text, exclude: ref.read(authProvider).userId);
      if (!mounted || gen != _gen) return;
      setState(() {
        _found = found;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _loading = false;
        _error = errorText(dbCode(e));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final found = _found;
    return FormPage(
      title: 'ابحث عن لاعب',
      gap: 14,
      children: [
        TextField(
          controller: _query,
          autofocus: true,
          autocorrect: false,
          textInputAction: TextInputAction.search,
          onChanged: _changed,
          onSubmitted: (_) => _run(),
          decoration: InputDecoration(
            hint: const Hint('الاسم أو اسم المستخدم'),
            prefixIcon: Icon(PhBold.magnifyingGlass, color: c.faint, size: 20),
          ),
        ),
        if (_error != null) Notice(_error!),
        if (_loading && found == null) ...const [Skeleton(height: 64, radius: 18), Skeleton(height: 64, radius: 18), Skeleton(height: 64, radius: 18)],
        if (found == null && !_loading && _error == null) T('اكتب حرفين على الأقل: اسم اللاعب أو اسم المستخدم بعد @.', muted: true, size: 14),
        if (found != null && found.isEmpty && !_loading) const Notice('لا يوجد لاعب بهذا الاسم.', tone: Tone.info),
        if (found != null && found.isNotEmpty)
          Panel(
            gap: 0,
            children: [
              for (final (i, p) in found.indexed)
                Tap(
                  onTap: () => context.push('/player/${p.id}'),
                  label: p.name,
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      border: i == 0 ? null : Border(top: BorderSide(color: c.line)),
                    ),
                    child: Row(
                      children: [
                        Avatar(name: p.name, url: publicUrl('avatars', p.avatar), size: 44),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              T(p.name, weight: FontWeight.w700, maxLines: 2),
                              T([if (p.username != null) '@${p.username}', if (p.city != null) p.city!].join(' · '), muted: true, size: 13, maxLines: 1),
                            ],
                          ),
                        ),
                        Icon(PhBold.caretLeft, color: c.faint, size: 16),
                      ],
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
