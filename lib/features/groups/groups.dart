import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/session.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../core/upload.dart';
import '../../data/repository.dart' show dbCode, publicUrl;
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/glass.dart';
import '../../ui/image_editor.dart';
import '../../ui/media_player.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/layout.dart';
import '../../ui/person.dart';

SupabaseClient get _db => Supabase.instance.client;

typedef Friend = ({String id, String name, String? username, String? avatar});

/// The member's friends (accepted), for choosing who joins a group.
Future<List<Friend>> myFriends() async {
  final data = await _db.rpc('my_friends');
  return [
    for (final f in (data as List? ?? const []).whereType<Map>())
      if (f['relation'] == 'friend')
        (id: f['user_id'] as String, name: f['display_name'] as String? ?? '', username: f['username'] as String?, avatar: f['avatar_path'] as String?),
  ];
}

/// Choosing friends, with a search: a tick on each one chosen.
class FriendPicker extends StatefulWidget {
  const FriendPicker({super.key, required this.friends, required this.picked, required this.onChanged});

  final List<Friend> friends;
  final Set<String> picked;
  final ValueChanged<Set<String>> onChanged;

  @override
  State<FriendPicker> createState() => _FriendPickerState();
}

class _FriendPickerState extends State<FriendPicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final q = _q.trim().toLowerCase();
    final shown = q.isEmpty
        ? widget.friends
        : widget.friends.where((f) => f.name.toLowerCase().contains(q) || (f.username ?? '').toLowerCase().contains(q)).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          onChanged: (v) => setState(() => _q = v),
          decoration: InputDecoration(
            hint: Hint(st('groups.search')),
            prefixIcon: Icon(PhRegular.magnifyingGlass, color: c.muted),
          ),
        ),
        const SizedBox(height: 8),
        T(st('groups.selected', {'count': widget.picked.length}), muted: true, size: 13),
        const SizedBox(height: 8),
        if (shown.isEmpty)
          T(st('groups.noMatch'), muted: true)
        else
          Panel(
            gap: 0,
            padding: EdgeInsets.zero,
            children: [
              for (final (i, f) in shown.indexed)
                Builder(
                  builder: (context) {
                    final on = widget.picked.contains(f.id);
                    return Semantics(
                      checked: on,
                      label: f.name,
                      child: Tap(
                        depth: 0.99,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          widget.onChanged(on ? ({...widget.picked}..remove(f.id)) : {...widget.picked, f.id});
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: on ? c.accent.withValues(alpha: 0.11) : Colors.transparent,
                            border: i == 0 ? null : Border(top: BorderSide(color: c.line)),
                          ),
                          child: Row(
                            children: [
                              // The row picks them; the picture opens their page.
                              PersonTap(
                                id: f.id,
                                name: f.name,
                                child: Avatar(name: f.name, url: publicUrl('avatars', f.avatar), size: 40),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    T(f.name, weight: FontWeight.w600, maxLines: 2),
                                    if (f.username != null) T('@${f.username}', muted: true, size: 12),
                                  ],
                                ),
                              ),
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 150),
                                width: 26,
                                height: 26,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: on ? c.accent : Colors.transparent,
                                  border: on ? null : Border.all(color: c.lineStrong, width: 1.5),
                                ),
                                child: on ? Icon(PhBold.check, size: 15, color: c.accentInk) : null,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
      ],
    );
  }
}

/// A new group chat (the site's /messages/groups/new): a name and friends;
/// its creator is its admin.
class NewGroupScreen extends StatefulWidget {
  const NewGroupScreen({super.key});

  @override
  State<NewGroupScreen> createState() => _NewGroupScreenState();
}

class _NewGroupScreenState extends State<NewGroupScreen> {
  List<Friend>? _friends;
  final _name = TextEditingController();
  Set<String> _picked = {};
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
    myFriends().then((f) => mounted ? setState(() => _friends = f) : null, onError: (_) => mounted ? setState(() => _friends = const []) : null);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final id = await _db.rpc('create_group', params: {'p_title': _name.text.trim(), 'p_member_ids': _picked.toList()});
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      context.pushReplacement('/chat/$id', extra: _name.text.trim());
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = errorText(dbCode(e));
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final friends = _friends;
    return FormPage(
      title: st('groups.create'),
      children: [
        if (friends == null)
          for (var i = 0; i < 5; i++) const Skeleton(height: 60, radius: 16)
        else if (friends.isEmpty) ...[
          EmptyState(icon: PhFill.users, title: st('groups.noFriends')),
          PrimaryButton(label: st('groups.toFriends'), onPressed: () => context.pushReplacement('/friends')),
        ] else ...[
          if (_error != null) Notice(_error!),
          Field(label: st('groups.nameLabel'), placeholder: st('groups.namePlaceholder'), controller: _name, maxLength: 60),
          T(st('groups.pickLabel'), weight: FontWeight.w600, size: 14),
          FriendPicker(friends: friends, picked: _picked, onChanged: (p) => setState(() => _picked = p)),
          PrimaryButton(label: st('groups.create'), busy: _busy, onPressed: _name.text.trim().isEmpty || _picked.isEmpty ? null : _create),
        ],
      ],
    );
  }
}

/// A group chat's information (the site's /messages/[id]/group): its photo and
/// name, members and admins; admins add friends, remove members, make admins,
/// rename it and change its photo; anyone can leave.
class GroupInfoScreen extends ConsumerStatefulWidget {
  const GroupInfoScreen({super.key, required this.id});

  final String id;

  @override
  ConsumerState<GroupInfoScreen> createState() => _GroupInfoScreenState();
}

class _GroupInfoScreenState extends ConsumerState<GroupInfoScreen> {
  Map<String, dynamic>? _conv;
  List<({String id, String role, String name, String? avatar})> _members = const [];
  List<Friend> _addable = const [];
  Set<String> _picked = {};
  final _name = TextEditingController();
  bool _uploading = false;
  ({Tone tone, String text})? _notice;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final me = ref.read(authProvider).userId;
    try {
      final r = await Future.wait<dynamic>([
        _db.from('conversations').select().eq('id', widget.id).maybeSingle(),
        _db
            .from('conversation_members')
            .select('user_id, role, created_at, profile:profiles(display_name, avatar_path)')
            .eq('conversation_id', widget.id)
            .order('created_at')
            .order('user_id'),
      ]);
      final members = [
        for (final m in (r[1] as List).whereType<Map>())
          (
            id: m['user_id'] as String,
            role: m['role'] as String? ?? 'member',
            name: (m['profile'] as Map?)?['display_name'] as String? ?? st('messages.deletedUser'),
            avatar: (m['profile'] as Map?)?['avatar_path'] as String?,
          ),
      ]..sort((a, b) => (b.role == 'admin' ? 1 : 0) - (a.role == 'admin' ? 1 : 0));
      final admin = members.any((m) => m.id == me && m.role == 'admin');
      var addable = <Friend>[];
      if (admin) {
        final inGroup = members.map((m) => m.id).toSet();
        addable = (await myFriends()).where((f) => !inGroup.contains(f.id)).toList();
      }
      if (!mounted) return;
      final conv = r[0] as Map<String, dynamic>?;
      setState(() {
        if (_conv == null) _name.text = conv?['title'] as String? ?? '';
        _conv = conv;
        _members = members;
        _addable = addable;
      });
    } catch (e) {
      if (mounted) setState(() => _notice = (tone: Tone.danger, text: errorText(dbCode(e))));
    }
  }

  Future<void> _rpc(String fn, Map<String, dynamic> params, [VoidCallback? done]) async {
    setState(() => _notice = null);
    try {
      await _db.rpc(fn, params: params);
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      setState(() => _notice = (tone: Tone.success, text: st('success.saved')));
      done?.call();
      await _load();
    } catch (e) {
      if (mounted) setState(() => _notice = (tone: Tone.danger, text: errorText(dbCode(e))));
    }
  }

  Future<void> _photo(ImageSource? source) async {
    final raw = source == null ? null : await pickPicture(source, max: 800);
    if (source != null && (raw == null || !mounted)) return;
    final picked = raw == null ? null : await editPicture(context, raw, square: true, action: 'استخدام الصورة');
    if (source != null && (picked == null || !mounted)) return;
    setState(() => _uploading = true);
    final res = await siteUpload(
      '/api/app/group-photo',
      field: 'photo',
      file: picked,
      fields: {'conversation_id': widget.id, if (source == null) 'remove': '1'},
    );
    if (!mounted) return;
    setState(() {
      _uploading = false;
      if (!res.ok) _notice = (tone: Tone.danger, text: errorText(res.error));
    });
    if (res.ok) {
      HapticFeedback.mediumImpact();
      await _load();
    }
  }

  Future<void> _memberMenu(({String id, String role, String name, String? avatar}) m) async {
    final choice = await showSheet<String>(
      context,
      title: m.name,
      builder: (context) => Column(
        children: [
          SheetOption(icon: PhFill.userCircle, label: 'صفحة اللاعب', onTap: () => Navigator.pop(context, 'open')),
          if (m.role == 'admin')
            SheetOption(icon: PhFill.shield, label: st('groups.removeAdmin'), onTap: () => Navigator.pop(context, 'unadmin'))
          else
            SheetOption(icon: PhFill.crown, label: st('groups.makeAdmin'), onTap: () => Navigator.pop(context, 'admin')),
          SheetOption(icon: PhFill.userMinus, label: st('groups.remove'), onTap: () => Navigator.pop(context, 'remove')),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'open':
        context.push('/player/${m.id}');
      case 'admin' || 'unadmin':
        await _rpc('set_group_admin', {'p_conversation_id': widget.id, 'p_user_id': m.id, 'p_admin': choice == 'admin'});
      case 'remove':
        if (await confirmDialog(
          context,
          title: st('groups.removeTitle', {'name': m.name}),
          body: st('groups.removeBody'),
          confirm: st('groups.remove'),
          cancel: st('messages.cancel'),
          destructive: true,
        )) {
          await _rpc('remove_group_member', {'p_conversation_id': widget.id, 'p_user_id': m.id});
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final conv = _conv;
    final me = ref.watch(authProvider.select((a) => a.userId));
    if (conv == null) {
      return FormPage(
        title: st('messages.groupInfo'),
        children: [
          if (_notice != null) Notice(_notice!.text, tone: _notice!.tone),
          const Skeleton(height: 160, radius: 22),
          const Skeleton(height: 240, radius: 22),
        ],
      );
    }
    final admin = _members.any((m) => m.id == me && m.role == 'admin');
    final title = conv['title'] as String? ?? st('messages.kind.group');
    final photo = publicUrl('group-photos', conv['photo_path'] as String?);
    return FormPage(
      title: title,
      gap: 22,
      children: [
        Column(
          children: [
            Tap(
              label: 'عرض صورة المجموعة',
              onTap: photo == null ? null : () => openPhoto(context, photo),
              child: Container(
                width: 110,
                height: 110,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(shape: BoxShape.circle, color: c.surface3),
                child: photo == null
                    ? Icon(PhFill.users, size: 52, color: c.muted)
                    : CachedNetworkImage(imageUrl: photo, fit: BoxFit.cover, memCacheWidth: 330),
              ),
            ),
            const SizedBox(height: 10),
            T(title, size: 24, weight: FontWeight.w700, align: TextAlign.center),
            T(st('messages.membersCount', {'count': _members.length}), muted: true),
            if (admin) ...[
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  SmallButton(
                    icon: PhBold.image,
                    label: photo != null ? st('groups.changePhoto') : st('groups.addPhoto'),
                    busy: _uploading,
                    onTap: () => _photo(ImageSource.gallery),
                  ),
                  SmallButton(icon: PhBold.camera, label: 'الكاميرا', busy: _uploading, onTap: () => _photo(ImageSource.camera)),
                  if (photo != null) SmallButton(icon: PhBold.trash, label: st('groups.removePhoto'), tone: ButtonTone.danger, onTap: () => _photo(null)),
                ],
              ),
            ],
          ],
        ),
        if (_notice != null) Notice(_notice!.text, tone: _notice!.tone),
        WideButton(icon: PhFill.chatsCircle, label: st('groups.backToChat'), onTap: () => context.pop()),
        Section(
          title: st('groups.membersTitle', {'count': _members.length}),
          children: [
            Panel(
              gap: 0,
              padding: EdgeInsets.zero,
              children: [
                for (final (i, m) in _members.indexed)
                  Tap(
                    depth: 0.99,
                    onTap: () => admin && m.id != me ? _memberMenu(m) : context.push('/player/${m.id}'),
                    label: m.name,
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        border: i == 0 ? null : Border(top: BorderSide(color: c.line)),
                      ),
                      child: Row(
                        children: [
                          PersonTap(
                            id: m.id,
                            name: m.name,
                            child: Avatar(name: m.name, url: publicUrl('avatars', m.avatar), size: 40),
                          ),
                          const SizedBox(width: 12),
                          // Their part in the group at the end of the line, or under a long name.
                          Expanded(
                            child: Ends(
                              runGap: 4,
                              start: T(m.id == me ? '${m.name} (${st('groups.you')})' : m.name, weight: FontWeight.w600, maxLines: 2),
                              end: Wrap(
                                spacing: 4,
                                runSpacing: 4,
                                children: [
                                  if (m.role == 'admin') Tag(st('groups.admin'), tone: c.accentText),
                                  if (conv['created_by'] == m.id) Tag(st('groups.creator')),
                                ],
                              ),
                            ),
                          ),
                          if (admin && m.id != me) ...[const SizedBox(width: 6), Icon(PhRegular.slidersHorizontal, size: 18, color: c.faint)],
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
        if (admin) ...[
          Section(
            title: st('groups.addTitle'),
            children: [
              if (_addable.isEmpty)
                T(st('groups.allIn'), muted: true)
              else ...[
                FriendPicker(friends: _addable, picked: _picked, onChanged: (p) => setState(() => _picked = p)),
                PrimaryButton(
                  label: st('groups.add'),
                  onPressed: _picked.isEmpty
                      ? null
                      : () => _rpc('add_group_members', {'p_conversation_id': widget.id, 'p_member_ids': _picked.toList()}, () => setState(() => _picked = {})),
                ),
              ],
            ],
          ),
          Section(
            title: st('groups.renameTitle'),
            children: [
              Panel(
                children: [
                  Field(label: st('groups.nameLabel'), controller: _name, maxLength: 60, action: TextInputAction.done),
                  SmallButton(
                    icon: PhBold.check,
                    label: st('groups.rename'),
                    onTap: _name.text.trim().isEmpty || _name.text.trim() == conv['title']
                        ? null
                        : () => _rpc('rename_group', {'p_conversation_id': widget.id, 'p_title': _name.text.trim()}),
                  ),
                ],
              ),
            ],
          ),
        ],
        Tap(
          label: st('groups.leave'),
          onTap: () async {
            if (await confirmDialog(
              context,
              title: st('groups.leaveTitle', {'name': title}),
              body: st('groups.leaveBody'),
              confirm: st('groups.leave'),
              cancel: st('messages.cancel'),
              destructive: true,
            )) {
              await _rpc('leave_group', {'p_conversation_id': widget.id}, () {
                if (mounted) context.go('/messages');
              });
            }
          },
          child: Container(
            height: 52,
            decoration: BoxDecoration(color: c.danger.withValues(alpha: 0.09), borderRadius: BorderRadius.circular(999)),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(PhBold.signOut, size: 19, color: c.danger),
                const SizedBox(width: 8),
                T(st('groups.leave'), weight: FontWeight.w700, color: c.danger),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
