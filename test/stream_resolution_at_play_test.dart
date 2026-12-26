import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/domain/services/resolvers/stream_resolution_service.dart';

void main() {
  test('relayed localhost URLs are not re-resolved at play time', () {
    expect(
      StreamResolutionService.isRelayedUrl('http://127.0.0.1:40269/r0.m3u8'),
      isTrue,
    );
    expect(
      StreamResolutionService.isRelayedUrl(
        'https://messi.damitv.st/live-hls/channel/x/playlist.m3u8',
      ),
      isFalse,
    );
  });

  test('only definitive upstream responses suppress a source', () {
    expect(
      StreamResolutionService.isDefinitiveFailure(
        'browser-UA: HTTP 404 (text/html); final=https://cdn.example/dead',
      ),
      isTrue,
    );
    expect(
      StreamResolutionService.isDefinitiveFailure(
        'The request returned an invalid status code of 410.',
      ),
      isTrue,
    );
    expect(
      StreamResolutionService.isDefinitiveFailure(
        'https://cdn.example/channel/404/master.m3u8 timed out',
      ),
      isFalse,
      reason: 'A numeric path segment is not an HTTP response status.',
    );
    expect(
      StreamResolutionService.isDefinitiveFailure('HTTP 403 Forbidden'),
      isFalse,
      reason: 'A header or geo rejection may succeed with another attempt.',
    );
  });
}
