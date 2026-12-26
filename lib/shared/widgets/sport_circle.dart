import 'package:material_ui/material_ui.dart';

import '../../data/models/sport_event.dart';

IconData iconFor(SportType type) {
  switch (type) {
    case SportType.football:
      return Icons.sports_soccer_outlined;
    case SportType.americanFootball:
      return Icons.sports_football_outlined;
    case SportType.cricket:
      return Icons.sports_cricket_outlined;
    case SportType.basketball:
      return Icons.sports_basketball_outlined;
    case SportType.motorsport:
      return Icons.sports_motorsports_outlined;
    case SportType.combat:
      return Icons.sports_martial_arts_outlined;
    case SportType.tennis:
      return Icons.sports_tennis_outlined;
    case SportType.rugby:
      return Icons.sports_rugby_outlined;
    case SportType.baseball:
      return Icons.sports_baseball_outlined;
    case SportType.hockey:
      return Icons.sports_hockey_outlined;
    case SportType.other:
      return Icons.sports_outlined;
  }
}

class SportCircle extends StatelessWidget {
  const SportCircle({
    required this.type,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final SportType type;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Focus(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 60,
          height: 60,
          margin: const EdgeInsets.only(right: 10),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: selected
                ? theme.colorScheme.onSurface
                : theme.colorScheme.surface,
            border: Border.all(
              color: selected
                  ? theme.colorScheme.onSurface
                  : theme.dividerColor,
              width: selected ? 2 : 1,
            ),
          ),
          child: Icon(
            iconFor(type),
            size: 26,
            color: selected
                ? theme.colorScheme.surface
                : theme.colorScheme.onSurface.withValues(alpha: 0.8),
          ),
        ),
      ),
    );
  }
}
