import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/crypto/sxr.dart';

void main() {
  test('SXR v3 encrypt/decrypt round trip', () {
    final payload = <String, dynamic>{
      'events': <dynamic>[
        <String, dynamic>{'id': 50002, 'name': 'Formula 1'},
        <String, dynamic>{'id': 50004, 'name': 'UFC Fight Night'},
      ],
    };

    final encoded = encodeSxr(payload);
    expect(decodeSxr(encoded), equals(payload));
  });
}
