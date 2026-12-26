import 'dart:convert';
import 'dart:typed_data';

const List<int> _sxrConsts = <int>[
  1398297139,
  -1640531527,
  2101127200,
  -1028477379,
];

final Uint8List _certHash = _fromHex(
  '1676ec7db4771b0d826d70369b579684b182d2c0133be041bdd55f5d6d79a98b',
);
final Uint8List _pepper = _fromHex(
  'b1657de309d6e790607a5c4ee7d1af4853f571857dc965e65cb56743923a4579',
);
final Uint8List _label = Uint8List.fromList(utf8.encode('SXR3/kdf'));

Uint8List _fromHex(String hex) => Uint8List.fromList(<int>[
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
]);

int _rol32(int value, int bits) {
  final v = value & 0xFFFFFFFF;
  final shift = bits & 31;
  if (shift == 0) return v;
  return ((v << shift) | (v >>> (32 - shift))) & 0xFFFFFFFF;
}

void _qr(Int32List s, int a, int b, int c, int d) {
  s[a] = (s[a] + s[b]) | 0;
  s[d] = _rol32(s[d] ^ s[a], 13);
  s[c] = (s[c] + s[d]) | 0;
  s[b] = _rol32(s[b] ^ s[c], 17);
  s[a] = (s[a] + s[b]) | 0;
  s[d] = _rol32(s[d] ^ s[a], 9);
  s[c] = (s[c] + s[d]) | 0;
  s[b] = _rol32(s[b] ^ s[c], 25);
}

void sxrPermute(Int32List s) {
  for (var round = 0; round < 10; round++) {
    _qr(s, 0, 4, 8, 12);
    _qr(s, 1, 5, 9, 13);
    _qr(s, 2, 6, 10, 14);
    _qr(s, 3, 7, 11, 15);
    _qr(s, 0, 5, 10, 15);
    _qr(s, 1, 6, 11, 12);
    _qr(s, 2, 7, 8, 13);
    _qr(s, 3, 4, 9, 14);
  }
}

int _readI32(List<int> bytes, int offset) => ByteData.sublistView(
  Uint8List.fromList(bytes),
  offset,
  offset + 4,
).getInt32(0, Endian.little);

void _writeI32(Uint8List out, int offset, int value) {
  ByteData.sublistView(
    out,
    offset,
    offset + 4,
  ).setInt32(0, value, Endian.little);
}

class SxrSponge {
  SxrSponge() {
    for (var i = 0; i < 16; i++) {
      state[i] = ((i + 1) * -1640531527) | 0;
    }
  }

  final Int32List state = Int32List(16);
  final Uint8List _buffer = Uint8List(32);
  int _position = 0;

  void absorb(List<int> bytes, [int? length, int offset = 0]) {
    final count = length ?? bytes.length;
    for (var i = 0; i < count; i++) {
      _buffer[_position++] = bytes[offset + i] & 0xFF;
      if (_position == 32) {
        _absorbBlock();
      }
    }
  }

  void _absorbBlock() {
    for (var word = 0; word < 8; word++) {
      state[word] ^= _readI32(_buffer, word * 4);
    }
    sxrPermute(state);
    _position = 0;
  }

  Uint8List finish() {
    _buffer[_position++] = 0x80;
    while (_position < 32) {
      _buffer[_position++] = 0;
    }
    for (var word = 0; word < 8; word++) {
      state[word] ^= _readI32(_buffer, word * 4);
    }
    sxrPermute(state);
    final out = Uint8List(32);
    for (var word = 0; word < 8; word++) {
      _writeI32(out, word * 4, state[word]);
    }
    return out;
  }
}

Uint8List _prf(List<int> data) {
  final sponge = SxrSponge()..absorb(data);
  return sponge.finish();
}

Uint8List _normalizeBase64(String payload) {
  final compact = payload.trim().replaceAll(RegExp(r'\s+'), '');
  if (!RegExp(r'^[A-Za-z0-9+/_-]*={0,2}$').hasMatch(compact) ||
      compact.length % 4 == 1) {
    throw const FormatException('Malformed base64 payload');
  }
  final standard = compact
      .replaceAll('-', '+')
      .replaceAll('_', '/')
      .replaceAll(RegExp(r'=+$'), '');
  final padding = '=' * ((4 - standard.length % 4) % 4);
  return Uint8List.fromList(utf8.encode('$standard$padding'));
}

Uint8List _decodeBase64(String payload) =>
    base64.decode(utf8.decode(_normalizeBase64(payload)));

Uint8List _keystreamBlock(
  List<int> encKey,
  List<int> counterWords,
  int counter,
) {
  final state = Int32List(16);
  for (var i = 0; i < 4; i++) {
    state[i] = _sxrConsts[i];
  }
  for (var i = 0; i < 8; i++) {
    state[4 + i] = _readI32(encKey, i * 4);
  }
  state[12] = counter;
  for (var i = 0; i < 3; i++) {
    state[13 + i] = counterWords[i];
  }

  final working = Int32List.fromList(state);
  sxrPermute(working);
  final block = Uint8List(64);
  for (var i = 0; i < 16; i++) {
    _writeI32(block, i * 4, (working[i] + state[i]) | 0);
  }
  return block;
}

/// Decrypts SportzX SXR v3/v4 payloads into a JSON value.
Object decodeSxr(String payload) {
  final raw = _decodeBase64(payload);
  if (raw.length < 45) throw const FormatException('Malformed payload data');
  final version = raw[0];
  if (version != 0x03 && version != 0x04) {
    throw FormatException('Invalid protocol version: $version');
  }

  final salt = raw.sublist(1, 17);
  final counterWords = <int>[
    _readI32(raw, 17),
    _readI32(raw, 21),
    _readI32(raw, 25),
  ];
  final ciphertext = raw.sublist(29, raw.length - 16);
  final tag = raw.sublist(raw.length - 16);

  final kdf = <int>[..._label, ..._certHash, ..._pepper, ...salt];
  final seed = _prf(kdf);
  final encKey = _prf(<int>[...seed, 1]);
  final macKey = _prf(<int>[...seed, 2]);

  final mac = SxrSponge()
    ..absorb(macKey)
    ..absorb(raw, 29, 0)
    ..absorb(ciphertext)
    ..absorb(macKey);
  final calculated = mac.finish().sublist(0, 16);
  for (var i = 0; i < 16; i++) {
    if (calculated[i] != tag[i]) {
      throw const FormatException('HMAC tag mismatch');
    }
  }

  final plaintext = Uint8List(ciphertext.length);
  var offset = 0;
  var counter = 0;
  while (offset < ciphertext.length) {
    final block = _keystreamBlock(encKey, counterWords, counter);
    final chunk = block.length < ciphertext.length - offset
        ? block.length
        : ciphertext.length - offset;
    for (var i = 0; i < chunk; i++) {
      plaintext[offset + i] = ciphertext[offset + i] ^ block[i];
    }
    offset += chunk;
    counter++;
  }

  final text = utf8
      .decode(plaintext, allowMalformed: true)
      .replaceAll(RegExp(r'[\x00-\x20]+$'), '');
  return jsonDecode(text);
}

/// Encoder used by the round-trip unit test (mirrors the JS `encodeV3`).
String encodeSxr(Object value, {int version = 0x03}) {
  final plaintext = Uint8List.fromList(utf8.encode(jsonEncode(value)));
  final salt = Uint8List.fromList(List<int>.filled(16, 0x5A));
  final counterWords = <int>[1, 2, 3];

  final header = Uint8List(29);
  header[0] = version;
  for (var i = 0; i < 16; i++) {
    header[1 + i] = salt[i];
  }
  _writeI32(header, 17, counterWords[0]);
  _writeI32(header, 21, counterWords[1]);
  _writeI32(header, 25, counterWords[2]);

  final seed = _prf(<int>[..._label, ..._certHash, ..._pepper, ...salt]);
  final encKey = _prf(<int>[...seed, 1]);
  final macKey = _prf(<int>[...seed, 2]);

  final ciphertext = Uint8List(plaintext.length);
  var offset = 0;
  var counter = 0;
  while (offset < plaintext.length) {
    final block = _keystreamBlock(encKey, counterWords, counter);
    final chunk = block.length < plaintext.length - offset
        ? block.length
        : plaintext.length - offset;
    for (var i = 0; i < chunk; i++) {
      ciphertext[offset + i] = plaintext[offset + i] ^ block[i];
    }
    offset += chunk;
    counter++;
  }

  final mac = SxrSponge()
    ..absorb(macKey)
    ..absorb(header)
    ..absorb(ciphertext)
    ..absorb(macKey);
  final tag = mac.finish().sublist(0, 16);
  return base64.encode(<int>[...header, ...ciphertext, ...tag]);
}
