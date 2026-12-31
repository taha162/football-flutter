import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'kit.dart';

/// A person's picture or name, wherever they appear: a tap opens their page.
/// Who deleted their account has no name and no page, so nothing to press.
class PersonTap extends StatelessWidget {
  const PersonTap({super.key, required this.id, required this.name, required this.child, this.depth = 0.97});

  final String? id;
  final String name;
  final Widget child;

  /// How far it sinks under the finger (less for a whole row).
  final double depth;

  @override
  Widget build(BuildContext context) {
    final person = id;
    if (person == null || person.isEmpty || name.trim().isEmpty) return child;
    return Tap(onTap: () => context.push('/player/$person'), depth: depth, label: 'صفحة $name', child: child);
  }
}
