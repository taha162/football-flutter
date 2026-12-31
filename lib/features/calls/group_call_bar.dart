import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/calls.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';

/// The group has a call going on: a line under the conversation's bar with
/// how many are on it, and the way in. Nothing without a call, on the call
/// itself, or while the database has no group calls (before 0072).
class GroupCallBar extends ConsumerStatefulWidget {
  const GroupCallBar({super.key, required this.conversationId, required this.onJoin, this.debugOn});

  final String conversationId;
  final VoidCallback onJoin;

  /// For tests: how many are on the call, instead of asking the site.
  final int? debugOn;

  @override
  ConsumerState<GroupCallBar> createState() => _GroupCallBarState();
}

class _GroupCallBarState extends ConsumerState<GroupCallBar> {
  late int _on = widget.debugOn ?? 0;
  RealtimeChannel? _channel;
  SupabaseClient get _db => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    if (widget.debugOn == null) unawaited(_follow());
  }

  Future<void> _follow() async {
    // Without the table a channel on it would only fail, again and again.
    if (!await _read() || !mounted) return;
    _channel = _db
        .channel('gcall-bar:${widget.conversationId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'group_calls',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'conversation_id', value: widget.conversationId),
          callback: (p) => _show(p.newRecord),
        )
        .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) unawaited(_read());
        });
  }

  void _show(Map<String, dynamic>? row) {
    final on = row?['status'] == 'open' ? (row?['joined'] as num?)?.toInt() ?? 0 : 0;
    if (mounted && on != _on) setState(() => _on = on);
  }

  Future<bool> _read() async {
    try {
      _show(await _db.from('group_calls').select('status, joined').eq('conversation_id', widget.conversationId).eq('status', 'open').maybeSingle());
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  void dispose() {
    final channel = _channel;
    if (channel != null) unawaited(_db.removeChannel(channel));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final call = ref.watch(callProvider);
    final live = call.phase != CallPhase.idle && call.phase != CallPhase.ended;
    final here = live && call.group?.conversationId == widget.conversationId;
    final c = context.colors;
    final shown = _on > 0 && !here;
    return AnimatedSize(
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: !shown
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Container(
                padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
                decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(20)),
                child: Row(
                  children: [
                    Icon(PhFill.phone, size: 20, color: c.accentText),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            T(st('calls.groupOngoing'), weight: FontWeight.w700, size: 15, maxLines: 1),
                            T(st('calls.onCall', {'count': _on}), size: 13, color: c.muted, maxLines: 1),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Tap(
                      onTap: live ? null : widget.onJoin,
                      label: st('calls.join'),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 44),
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        decoration: ShapeDecoration(color: c.accent, shape: const StadiumBorder()),
                        child: T(st('calls.join'), weight: FontWeight.w700, size: 15, color: c.accentInk),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
