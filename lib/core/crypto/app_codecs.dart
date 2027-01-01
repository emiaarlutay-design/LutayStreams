import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;

import 'sportify_crypto.dart';

/// Payload codecs recovered from the streaming apps in `App Aks`
/// (CrexiFy, PlayZ, GeeSports, AK47Sports, LivXow/CricZ TV, SK Tech).
/// Each is a direct port of the decompiled app decoder (see
/// `api_recovery/apps_codec.py`); cascades try variants in app order and
/// return the first result that parses as JSON.
abstract final class AppCodecs {
  static Uint8List _b64d(String value) => SportifyCrypto.decodeBase64(value);

  static Uint8List _pairswap(List<int> data) {
    final out = Uint8List.fromList(data);
    for (var i = 0; i + 1 < out.length; i += 2) {
      final temp = out[i];
      out[i] = out[i + 1];
      out[i + 1] = temp;
    }
    return out;
  }

  static Uint8List _pairswapReverse(List<int> data) =>
      Uint8List.fromList(_pairswap(data).reversed.toList());

  static Uint8List _aesCbc(List<int> cipher, List<int> key, List<int> iv) {
    if (cipher.isEmpty || cipher.length % 16 != 0) {
      throw FormatException('AES-CBC input length ${cipher.length} invalid');
    }
    final decrypter = enc.Encrypter(
      enc.AES(enc.Key(Uint8List.fromList(key)), mode: enc.AESMode.cbc),
    );
    return Uint8List.fromList(
      decrypter.decryptBytes(
        enc.Encrypted(Uint8List.fromList(cipher)),
        iv: enc.IV(Uint8List.fromList(iv)),
      ),
    );
  }

  static bool _looksJson(String text) {
    final trimmed = text.trimLeft();
    return trimmed.startsWith('{') || trimmed.startsWith('[');
  }

  static String _strictUtf8(List<int> bytes) => utf8.decode(bytes);

  static String _cascade(List<String Function()> attempts) {
    Object? lastError;
    for (final attempt in attempts) {
      try {
        final out = attempt();
        if (_looksJson(out)) return out;
        lastError = const FormatException('decoder returned non-JSON output');
      } catch (error) {
        lastError = error;
      }
    }
    throw FormatException('all codec variants failed: $lastError');
  }

  /// `ik.F(s)`: base64-decode to ASCII, pair-swap chars, reverse.
  static String _ikF(String value) {
    final raw = utf8.decode(_b64d(value), allowMalformed: true);
    final units = raw.codeUnits.toList();
    for (var i = 0; i + 1 < units.length; i += 2) {
      final temp = units[i];
      units[i] = units[i + 1];
      units[i + 1] = temp;
    }
    return String.fromCharCodes(units.reversed);
  }

  // ---------------------------------------------------------------- CrexiFy
  static const String _crexifyKey = 'ST1FR1lUTG1Lc2lt';
  static const String _crexifyIvHello = 'mP7K9x2vfLQ8b1w3';
  static const String _crexifyIvAlt = '3fK9x2mP7vL1wQ8b';
  static const String _crexifyKey2 = 'k8Ml5bk4xK1kM9oP';
  static const String _crexifyIv2 = 'G6K4nM8mVlBL8p51';

  static String crexifyDecrypt(String token) {
    final value = token.trim();
    return _cascade(<String Function()>[
      () => _strictUtf8(
        _aesCbc(
          _b64d(utf8.decode(_pairswapReverse(_b64d(value)))),
          utf8.encode(_crexifyKey),
          utf8.encode(_crexifyIvHello),
        ),
      ),
      () {
        final step1 = utf8.decode(_b64d(value), allowMalformed: true);
        final strF = _ikF(step1);
        return _strictUtf8(
          _aesCbc(
            utf8.encode(strF),
            utf8.encode(_crexifyKey),
            utf8.encode(_crexifyIvAlt),
          ),
        );
      },
      () => _strictUtf8(
        _aesCbc(
          _b64d(_ikF(value)),
          utf8.encode(_crexifyKey),
          utf8.encode(_crexifyIvAlt),
        ),
      ),
      () => _strictUtf8(
        _aesCbc(
          _b64d(value),
          utf8.encode(_crexifyKey2),
          utf8.encode(_crexifyIv2),
        ),
      ),
    ]);
  }

  // ------------------------------------------------------------------- PlayZ
  static const String _playzSubSrc =
      'aAbBcCdDeEfFgGhHiIjJkKlLmMnNoOpPqQrRsStTuUvVwWxXyYzZ';
  static const String _playzSubDst =
      'fFgGjJkKaApPbBmMoOzZeEnNcCdDrRqQtTvVuUxXhHiIwWyYlLsS';

  static String _playzSubB64(String value) {
    final inv = <String, String>{
      for (var i = 0; i < _playzSubSrc.length; i++)
        _playzSubDst[i]: _playzSubSrc[i],
    };
    final mapped = value.split('').map((c) => inv[c] ?? c).join();
    return utf8.decode(_b64d(mapped), allowMalformed: true);
  }

  static String playzDecrypt(String token) {
    final value = token.trim();
    return _cascade(<String Function()>[
      () => _strictUtf8(
        _aesCbc(
          _b64d(utf8.decode(_pairswapReverse(_b64d(value)))),
          utf8.encode('cz14RStkN01PVE5w'),
          utf8.encode('WTlEvckd2UR41sdk'),
        ),
      ),
      () => _strictUtf8(
        _aesCbc(
          _b64d(_playzSubB64(value)),
          utf8.encode('b/1jml5nk4x5k7pN'),
          utf8.encode('14nMk8mN5Kl5KL7l'),
        ),
      ),
      () => _strictUtf8(
        _aesCbc(
          _b64d(value),
          utf8.encode('m5Kl5nk4xK1kN7pN'),
          utf8.encode('k5K4nM8mKlNL7l15'),
        ),
      ),
    ]);
  }

  // ------------------------------------------------------- native template
  /// Exact emulation of the native lenient base64 decoder: stops at the
  /// first `=`, skips non-alphabet bytes.
  static Uint8List nativeB64Decode(List<int> data) {
    var end = data.length;
    final nul = data.indexOf(0);
    if (nul >= 0) end = nul;
    final out = <int>[];
    var acc = 0;
    var st = 0;
    for (var i = 0; i < end; i++) {
      final c = data[i] & 0xFF;
      final int v;
      if (((c + 0xBF) & 0xFF) < 0x1A) {
        v = c - 0x41;
        if (v < 0) {
          if (c == 0x3D) break;
          continue;
        }
      } else if (((c + 0x9F) & 0xFF) < 0x1A) {
        v = c - 0x47;
      } else if (((c - 0x30) & 0xFF) < 10) {
        v = c + 4;
      } else if (c == 0x2B) {
        v = 0x3E;
      } else if (c == 0x2F) {
        v = 0x3F;
      } else {
        if (c == 0x3D) break;
        continue;
      }
      acc = ((acc << 6) | v) & 0xFFFFFFFF;
      if (st < 2) {
        st += 6;
      } else {
        st -= 2;
        out.add((acc >> st) & 0xFF);
      }
    }
    return Uint8List.fromList(out);
  }

  static Uint8List _fromHex(String hex) => Uint8List.fromList(<int>[
    for (var i = 0; i + 1 < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);

  /// key = b64encode(pairswap(reverse(b64encode(sha256(cert_der)))))[:16]
  static Uint8List nativeTemplateKey(String certSha256Hex) {
    final certHash = _fromHex(certSha256Hex);
    final stage1 = utf8.encode(base64.encode(certHash));
    final stage2 = _pairswap(stage1.reversed.toList());
    return Uint8List.fromList(
      utf8.encode(base64.encode(stage2)).sublist(0, 16),
    );
  }

  static String _nativeDecode2(
    String token,
    String certSha256Hex,
    String staticIv,
  ) {
    final stage1 = nativeB64Decode(utf8.encode(token.trim()));
    final stage3 = nativeB64Decode(_pairswap(stage1).reversed.toList());
    if (stage3.length % 16 != 0) {
      throw FormatException('native decode2: bad length ${stage3.length}');
    }
    return _strictUtf8(
      _aesCbc(stage3, nativeTemplateKey(certSha256Hex), utf8.encode(staticIv)),
    );
  }

  static String _nativeDecode1(
    String token,
    String certSha256Hex,
    String staticIv1,
  ) {
    final stage1 = nativeB64Decode(utf8.encode(token.trim()));
    if (stage1.length % 16 != 0) {
      throw FormatException('native decode1: bad length ${stage1.length}');
    }
    final mid = _aesCbc(
      stage1,
      nativeTemplateKey(certSha256Hex),
      utf8.encode(staticIv1),
    );
    return _strictUtf8(nativeB64Decode(_pairswap(mid).reversed.toList()));
  }

  // GeeSports (com.live.geesports): decode1 then decode2.
  static const String _geesportsCert =
      '3414d50a9c379fc7971657ddc32714fe265937b67013a872326a08a95a50b2f1';

  static String geesportsDecrypt(String token) {
    return _cascade(<String Function()>[
      () => _nativeDecode1(token, _geesportsCert, '9Kkmbnli5hKsNm9k'),
      () => _nativeDecode2(token, _geesportsCert, 'bkmlmKnk9i5Khs9n'),
    ]);
  }

  // LivXow / CricZ TV v7.4 share this native template (same cert + IV).
  // NOTE: the live server token migrated format and currently fails here;
  // the cascade in [livXowDecrypt] falls back to the older Java codec.
  static const String _livxowCert =
      '9ff349c0c047abd68e169980484b43926b6ff2d251a430fe44e3ae3e2930e1d2';

  static String livxowNativeDecrypt(String token) =>
      _nativeDecode2(token, _livxowCert, 'K9mX2qP7vL4nR8sT');

  static String livXowDecrypt(String token) {
    return _cascade(<String Function()>[
      () => livxowNativeDecrypt(token),
      () => SportifyCrypto.livXowDecrypt(token),
    ]);
  }

  // ---------------------------------------------------------------- SK Tech
  static String _skFilter(String value) {
    final out = StringBuffer();
    for (final unit in value.codeUnits) {
      if (unit < 48 ||
          (unit >= 48 && unit < 58) ||
          (unit >= 65 && unit < 91) ||
          (unit >= 97 && unit < 123)) {
        out.writeCharCode(unit);
      }
    }
    final text = out.toString();
    return text + '=' * ((4 - text.length % 4) % 4);
  }

  /// SK Tech's own Java `DataHelper.AppData` codec, then the older
  /// four-pass pipeline from the sportify-api port.
  static String sktechAppDecrypt(String token) {
    return _cascade(<String Function()>[
      () {
        final raw = _b64d(_skFilter(token.trim()));
        if (raw.isEmpty || raw.length % 16 != 0) {
          throw const FormatException('sktech attempt1: bad length');
        }
        return _strictUtf8(
          _aesCbc(
            raw,
            utf8.encode('ST00ZGt3UGlPdVJP'),
            utf8.encode('V9LQR42pNKc7smaX'),
          ),
        );
      },
      () {
        final raw = _pairswapReverse(_b64d(_skFilter(token.trim())));
        final innerText = utf8.decode(raw, allowMalformed: true);
        return _strictUtf8(
          _aesCbc(
            _b64d(_skFilter(innerText)),
            utf8.encode('ST00ZGt3UGlPdVJP'),
            utf8.encode('d2WT1lR4ckEvUsdk'),
          ),
        );
      },
      () => SportifyCrypto.skTechDecrypt(token),
    ]);
  }

  /// AK47Sports cascade (w7.d + playback): native decode2 with cert-derived
  /// key (az1sUE8zNnNUVXpN, IV dz00QVhsNmZZU0Fw), Java AES, then playback AES.
  /// JSON-gated like the app: first decoder producing JSON wins.
  static String aksportsDecrypt(String token) => _cascade(<String Function()>[
    () => _nativeDecode2(
      token,
      '98b7f4eeb9cfc4f723d1d1fc2b210d07254e714db29f9069ccc4d4eac3b794f9',
      'dz00QVhsNmZZU0Fw',
    ),
    () => _strictUtf8(
      _aesCbc(
        _b64d(token.trim()),
        utf8.encode('l9K5bT5xC1wP7pK1'),
        utf8.encode('k5K4nN7oU8hL6l19'),
      ),
    ),
    () => _strictUtf8(
      _aesCbc(
        _b64d(token.trim()),
        utf8.encode('l2K5wB8xC1wP7rK1'),
        utf8.encode('n0K4nP8uB8hH1l18'),
      ),
    ),
  ]);
}
