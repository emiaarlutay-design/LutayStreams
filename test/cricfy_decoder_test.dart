import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/crypto/sportify_crypto.dart';

void main() {
  String fixture(String name) =>
      File('test/fixtures/cricfy/$name').readAsStringSync().trim();

  test('Cricfy Baker.merge cascade decodes app_new (static pair 2)', () {
    final decoded = jsonDecode(
      SportifyCrypto.cricifyDecrypt(fixture('app_new.txt')),
    ) as Map<String, dynamic>;
    expect(decoded['sig'], isNotEmpty);
    expect(decoded['version'], isA<int>());
  });

  test('Cricfy Baker.merge cascade decodes live events (static pair 1)', () {
    final decoded = jsonDecode(
      SportifyCrypto.cricifyDecrypt(fixture('live_events.txt')),
    ) as List<dynamic>;
    expect(decoded, isNotEmpty);
    final first = decoded.first as Map<String, dynamic>;
    expect(first.containsKey('eventInfo'), isTrue);
    expect(first.containsKey('formats'), isTrue);
  });

  test('Cricfy Baker.merge cascade decodes channel stream links', () {
    final decoded = jsonDecode(
      SportifyCrypto.cricifyDecrypt(fixture('channels_tntsports1.txt')),
    ) as Map<String, dynamic>;
    final urls = decoded['streamUrls'] as List<dynamic>;
    expect(urls, isNotEmpty);
    final first = urls.first as Map<String, dynamic>;
    expect(first['link'].toString(), startsWith('http'));
  });
}
