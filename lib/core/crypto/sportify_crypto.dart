import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:encrypt/encrypt.dart' as enc;
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/cbc.dart';
import 'package:pointycastle/pointycastle.dart' as pc;

import 'sportzx_crypto.dart';

/// Crypto primitives shared by the providers from `harsh-found/sportify-api`.
/// Each function is a direct port of the provider's TypeScript implementation
/// in that repository; no WebView, WASM or network bridge is involved.
abstract final class SportifyCrypto {
  /// Normalises the URL-safe / unpadded base64 used by the feeds.
  static Uint8List decodeBase64(String value) {
    var text = value.trim().replaceAll(RegExp(r'\s+'), '');
    text = text.replaceAll('-', '+').replaceAll('_', '/');
    text = text.replaceAll(RegExp(r'=+$'), '');
    final padding = '=' * ((4 - text.length % 4) % 4);
    return Uint8List.fromList(base64.decode('$text$padding'));
  }

  /// AES-128/256-CBC with automatic PKCS#7 unpadding, as used by every
  /// provider's `crypto.createDecipheriv(..., "aes-*-cbc")` call.
  static String aesCbcDecrypt(
    String payload, {
    required String key,
    required String iv,
    bool decodeBase64 = true,
  }) {
    final trimmed = payload.trim();
    // Several feeds already return plaintext when their cipher rotates.
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) return trimmed;
    final cipherBytes = decodeBase64
        ? SportifyCrypto.decodeBase64(payload)
        : utf8.encode(payload);
    if (cipherBytes.isEmpty || cipherBytes.length % 16 != 0) {
      return trimmed;
    }
    final decrypter = enc.Encrypter(
      enc.AES(
        enc.Key(Uint8List.fromList(utf8.encode(key))),
        mode: enc.AESMode.cbc,
      ),
    );
    try {
      final plain = decrypter.decryptBytes(
        enc.Encrypted(Uint8List.fromList(cipherBytes)),
        iv: enc.IV(Uint8List.fromList(utf8.encode(iv))),
      );
      return utf8.decode(plain, allowMalformed: true);
    } catch (_) {
      return trimmed;
    }
  }

  static const _cricfyPair1Key = '3hHzxYAgSGI8/ham';
  static const _cricfyPair1Iv = 'UqCvkvjecEIz842V';
  static const _cricfyPair2Key = 'MqeYGCT4AYKoHKrT';
  static const _cricfyPair2Iv = 'oHKrTQuPx8zl8oJ+';

  static bool _cricfyIsJsonStart(String text) {
    final trimmed = text.trimLeft();
    return trimmed.startsWith('[') || trimmed.startsWith('{');
  }

  static String? _cricfyAesBytes(Uint8List bytes, Uint8List key, Uint8List iv) {
    if (bytes.isEmpty || bytes.length % 16 != 0) return null;
    try {
      final plain = enc.Encrypter(enc.AES(enc.Key(key), mode: enc.AESMode.cbc))
          .decryptBytes(enc.Encrypted(bytes), iv: enc.IV(iv));
      return utf8.decode(plain, allowMalformed: true);
    } catch (_) {
      return null;
    }
  }

  /// Cricfy v7.5 native `Baker.merge` cascade.
  ///
  /// Main branch derives a SHA-256 stream from `salt = raw[:16]` to unmask
  /// `raw[16:]`, then AES-CBC decrypts with `SHA256(salt)` split into key/IV.
  /// Live tokens also use two static AES-CBC pairs: pair1 for catalogue/
  /// channel endpoints, pair2 for app/app_new. A branch is accepted only when
  /// its plaintext starts with `[` or `{`.
  static String cricifyDecrypt(String raw) {
    final trimmed = raw.trim();
    if (_cricfyIsJsonStart(trimmed)) return trimmed;
    final bytes = decodeBase64(trimmed);
    if (bytes.length > 16) {
      final salt = Uint8List.sublistView(bytes, 0, 16);
      final rest = Uint8List.sublistView(bytes, 16);
      final mask = <int>[];
      var counter = 0;
      while (mask.length < rest.length) {
        final block = Uint8List(20);
        block.setRange(0, 16, salt);
        block[16] = (counter >> 24) & 0xff;
        block[17] = (counter >> 16) & 0xff;
        block[18] = (counter >> 8) & 0xff;
        block[19] = counter & 0xff;
        mask.addAll(crypto.sha256.convert(block).bytes);
        counter++;
      }
      final unmasked = Uint8List(rest.length);
      for (var i = 0; i < rest.length; i++) {
        unmasked[i] = rest[i] ^ mask[i];
      }
      final digest = crypto.sha256.convert(salt).bytes;
      final main = _cricfyAesBytes(
        unmasked,
        Uint8List.fromList(digest.sublist(0, 16)),
        Uint8List.fromList(digest.sublist(16, 32)),
      );
      if (main != null && _cricfyIsJsonStart(main)) return main;
    }
    for (final pair in const <List<String>>[
      [_cricfyPair1Key, _cricfyPair1Iv],
      [_cricfyPair2Key, _cricfyPair2Iv],
    ]) {
      final plain = _cricfyAesBytes(
        bytes,
        Uint8List.fromList(utf8.encode(pair[0])),
        Uint8List.fromList(utf8.encode(pair[1])),
      );
      if (plain != null && _cricfyIsJsonStart(plain)) return plain;
    }
    return trimmed;
  }

  static const String _livXowFrom =
      'fFgGjJkKaApPbBmMoOzZeEnNcCdDrRqQtTvVuUxXhHiIwWyYlLsS';
  static const String _livXowTo =
      'aAbBcCdDeEfFgGhHiIjJkKlLmMnNoOpPqQrRsStTuUvVwWxXyYzZ';

  /// LivXow: substitute letters in the base64 *string*, pad, then AES-CBC.
  static String livXowDecrypt(String raw) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) return trimmed;
    final substituted = trimmed.split('').map((char) {
      final index = _livXowFrom.indexOf(char);
      return index < 0 ? char : _livXowTo[index];
    }).join();
    return aesCbcDecrypt(
      substituted,
      key: 'M8mkKlNL75K4nl15',
      iv: 'kN7m5Kl1pN5nk4xK',
    );
  }

  static int _u32(int value) => value & 0xffffffff;

  static int _s32(int value) {
    final unsigned = value & 0xffffffff;
    return unsigned >= 0x80000000 ? unsigned - 0x100000000 : unsigned;
  }

  static int _fnv1a32(List<int> bytes, int seed) {
    var hash = seed & 0xffffffff;
    for (final byte in bytes) {
      hash = ((hash ^ byte) * 0x01000193) & 0xffffffff;
    }
    return hash;
  }

  /// PlayFy derives its AES key/IV from `lora` and `sig` with FNV-1a.
  static Uint8List playFyKey(String lora, String sig) {
    final sigBytes = utf8.encode(sig);
    var hash = _fnv1a32(sigBytes, 0x811c9dc5);
    final key = <int>[];
    var offset = 0;
    for (var i = 0; i < 16; i++) {
      final index = i % sig.length;
      final charValue = _s32(sig.codeUnitAt(index));
      final product = _s32(_s32(hash) * 31);
      final mixed = _u32(_s32(charValue + offset) ^ product);
      hash = mixed;
      key.add(lora.codeUnitAt(mixed % lora.length) & 0xff);
      offset = _u32(offset + 13);
    }
    return Uint8List.fromList(key);
  }

  static Uint8List playFyIv(String lora, String sig) {
    final sigBytes = utf8.encode(sig);
    var hash = _fnv1a32(sigBytes, 0x811c832a);
    final iv = <int>[];
    var offset = 0;
    var loop = 0;
    for (var i = 0; i < 16; i++) {
      final index = loop % sig.length;
      final charValue = _s32(sig.codeUnitAt(index));
      final product = _s32(_s32(hash) * 29);
      final mixed = _u32(_s32(charValue + offset) ^ product);
      hash = mixed;
      iv.add(lora.codeUnitAt(mixed % lora.length) & 0xff);
      loop += 3;
      offset = _u32(offset + 7);
    }
    return Uint8List.fromList(iv);
  }

  static const String _playFyCheckB64 =
      'OM3iiPBg+o9HaraBH/IVdnw1EXv2JI/YrRV81FZomMw=';

  static int _be32(List<int> bytes, int offset) => ByteData.sublistView(
    Uint8List.fromList(bytes),
    offset,
    offset + 4,
  ).getInt32(0, Endian.big);

  static Uint8List _aesCbcNoPad(List<int> cipher, List<int> key, List<int> iv) {
    if (cipher.isEmpty || cipher.length % 16 != 0) {
      throw FormatException('AES-CBC (no pad) length ${cipher.length} invalid');
    }
    final block = CBCBlockCipher(AESEngine())
      ..init(
        false,
        pc.ParametersWithIV<pc.KeyParameter>(
          pc.KeyParameter(Uint8List.fromList(key)),
          Uint8List.fromList(iv),
        ),
      );
    final out = Uint8List(cipher.length);
    for (var off = 0; off < cipher.length; off += 16) {
      block.processBlock(
        Uint8List.fromList(cipher.sublist(off, off + 16)),
        0,
        out,
        off,
      );
    }
    return out;
  }

  /// PLAYfy `ohMyNo`: DEADBEEF container, 32-byte check value, SHA-256 ->
  /// HKDF-expand key/IV, AES-256-CBC/NoPadding, ROR3/XOR unmasking.
  static String _playFyOhMyNo(String payload) {
    final raw = SportifyCrypto.decodeBase64(payload);
    if (raw.length < 16 ||
        raw[0] != 0xDE ||
        raw[1] != 0xAD ||
        raw[2] != 0xBE ||
        raw[3] != 0xEF) {
      throw const FormatException('playfy: bad magic');
    }
    final checkLen = _be32(raw, 4);
    final check = base64.decode(_playFyCheckB64);
    if (checkLen <= 0 || 8 + checkLen > raw.length) {
      throw const FormatException('playfy: bad check length');
    }
    for (var i = 0; i < check.length; i++) {
      if (raw[8 + i] != check[i]) {
        throw const FormatException('playfy: check segment mismatch');
      }
    }
    final saltLen = _be32(raw, 8 + checkLen);
    if (saltLen <= 0) throw const FormatException('playfy: bad salt length');
    final salt = raw.sublist(12 + checkLen, 12 + checkLen + saltLen);
    final ct = raw.sublist(12 + checkLen + saltLen);
    if (ct.isEmpty) throw const FormatException('playfy: empty ciphertext');

    final master = crypto.sha256.convert(salt).bytes;
    final expand = <int>[];
    var t = <int>[];
    var counter = 1;
    while (expand.length < 48) {
      t = crypto.Hmac(
        crypto.sha256,
        master,
      ).convert(<int>[...t, counter]).bytes;
      expand.addAll(t);
      counter++;
    }
    final key = expand.sublist(0, 32);
    final iv = expand.sublist(32, 48);
    final pt = _aesCbcNoPad(ct, key, iv);
    if (pt.length < 4) throw const FormatException('playfy: short plaintext');
    final n = _be32(pt, 0);
    if (n <= 0 || n + 4 > pt.length) {
      throw const FormatException('playfy: bad inner length');
    }
    final plain = Uint8List(n);
    for (var j = 0; j < n; j++) {
      final b = pt[4 + j];
      plain[j] = (((b >> 3) | ((b & 7) << 5)) & 0xFF) ^ check[j % 32];
    }
    return utf8.decode(plain);
  }

  static String playFyDecrypt(String payload, {String? lora, String? sig}) {
    // The app's converter tries ohMyNo (DEADBEEF container) first, then
    // ohMyYes (FNV-derived keys, legacy fallback).
    try {
      return _playFyOhMyNo(payload);
    } catch (_) {}
    const defaultLora =
        'zH7hY9@lO=8uXk#f%mI/VvJd2G10Z5eU+L6Pi&aEbwA4scBCStQ3KyWqRjDgnoMRP';
    const defaultSig = 'Mc1pOdG+rjLRsO8tlGCxcBFqGIU';
    final cipherBytes = SportifyCrypto.decodeBase64(payload);
    try {
      return _aesNoPadStrip(
        cipherBytes,
        playFyKey(lora ?? defaultLora, sig ?? defaultSig).toList(),
        playFyIv(lora ?? defaultLora, sig ?? defaultSig).toList(),
      );
    } catch (_) {
      return _aesNoPadStrip(
        cipherBytes,
        utf8.encode('ouAzyvGQqd5yAi5G'),
        utf8.encode('QC4a1NX)XXEHq1bf'),
      );
    }
  }

  /// PLAYfy's Java side uses AES/CBC/NoPadding: decrypt raw, strip a valid
  /// PKCS#7 tail if present, then cut at the first NUL. (The `encrypt`
  /// package's CBC unpadder throws on the zero-filled tail the server sends.)
  static String _aesNoPadStrip(List<int> cipher, List<int> key, List<int> iv) {
    var pt = _aesCbcNoPad(cipher, key, iv);
    if (pt.isNotEmpty) {
      final pad = pt.last;
      if (pad >= 1 &&
          pad <= 16 &&
          pt.length >= pad &&
          pt.sublist(pt.length - pad).every((b) => b == pad)) {
        pt = pt.sublist(0, pt.length - pad);
      }
    }
    final nul = pt.indexOf(0);
    if (nul >= 0) pt = pt.sublist(0, nul);
    return utf8.decode(pt);
  }

  /// PlayZTV: base64 → swap adjacent bytes → reverse → base64 → AES-CBC.
  static String playZtvDecrypt(
    String raw, {
    String key = 'cz14RStkN01PVE5w',
    String iv = 'WTlEvckd2UR41sdk',
  }) {
    final reversed = Uint8List.fromList(
      SportifyCrypto.decodeBase64(raw).reversed.toList(),
    );
    final swapped = Uint8List.fromList(reversed);
    for (var i = 0; i < swapped.length - 1; i += 2) {
      final temp = swapped[i];
      swapped[i] = swapped[i + 1];
      swapped[i + 1] = temp;
    }
    final inner = utf8.decode(swapped, allowMalformed: true);
    return aesCbcDecrypt(inner, key: key, iv: iv);
  }

  static const String _skTable =
      ' !"#\$%&\'()*+,-./0123456789:;<=>?@EGMNKABUVCDYHLIFPOZQSRWTXJ'
      '[\\]^_`egmnkabuvcdyhlifpozqsrwtxj{|}~\u007f';

  static String _skCustomToStandard(String raw) {
    final buffer = StringBuffer();
    for (final code in raw.codeUnits) {
      if (code < 32) {
        buffer.writeCharCode(code);
      } else if (code < 128) {
        buffer.write(_skTable[code - 32]);
      } else {
        buffer.writeCharCode(code);
      }
    }
    return buffer.toString();
  }

  static String _skPad(String raw) {
    var text = raw.trim();
    while (text.length % 4 != 0) {
      text += '=';
    }
    return text;
  }

  static bool _looksJson(String text) {
    final trimmed = text.trimLeft();
    return trimmed.startsWith('{') || trimmed.startsWith('[');
  }

  /// SKTech's four-pass pipeline (custom-base64, plain base64, V23 byte swap,
  /// legacy key). Mirrors `SKTechProvider.decryptPayload` exactly.
  static String skTechDecrypt(String raw) {
    final trimmed = raw.trim();
    if (_looksJson(trimmed)) return trimmed;

    try {
      final standard = _skCustomToStandard(trimmed);
      final inner = utf8.decode(
        SportifyCrypto.decodeBase64(_skPad(standard)),
        allowMalformed: true,
      );
      final cipher = _skPad(inner.split('').reversed.join());
      final plain = aesCbcDecrypt(
        cipher,
        key: 'l2l5kB7xC5qP1rK1',
        iv: 'p1K5nP7uB8hH1l19',
      );
      if (_looksJson(plain)) return plain;
    } catch (_) {}

    try {
      final plain = aesCbcDecrypt(
        _skPad(trimmed),
        key: 'l2l5kB7xC5qP1rK1',
        iv: 'p1K5nP7uB8hH1l19',
      );
      if (_looksJson(plain)) return plain;
    } catch (_) {}

    try {
      final bytes = SportifyCrypto.decodeBase64(_skPad(trimmed));
      for (var i = 0; i < bytes.length - 1; i += 2) {
        final temp = bytes[i];
        bytes[i] = bytes[i + 1];
        bytes[i + 1] = temp;
      }
      final inner = utf8.decode(bytes.reversed.toList(), allowMalformed: true);
      final cipher = SportifyCrypto.decodeBase64(_skPad(inner));
      if (cipher.length % 16 == 0) {
        final plain = _aesBytes(
          cipher,
          utf8.encode('ST00ZGt3UGlPdVJP'),
          utf8.encode('d2WT1lR4ckEvUsdk'),
        );
        if (_looksJson(plain)) return plain;
      }
    } catch (_) {}

    try {
      final plain = aesCbcDecrypt(
        _skCustomToStandard(trimmed),
        key: 'l2l5kB7xC5qP1rK1',
        iv: 'p1K5nP7uB8hH1l19',
      );
      if (_looksJson(plain)) return plain;
    } catch (_) {}
    return trimmed;
  }

  /// SportzX second variant: scheme-detecting decode (V4 native GCM ->
  /// V3 SXR sponge -> legacy AES pairs) with the TS port's last-resort pair.
  static String sportzX2Decrypt(String raw) {
    try {
      final decoded = SportzXCrypto.decode(raw);
      if (decoded is String) return decoded;
      return jsonEncode(decoded);
    } catch (_) {}
    return aesCbcDecrypt(raw, key: '8UWfdtew@6l95L2=', iv: '1iRH!K&tz3hb%bSw');
  }

  static String _aesBytes(List<int> cipherBytes, List<int> key, List<int> iv) {
    final decrypter = enc.Encrypter(
      enc.AES(enc.Key(Uint8List.fromList(key)), mode: enc.AESMode.cbc),
    );
    final plain = decrypter.decryptBytes(
      enc.Encrypted(Uint8List.fromList(cipherBytes)),
      iv: enc.IV(Uint8List.fromList(iv)),
    );
    return utf8.decode(plain, allowMalformed: true);
  }
}
