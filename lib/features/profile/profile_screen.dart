import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/session.dart';
import '../../core/theme.dart';
import '../../data/repository.dart';
import '../../ui/glass_tab_bar.dart';
import '../../ui/kit.dart';
import '../../ui/icons.dart';

/// The member: who they are, and signing out. The rest of the account pages
/// come with the next parts of the Flutter version.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final auth = ref.watch(authProvider);
    final p = auth.profile;
    final top = MediaQuery.of(context).padding.top;
    return Scaffold(
      body: ListView(
        padding: EdgeInsets.fromLTRB(20, top + 24, 20, GlassTabBar.spaceOf(context)),
        children: [
          Center(
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: c.accent, width: 3),
              ),
              child: Avatar(name: p?.displayName ?? '?', url: publicUrl('avatars', p?.avatarPath), size: 96),
            ),
          ),
          const SizedBox(height: 12),
          T(p?.displayName ?? '', size: 24, weight: FontWeight.w700, align: TextAlign.center),
          if (p?.username != null) T('@${p!.username}', muted: true, align: TextAlign.center),
          const SizedBox(height: 28),
          Container(
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: c.line),
            ),
            child: ListTile(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
              leading: Icon(PhRegular.signOut, color: c.danger),
              title: T('تسجيل الخروج', weight: FontWeight.w700, color: c.danger),
              onTap: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const T('تسجيل الخروج؟', size: 18, weight: FontWeight.w700),
                    content: const T('ستحتاج إلى كلمة المرور للدخول مرة أخرى.', muted: true),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(context, false), child: const T('إلغاء')),
                      TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: T('خروج', color: c.danger, weight: FontWeight.w700),
                      ),
                    ],
                  ),
                );
                if (ok == true) await ref.read(authProvider).signOut();
              },
            ),
          ),
          const SizedBox(height: 16),
          const T('هذه نسخة فلاتر الأولى: الرئيسية والمباريات والرسائل. بقية الصفحات تأتي تباعاً.', muted: true, size: 13, align: TextAlign.center),
        ],
      ),
    );
  }
}
