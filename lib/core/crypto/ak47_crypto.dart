import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;

/// Port of AK47LiveProvider's `_decryptAk47Payload`: base64 → adjacent byte
/// pair swap → reverse → base64 → AES-128-CBC (PKCS7).
abstract final class Ak47Crypto {
  static const String keyText = 'az1sUE8zNnNUVXpN';
  static const String ivText = 'dz00QVhsNmZZU0Fw';

  static Object? decrypt(String rawBase64) {
    final trimmed = rawBase64.trim();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      return jsonDecode(trimmed);
    }
    for (final swap in <bool>[true, false]) {
      try {
        final bytes = base64.decode(trimmed);
        final candidate = Uint8List.fromList(bytes);
        if (swap) {
          for (var i = 0; i < candidate.length - 1; i += 2) {
            final temp = candidate[i];
            candidate[i] = candidate[i + 1];
            candidate[i + 1] = temp;
          }
        }
        final reversed = Uint8List.fromList(candidate.reversed.toList());
        final inner = utf8.decode(reversed, allowMalformed: true);
        final ciphertext = base64.decode(inner.trim());
        if (ciphertext.length % 16 != 0) continue;
        final decrypter = enc.Encrypter(
          enc.AES(
            enc.Key(Uint8List.fromList(utf8.encode(keyText))),
            mode: enc.AESMode.cbc,
          ),
        );
        final plain = decrypter.decryptBytes(
          enc.Encrypted(ciphertext),
          iv: enc.IV(Uint8List.fromList(utf8.encode(ivText))),
        );
        return jsonDecode(utf8.decode(plain, allowMalformed: true));
      } catch (_) {}
    }
    return null;
  }
}
