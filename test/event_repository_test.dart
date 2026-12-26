import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/network/api_client.dart';
import 'package:lutaystreams/data/models/app_settings.dart';
import 'package:lutaystreams/data/models/sport_event.dart';
import 'package:lutaystreams/data/repositories/event_cache.dart';
import 'package:lutaystreams/data/repositories/event_repository.dart';
import 'package:lutaystreams/data/sources/event_source.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CountingSource extends EventSource {
  int calls = 0;

  @override
  String get id => 'test';

  @override
  String get displayName => 'Test';

  @override
  String get description => 'Test source';

  @override
  SourceRole get role => SourceRole.streams;

  @override
  Future<List<SportEvent>> fetchEvents() async {
    calls++;
    return const <SportEvent>[];
  }
}

class _TestEventRepository extends EventRepository {
  _TestEventRepository(EventCache cache, this.source)
    : super(ApiClient(), const AppSettings(), cache);

  final _CountingSource source;

  @override
  List<EventSource> buildSources() => <EventSource>[source];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('releases the in-flight fetch so later calls refresh', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final source = _CountingSource();
    final repository = _TestEventRepository(EventCache(prefs), source);

    await repository.fetchAll();
    expect(source.calls, 1);

    // The source returns no events, so nothing is memory-cached. Without the
    // in-flight slot being released this second call would reuse the completed
    // future and never reach the source again.
    await repository.fetchAll();
    expect(source.calls, 2);
  });
}
