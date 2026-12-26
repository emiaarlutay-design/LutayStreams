import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:encrypt/encrypt.dart' as enc;
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/gcm.dart';
import 'package:pointycastle/pointycastle.dart' as pc;

import 'sxr.dart';

/// SportzX payload schemes:
///  * V3 (prefix 0x03) — custom SXR sponge cipher ([decodeSxr]).
///  * V4 (prefix 0x04) — native AES-128-GCM + HMAC-SHA256 tag, key derived
///    from the APK signing cert via the recovered `sx2/v4` KDF.
///  * legacy — AES-128-CBC with two hardcoded key/IV pairs.
abstract final class SportzXCrypto {
  static Object decode(String payload) {
    final raw = _normalize(payload);
    final prefix = raw.isEmpty ? -1 : raw[0];
    Object? lastError;
    if (prefix == 0x04) {
      try {
        return decodeV4(payload);
      } catch (error) {
        lastError = error;
      }
    }
    if (prefix == 0x03 || prefix == 0x04) {
      try {
        return decodeSxr(payload);
      } catch (error) {
        lastError = error;
      }
    }
    try {
      return decodeLegacy(payload);
    } catch (error) {
      lastError = error;
    }
    throw FormatException('SportzX decode failed: $lastError');
  }

  static Object decodeFallback2(String payload) {
    final raw = _normalize(payload);
    final decrypter = enc.Encrypter(
      enc.AES(
        enc.Key(Uint8List.fromList(utf8.encode('6ayJ7jo@ao#pxVc%'))),
        mode: enc.AESMode.cbc,
      ),
    );
    final plain = decrypter.decryptBytes(
      enc.Encrypted(raw),
      iv: enc.IV(Uint8List.fromList(utf8.encode('HsjJTCA7jJztpL2w'))),
    );
    return jsonDecode(utf8.decode(plain, allowMalformed: true));
  }

  static const List<(String, String)> _legacyPairs = <(String, String)>[
    ('6ayJ7jo@ao#pxVc%', 'HsjJTCA7jJztpL2w'),
    ('HmIcX6iHMHfI0zji', 'MZ63rk5cIGYEy0GY'),
  ];

  static Object decodeLegacy(String payload) {
    final raw = _normalize(payload);
    Object? lastError;
    for (final (key, iv) in _legacyPairs) {
      try {
        final decrypter = enc.Encrypter(
          enc.AES(
            enc.Key(Uint8List.fromList(utf8.encode(key))),
            mode: enc.AESMode.cbc,
          ),
        );
        final plain = decrypter.decryptBytes(
          enc.Encrypted(raw),
          iv: enc.IV(Uint8List.fromList(utf8.encode(iv))),
        );
        final text = utf8.decode(plain).trimLeft();
        if (text.startsWith('{') || text.startsWith('[')) {
          return jsonDecode(text);
        }
        lastError = const FormatException('legacy plaintext is not JSON');
      } catch (error) {
        lastError = error;
      }
    }
    throw FormatException('legacy SportzX decode failed: $lastError');
  }

  // --------------------------------------------------------------------- V4
  static final Uint8List _certHash = _fromHex(
    '1676ec7db4771b0d826d70369b579684b182d2c0133be041bdd55f5d6d79a98b',
  );
  static final Uint8List _v4Salt = _fromHex(
    '4adba5957f758ed2c0bd05285ec384687305bdf1468ca9766eec4829354b1d07',
  );
  static const String _package = 'com.sportzx.live';

  static Uint8List _fromHex(String hex) => Uint8List.fromList(<int>[
    for (var i = 0; i + 1 < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);

  static Uint8List _hmacSha256(List<int> key, List<int> data) =>
      Uint8List.fromList(crypto.Hmac(crypto.sha256, key).convert(data).bytes);

  static bool _bytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// Decodes a V4 payload:
  /// `0x04 || kdf_nonce[16] || gcm_nonce[12] || ciphertext ||
  ///   gcm_tag[16] || hmac_tag[32]`, GCM AAD = the 29-byte header.
  static Object decodeV4(String payload) {
    final raw = _normalize(payload);
    if (raw.length < 29 + 48 || raw[0] != 0x04) {
      throw const FormatException('not a V4 payload');
    }
    final kdfNonce = raw.sublist(1, 17);
    final gcmNonce = raw.sublist(17, 29);
    final header = raw.sublist(0, 29);
    final cipherAndTag = raw.sublist(29, raw.length - 32);
    final hmacTag = raw.sublist(raw.length - 32);

    final prk = _hmacSha256(kdfNonce, <int>[
      ..._certHash,
      ...utf8.encode(_package),
      ..._v4Salt,
    ]);
    final encKey = _hmacSha256(
      prk,
      utf8.encode('sx2/v4/enc\x01'),
    ).sublist(0, 16);
    final macKey = _hmacSha256(prk, utf8.encode('sx2/v4/mac\x01'));

    final expected = _hmacSha256(macKey, raw.sublist(0, raw.length - 32));
    if (!_bytesEqual(expected, hmacTag)) {
      throw const FormatException('V4 HMAC tag mismatch');
    }

    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        false,
        pc.AEADParameters(
          pc.KeyParameter(encKey),
          128,
          Uint8List.fromList(gcmNonce),
          Uint8List.fromList(header),
        ),
      );
    final out = Uint8List(cipherAndTag.length);
    var len = cipher.processBytes(
      Uint8List.fromList(cipherAndTag),
      0,
      cipherAndTag.length,
      out,
      0,
    );
    len += cipher.doFinal(out, len);
    final plain = out.sublist(0, len);
    return jsonDecode(utf8.decode(plain));
  }

  static Uint8List _normalize(String payload) {
    final compact = payload.trim().replaceAll(RegExp(r'\s+'), '');
    final standard = compact
        .replaceAll('-', '+')
        .replaceAll('_', '/')
        .replaceAll(RegExp(r'=+$'), '');
    final padding = '=' * ((4 - standard.length % 4) % 4);
    return Uint8List.fromList(base64.decode('$standard$padding'));
  }
}
