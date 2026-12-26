import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/crypto/sportify_crypto.dart';

String _encrypt(String plain, String key, String iv) {
  final encrypter = enc.Encrypter(
    enc.AES(
      enc.Key(Uint8List.fromList(utf8.encode(key))),
      mode: enc.AESMode.cbc,
    ),
  );
  final encrypted = encrypter.encrypt(
    plain,
    iv: enc.IV(Uint8List.fromList(utf8.encode(iv))),
  );
  return encrypted.base64;
}

void main() {
  test('Cricify AES-128-CBC payload', () {
    const plain = '{"matchId":"cric_99","name":"IND vs ENG"}';
    final cipher = _encrypt(plain, '3hHzxYAgSGI8/ham', 'UqCvkvjecEIz842V');
    expect(SportifyCrypto.cricifyDecrypt(cipher), plain);
  });

  test('LivXow substitution + AES-128-CBC payload', () {
    const plain = '{"event":"World Cup Semi-Final"}';
    final cipher = _encrypt(plain, 'M8mkKlNL75K4nl15', 'kN7m5Kl1pN5nk4xK');
    const from = 'fFgGjJkKaApPbBmMoOzZeEnNcCdDrRqQtTvVuUxXhHiIwWyYlLsS';
    const to = 'aAbBcCdDeEfFgGhHiIjJkKlLmMnNoOpPqQrRsStTuUvVwWxXyYzZ';
    final substituted = cipher.split('').map((c) {
      final index = to.indexOf(c);
      return index < 0 ? c : from[index];
    }).join();
    expect(SportifyCrypto.livXowDecrypt(substituted), plain);
  });

  test('PlayFy derived FNV key/IV payload', () {
    const lora =
        'zH7hY9@lO=8uXk#f%mI/VvJd2G10Z5eU+L6Pi&aEbwA4scBCStQ3KyWqRjDgnoMRP';
    const sig = 'Mc1pOdG+rjLRsO8tlGCxcBFqGIU';
    const plain = '{"stream":"https://example.com/live.m3u8"}';
    final key = utf8.decode(SportifyCrypto.playFyKey(lora, sig));
    final iv = utf8.decode(SportifyCrypto.playFyIv(lora, sig));
    final cipher = _encrypt(plain, key, iv);
    expect(SportifyCrypto.playFyDecrypt(cipher), plain);
  });

  test('PlayFy derived payload uses Java NoPadding zero-fill', () {
    // Vector from apps_codec.playfy_ohmyyes: AES/CBC/NoPadding with the
    // plaintext zero-padded. The encrypt package's PKCS7 unpadder throws on
    // this shape, so playFyDecrypt must strip/cut manually.
    expect(
      SportifyCrypto.playFyDecrypt(
        'IMpUog2tWfJfZuxHWKX4iqCOKkbHjYsFtQMPVhsBPwM=',
      ),
      '[{"id":"5","title":"SmackDown"}]',
    );
  });

  test('PlayZTV reverse + adjacent swap payload', () {
    const plain = '{"match":"IND vs AUS Final","status":"LIVE"}';
    final cipher = _encrypt(plain, 'cz14RStkN01PVE5w', 'WTlEvckd2UR41sdk');
    // The upstream fixture swaps/reverses the ASCII bytes of the base64 string.
    final bytes = Uint8List.fromList(utf8.encode(cipher));
    final swapped = Uint8List.fromList(bytes);
    for (var i = 0; i < swapped.length - 1; i += 2) {
      final temp = swapped[i];
      swapped[i] = swapped[i + 1];
      swapped[i + 1] = temp;
    }
    final outer = base64.encode(swapped.reversed.toList());
    expect(SportifyCrypto.playZtvDecrypt(outer), plain);
  });

  test('SKTech plain base64 pass', () {
    const plain = '[{"id":"1","title":"Test Event"}]';
    final cipher = _encrypt(plain, 'l2l5kB7xC5qP1rK1', 'p1K5nP7uB8hH1l19');
    expect(SportifyCrypto.skTechDecrypt(cipher), plain);
  });

  test('SportzX legacy fallback key', () {
    const plain = '{"event":"IPL 2026 Final","status":"LIVE"}';
    final cipher = _encrypt(plain, '8UWfdtew@6l95L2=', '1iRH!K&tz3hb%bSw');
    expect(SportifyCrypto.sportzX2Decrypt(cipher), plain);
  });
}
