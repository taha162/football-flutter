import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// A result, read the way the names beside it are: the first team's goals on
/// the first team's side (the right, in Arabic), a short line between them.
class Score extends StatelessWidget {
  const Score({super.key, required this.home, required this.away, required this.size, required this.color, this.semantics});

  final int home, away;
  final double size;
  final Color color;

  /// What a screen reader says (with the teams' names); the figures when null.
  final String? semantics;

  @override
  Widget build(BuildContext context) => Semantics(
    label: semantics ?? '$home، $away',
    excludeSemantics: true,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ScoreFigure(home, size: size, color: color),
        Container(
          width: size * 0.3,
          height: size * 0.09,
          margin: EdgeInsets.symmetric(horizontal: size * 0.24),
          decoration: BoxDecoration(color: color.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(size)),
        ),
        ScoreFigure(away, size: size, color: color),
      ],
    ),
  );
}

/// One side's goals, in the board's figures.
class ScoreFigure extends StatelessWidget {
  const ScoreFigure(this.goals, {super.key, required this.size, required this.color});

  final int goals;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Text(
    '$goals',
    maxLines: 1,
    style: TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontWeight: FontWeight.w700, fontSize: size, height: 1.1, color: color),
  );
}
