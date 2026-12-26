import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/sport_event.dart';
import '../../data/models/stream_source.dart';

enum MultiviewLayout { grid2, stacked2, grid3, grid4, focus }

extension MultiviewLayoutX on MultiviewLayout {
  String get label => switch (this) {
    MultiviewLayout.grid2 => 'Side by side',
    MultiviewLayout.stacked2 => 'Stacked',
    MultiviewLayout.grid3 => 'Three',
    MultiviewLayout.grid4 => 'Four',
    MultiviewLayout.focus => 'One large + three',
  };
}

class MultiviewPane {
  const MultiviewPane({
    required this.id,
    required this.event,
    required this.source,
  });

  final String id;
  final SportEvent event;
  final StreamSource source;
}

final multiviewProvider = ChangeNotifierProvider<MultiviewController>((ref) {
  return MultiviewController();
});

/// Holds up to four independent feeds. The active pane owns the audio.
/// The pane cap is fixed — there is no setting for it.
class MultiviewController extends ChangeNotifier {
  MultiviewController({this.maxPanes = 4});

  final int maxPanes;
  final List<MultiviewPane> _panes = <MultiviewPane>[];

  List<MultiviewPane> get panes => List.unmodifiable(_panes);
  int get activeIndex => _activeIndex;
  MultiviewLayout get layout => _layout;
  bool get isFull => _panes.length >= maxPanes;
  bool get isEmpty => _panes.isEmpty;

  int _activeIndex = 0;
  MultiviewLayout _layout = MultiviewLayout.grid2;

  bool add(SportEvent event, StreamSource source) {
    if (isFull) return false;
    _panes.add(
      MultiviewPane(
        id: '${event.id}:${source.id}:${DateTime.now().microsecondsSinceEpoch}',
        event: event,
        source: source,
      ),
    );
    _activeIndex = _panes.length - 1;
    _autoLayout();
    notifyListeners();
    return true;
  }

  void remove(int index) {
    if (index < 0 || index >= _panes.length) return;
    _panes.removeAt(index);
    _normaliseActive();
    _autoLayout();
    notifyListeners();
  }

  void replace(int index, SportEvent event, StreamSource source) {
    if (index < 0 || index >= _panes.length) return;
    _panes[index] = MultiviewPane(
      id: '${event.id}:${source.id}:${DateTime.now().microsecondsSinceEpoch}',
      event: event,
      source: source,
    );
    notifyListeners();
  }

  void swap(int from, int to) {
    if (from < 0 || to < 0 || from >= _panes.length || to >= _panes.length) {
      return;
    }
    final pane = _panes.removeAt(from);
    _panes.insert(to, pane);
    _activeIndex = to;
    notifyListeners();
  }

  void setActive(int index) {
    if (index < 0 || index >= _panes.length || index == _activeIndex) return;
    _activeIndex = index;
    notifyListeners();
  }

  /// Mutes every pane (e.g. while a pane's fullscreen player is open, so
  /// only one stream's audio is ever heard at a time).
  void clearActive() {
    if (_activeIndex == -1) return;
    _activeIndex = -1;
    notifyListeners();
  }

  void setLayout(MultiviewLayout layout) {
    _layout = layout;
    notifyListeners();
  }

  void clear() {
    _panes.clear();
    _activeIndex = 0;
    notifyListeners();
  }

  void _normaliseActive() {
    if (_panes.isEmpty) {
      _activeIndex = 0;
    } else if (_activeIndex >= _panes.length) {
      _activeIndex = _panes.length - 1;
    }
  }

  void _autoLayout() {
    _layout = switch (_panes.length) {
      1 => MultiviewLayout.focus,
      2 => MultiviewLayout.grid2,
      3 => MultiviewLayout.grid3,
      _ => MultiviewLayout.grid4,
    };
  }
}
