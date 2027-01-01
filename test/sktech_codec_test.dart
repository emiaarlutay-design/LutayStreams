import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/crypto/app_codecs.dart';

void main() {
  test('SKTech live events.txt decodes to the double-wrapped event list', () {
    final token = File('test/fixtures/sktech_events.txt').readAsStringSync();
    final decoded = jsonDecode(AppCodecs.sktechAppDecrypt(token));
    expect(decoded, isA<List>());
    final list = decoded as List;
    expect(list, isNotEmpty);
    expect((list.first as Map).containsKey('event'), isTrue);
  });
}
