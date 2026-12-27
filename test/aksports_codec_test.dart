import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/crypto/app_codecs.dart';

void main() {
  test('AK47Sports live events token decodes to the event list', () {
    final token = File('test/fixtures/aksports_events.txt').readAsStringSync();
    final decoded = jsonDecode(AppCodecs.aksportsDecrypt(token));
    expect(decoded, isA<List>());
    final list = decoded as List;
    expect(list, isNotEmpty);
    final first = list.first;
    expect(first, isA<Map>());
    expect((first as Map).containsKey('event'), isTrue);
  });

  test('AK47Sports Java-only app.txt token decodes too', () {
    final token = File('test/fixtures/aksports_app.txt').readAsStringSync();
    final decoded = jsonDecode(AppCodecs.aksportsDecrypt(token));
    expect(decoded, isA<List>());
    expect((decoded as List), isNotEmpty);
  });
}
