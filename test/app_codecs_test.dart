import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/crypto/app_codecs.dart';
import 'package:lutaystreams/core/crypto/sportify_crypto.dart';
import 'package:lutaystreams/core/crypto/sportzx_crypto.dart';

// Vectors generated with the reference Python codecs in
// `App Aks/api_recovery` (apps_codec.py / sportzx_codec.py), each verified
// to round-trip through the Python decoder before being frozen here.
const String _pt = '[{"event":"probe"}]';

void main() {
  test('CrexiFy hello variant', () {
    expect(
      AppCodecs.crexifyDecrypt(
        'Yz1oSXl5cnBTcEtQODlCY1F3R3ltTDBJVDlORFRkNVhSN1J4Smg3bWxKSDU=',
      ),
      _pt,
    );
  });

  test('CrexiFy plain variant', () {
    expect(
      AppCodecs.crexifyDecrypt('I3mb7WYkevWCA17aBN2jQVun4ELOszhwaGEZBO6YZxg='),
      _pt,
    );
  });

  test('PlayZ Px variant', () {
    expect(
      AppCodecs.playzDecrypt(
        'az13LzBZOGg5WTh4OCtHbGdUc3hLVmpFeFpBSXhKNzRKR0FsS2JzNXlVUnY=',
      ),
      _pt,
    );
  });

  test('PlayZ substitution variant', () {
    expect(
      AppCodecs.playzDecrypt(
        'TXT4N01QkPVefeyoXXViRHDYXW1VadSYD0mGk0DZXXD2IsmJE29Nk2Ixgs0=',
      ),
      _pt,
    );
  });

  test('PlayZ plain variant', () {
    expect(
      AppCodecs.playzDecrypt('wYewaQ+NvxE9TyOcmBGXVulHIuZo7oGVJ4vuuPB0UUk='),
      _pt,
    );
  });

  test('GeeSports native decode2', () {
    expect(
      AppCodecs.geesportsDecrypt(
        'cz1zZGhMeUxPVmpMdVMyZjR5cEJZVWs5aDZpUUlseWhERlBUaE9aZnExZi8=',
      ),
      _pt,
    );
  });

  test('LivXow native decode2 (synthetic; live token migrated)', () {
    expect(
      AppCodecs.livxowNativeDecrypt(
        'WT1IR25WN1NlNmErNHNMUHFXMWMvbEJKZGFQOXRWc2o5dkU5L0dqSzFlM1M=',
      ),
      _pt,
    );
  });

  test('PLAYfy ohMyNo DEADBEEF container', () {
    expect(
      SportifyCrypto.playFyDecrypt(
        '3q2-7wAAACA4zeKI8GD6j0dqtoEf8hV2fDURe_Ykj9itFXzUVmiYzAAAABAwMTIzNDU2Nzg5YWJjZGVmQgW3p7wccasfnOmIykNyLIZZkGDHhv9YOgjaOcCVB3U=',
      ),
      _pt,
    );
  });

  test('SportzX V4 native GCM', () {
    final decoded = SportzXCrypto.decodeV4(
      'BAABAgMEBQYHCAkKCwwNDg8AAQIDBAUGBwgJCgsBUODqKkTEDHO2LRO9j0GnDhpLZG01M-G_R5m98C8OdNzqZ8jo33ZFWjDLom4CyJCYKWLJ8HJG-dxDiwojNWI6xIBy',
    );
    expect(decoded, <Object?>[
      <String, Object?>{'event': 'probe'},
    ]);
  });
}
