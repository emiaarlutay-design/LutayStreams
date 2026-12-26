import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../data/models/sport_event.dart';
import 'network_avatar.dart';
import 'sport_circle.dart' show iconFor;

/// A circular league/competition badge used by the homepage filter rail.
/// Falls back to the sport icon when a competition has no published logo.
///
/// Remote focus draws a thick white ring (focused > selected) — the
/// theme's focus fill alone is invisible at TV distance.
class LeagueCircle extends StatefulWidget {
  const LeagueCircle({
    required this.label,
    required this.type,
    required this.count,
    required this.selected,
    required this.onTap,
    this.logoUrl,
    this.fallbackIcon,
    super.key,
  });

  final String label;
  final SportType type;
  final int count;
  final bool selected;
  final VoidCallback onTap;
  final String? logoUrl;
  final IconData? fallbackIcon;

  @override
  State<LeagueCircle> createState() => _LeagueCircleState();
}

class _LeagueCircleState extends State<LeagueCircle> {
  final FocusNode _node = FocusNode(debugLabel: 'league-circle');
  bool _focused = false;

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  void _handleFocus(bool focused) {
    if (_focused != focused) setState(() => _focused = focused);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      selected: widget.selected,
      label: '${widget.label}, ${widget.count} events',
      child: Focus(
        focusNode: _node,
        onFocusChange: _handleFocus,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          if (event.logicalKey == LogicalKeyboardKey.select ||
              event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.space) {
            widget.onTap();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          onTap: widget.onTap,
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            width: 74,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: theme.colorScheme.surface,
                    border: Border.all(
                      color: _focused || widget.selected
                          ? theme.colorScheme.onSurface
                          : theme.dividerColor,
                      width: _focused ? 3 : (widget.selected ? 2 : 1),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: NetworkAvatar(
                      url: widget.logoUrl,
                      label: widget.label,
                      size: 50,
                      icon: widget.fallbackIcon ?? iconFor(widget.type),
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 9,
                    fontWeight: widget.selected || _focused
                        ? FontWeight.w800
                        : FontWeight.w600,
                    color: widget.selected || _focused
                        ? theme.colorScheme.onSurface
                        : theme.colorScheme.onSurface.withValues(alpha: 0.65),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
