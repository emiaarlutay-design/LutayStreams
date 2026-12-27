import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/data/models/stream_source.dart';

void main() {
  const hls = StreamSource(
    id: 'hls',
    name: 'HLS',
    url: 'https://x/master.m3u8',
    kind: StreamKind.hls,
  );
  const dash = StreamSource(
    id: 'dash',
    name: 'ClearKey DASH',
    url: 'https://x/manifest.mpd',
    kind: StreamKind.dash,
    requiresDrm: true,
    drmLicense:
        'F8C211F7000000000000000000000000:00000000000000000000000000000000',
  );

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('iOS keeps HLS and drops DASH (including ClearKey)', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(hls.isSupportedOnDevice, isTrue);
    expect(hls.canPlayOn(supportsWebView: true), isTrue);
    expect(dash.isDash, isTrue);
    expect(dash.isSupportedOnDevice, isFalse);
    expect(dash.canPlayOn(supportsWebView: true), isFalse);
  });

  test('Android keeps both HLS and ClearKey DASH', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(hls.isSupportedOnDevice, isTrue);
    expect(dash.isSupportedOnDevice, isTrue);
    expect(dash.canPlayOn(supportsWebView: true), isTrue);
  });
}
