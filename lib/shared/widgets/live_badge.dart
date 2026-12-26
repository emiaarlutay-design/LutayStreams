import 'package:material_ui/material_ui.dart';

class LiveBadge extends StatelessWidget {
  const LiveBadge({this.finished = false, super.key});

  final bool finished;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = finished ? 'FINAL' : 'LIVE';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: finished
            ? theme.colorScheme.surface
            : theme.colorScheme.onSurface,
        borderRadius: BorderRadius.circular(6),
        border: finished ? Border.all(color: theme.dividerColor) : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!finished)
            Container(
              width: 5,
              height: 5,
              margin: const EdgeInsets.only(right: 6),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                shape: BoxShape.circle,
              ),
            ),
          Text(
            text,
            style: TextStyle(
              color: finished
                  ? theme.colorScheme.onSurface
                  : theme.colorScheme.surface,
              fontSize: 10,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.8,
            ),
          ),
        ],
      ),
    );
  }
}
