import '../models/sport_event.dart';

enum SourceRole { streams, metadata, schedule }

/// Contract every upstream provider implements.
abstract class EventSource {
  const EventSource();

  String get id;
  String get displayName;
  String get description;
  SourceRole get role;
  bool get requiresKey => false;

  Future<List<SportEvent>> fetchEvents();
}
