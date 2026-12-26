import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lutaystreams/core/di/providers.dart';
import 'package:lutaystreams/core/theme/app_theme.dart';
import 'package:lutaystreams/data/models/sport_event.dart';
import 'package:lutaystreams/data/models/stream_source.dart';
import 'package:lutaystreams/domain/providers.dart';
import 'package:lutaystreams/shared/widgets/event_card.dart';

final _now = DateTime.utc(2026, 12, 13, 12);

SportEvent _event({required EventStatus status, required DateTime startTime}) {
  return SportEvent(
    id: 'golden1',
    title: 'Alpha vs Beta',
    sport: 'Football',
    league: 'Premier League',
    homeTeam: 'Alpha',
    awayTeam: 'Beta',
    homeScore: status == EventStatus.live ? '2' : null,
    awayScore: status == EventStatus.live ? '1' : null,
    startTime: startTime,
    status: status,
    streams: const <StreamSource>[
      StreamSource(id: 's1', name: 'Best', url: 'https://x/a.m3u8'),
      StreamSource(id: 's2', name: 'Alt', url: 'https://x/b.m3u8'),
    ],
  );
}

Future<void> _pumpCard(WidgetTester tester, SportEvent event) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        clockProvider.overrideWith((ref) async* {
          yield _now;
        }),
      ],
      child: MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Center(
            child: SizedBox(
              width: 431,
              height: 297,
              child: EventCard(
                event: event,
                width: double.infinity,
                compact: true,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('EventCard live golden', (tester) async {
    await _pumpCard(
      tester,
      _event(
        status: EventStatus.live,
        startTime: _now.subtract(const Duration(minutes: 47)),
      ),
    );
    await expectLater(
      find.byType(EventCard),
      matchesGoldenFile('goldens/event_card_live.png'),
    );
  });

  testWidgets('EventCard upcoming golden', (tester) async {
    await _pumpCard(
      tester,
      _event(
        status: EventStatus.upcoming,
        startTime: _now.add(const Duration(hours: 2, minutes: 15)),
      ),
    );
    await expectLater(
      find.byType(EventCard),
      matchesGoldenFile('goldens/event_card_upcoming.png'),
    );
  });
}
