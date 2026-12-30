import 'package:flutter/widgets.dart';

/// Registered by the TV shell while mounted; called by AppBar controls (e.g.
/// the right-hand Refresh button) to hand focus back to the top nav bar
/// before Flutter's default D-pad traversal can move it down into content.
final ValueNotifier<VoidCallback?> tvNavFocusRequest =
    ValueNotifier<VoidCallback?>(null);

/// Actual FocusNode instances of Home's status filter pills. Registered by
/// _FilterPill so the TV shell can find them in release builds — `debugLabel`
/// is assertion-only and therefore null in production APKs/IPAs.
final ValueNotifier<Set<FocusNode>> tvFilterPillNodes =
    ValueNotifier<Set<FocusNode>>(<FocusNode>{});
