import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/crypto/ak47_crypto.dart';

void main() {
  test('AK47 payload round trip', () {
    final value = <dynamic>[
      <String, dynamic>{'event': '{"teamAName":"A","teamBName":"B"}'},
    ];
    final plain = utf8.encode(jsonEncode(value));

    final encrypted =
        enc.Encrypter(
              enc.AES(
                enc.Key(Uint8List.fromList(utf8.encode(Ak47Crypto.keyText))),
                mode: enc.AESMode.cbc,
              ),
            )
            .encryptBytes(
              plain,
              iv: enc.IV(Uint8List.fromList(utf8.encode(Ak47Crypto.ivText))),
            )
            .bytes;

    // Reverse of decrypt: inner base64 -> swap pairs -> reverse -> outer base64.
    final inner = utf8.encode(base64.encode(encrypted));
    final swapped = Uint8List.fromList(inner);
    for (var i = 0; i < swapped.length - 1; i += 2) {
      final temp = swapped[i];
      swapped[i] = swapped[i + 1];
      swapped[i + 1] = temp;
    }
    final outer = base64.encode(swapped.reversed.toList());

    expect(Ak47Crypto.decrypt(outer), equals(value));
  });
}
