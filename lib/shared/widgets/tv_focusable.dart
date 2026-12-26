import 'package:material_ui/material_ui.dart';

/// A remote-focus wrapper that tells its child when it holds focus.
///
/// The theme's default focus fill is invisible at TV viewing distance
/// over the dark palette, so TV surfaces draw their own border. Pass
/// [focusNode] to the child (InkWell/ListTile/SwitchListTile) so there
/// is exactly ONE focus stop: this wrapper deliberately does NOT attach
/// that node itself (a node cannot be its own ancestor — it crashes
/// with "Tried to make a child into a parent of itself"). Instead it
/// observes via a bare Focus whose onFocusChange receives the
/// ancestor-inclusive `hasFocus`, which fires whether primary focus
/// lands on the child's node or any descendant.
///
/// [builder] receives the current focused state; drive decoration
/// (border/background) from it. Prefer a constant border width across
/// states to avoid layout jitter.
class TvFocusable extends StatefulWidget {
  const TvFocusable({
    required this.builder,
    this.focusNode,
    this.onKeyEvent,
    super.key,
  });

  final Widget Function(BuildContext context, bool focused) builder;

  /// The node the CHILD should use. This wrapper never attaches it.
  final FocusNode? focusNode;
  final FocusOnKeyEventCallback? onKeyEvent;

  @override
  State<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends State<TvFocusable> {
  bool _focused = false;

  void _handleFocus(bool focused) {
    if (_focused != focused) setState(() => _focused = focused);
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: _handleFocus,
      onKeyEvent: widget.onKeyEvent,
      child: widget.builder(context, _focused),
    );
  }
}
