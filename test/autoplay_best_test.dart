import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/network/api_client.dart';
import 'package:lutaystreams/core/router/app_router.dart';
import 'package:lutaystreams/data/models/app_settings.dart';
import 'package:lutaystreams/data/models/sport_event.dart';
import 'package:lutaystreams/data/models/stream_source.dart';
import 'package:lutaystreams/data/sources/sportify_source.dart';
import 'package:lutaystreams/domain/providers.dart';
import 'package:lutaystreams/domain/services/resolvers/ak47_resolver.dart';
import 'package:lutaystreams/domain/services/resolvers/sportify_resolver.dart';
import 'package:lutaystreams/domain/services/resolvers/sportzx_resolver.dart';
import 'package:lutaystreams/domain/services/resolvers/stream_resolution_service.dart';
import 'package:lutaystreams/domain/services/resolvers/webview_embed_resolver.dart';
import 'package:lutaystreams/domain/services/stream_resolver_service.dart';
import 'package:lutaystreams/features/event_detail/event_detail_screen.dart';

class _FakeStreamResolver extends StreamResolutionService {
  _FakeStreamResolver(ApiClient api)
    : super(
        dudeTv: DudeTvStreamResolver(api),
        sportzX: SportzXResolver(api),
        ak47: Ak47Resolver(api),
        sportify: SportifyResolver(api, SportifyEndpoints(api)),
        webViewProbe: WebViewEmbedProbe.instance,
      );

  List<StreamSource> Function(SportEvent event)? handler;

  @override
  Future<List<StreamSource>> resolve(
    SportEvent event, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    return handler?.call(event) ?? event.streams;
  }
}

SportEvent _event(List<StreamSource> streams) {
  return SportEvent(
    id: 'e1',
    title: 'Team A vs Team B',
    sport: 'Football',
    startTime: DateTime.utc(2026, 12, 13, 20),
    status: EventStatus.live,
    streams: streams,
  );
}

Future<PlayerRouteArgs?> _captureArgs(
  WidgetTester tester,
  SportEvent event,
  List<StreamSource> resolved,
) async {
  final api = ApiClient(dio: Dio());
  final fake = _FakeStreamResolver(api)..handler = (_) => resolved;
  PlayerRouteArgs? captured;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        eventsProvider.overrideWith((ref) async => <SportEvent>[event]),
        streamResolverProvider.overrideWithValue(fake),
      ],
      child: MaterialApp(
        home: Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () async {
              captured = await bestSourceArgs(ref, event.id);
            },
            child: const Text('go'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('go'));
  await tester.pumpAndSettle();
  return captured;
}

void main() {
  test('auto-play best source starts disabled', () {
    expect(const AppSettings().autoPlayBest, isFalse);
  });

  testWidgets('bestSourceArgs returns best-first player args', (tester) async {
    final args = await _captureArgs(
      tester,
      _event(const <StreamSource>[]),
      const <StreamSource>[
        StreamSource(
          id: 's2',
          name: 'Worse',
          url: 'https://x/worse.m3u8',
          providerId: 'test',
          providerPriority: 10,
        ),
        StreamSource(
          id: 's1',
          name: 'Best',
          url: 'https://x/best.m3u8',
          providerId: 'test',
          providerPriority: 90,
        ),
      ],
    );

    expect(args, isNotNull);
    expect(args!.event.id, 'e1');
    expect(args.streams.first.name, 'Best');
    expect(args.initialIndex, 0);
  });

  testWidgets('bestSourceArgs is null when no sources resolve', (tester) async {
    final args = await _captureArgs(
      tester,
      _event(const <StreamSource>[]),
      const <StreamSource>[],
    );
    expect(args, isNull);
  });
}
