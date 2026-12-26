import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/utils/stream_header_parser.dart';

void main() {
  test('supplies Referer and Origin when feed links omit them', () {
    final parsed = StreamHeaderParser.parse(
      'https://live.vivo551.com/live-hd-en-17-5184005.m3u8',
    );
    expect(parsed.headers['Referer'], 'https://live.vivo551.com/');
    expect(parsed.headers['Origin'], 'https://live.vivo551.com');
    expect(parsed.headers['User-Agent'], StreamHeaderParser.browserUa);
  });

  test('keeps explicit headers from the pipe suffix', () {
    final parsed = StreamHeaderParser.parse(
      'https://cdn.example.com/a.m3u8|Referer=https://site.example/&'
      'Origin=https://site.example&user-agent=CustomUA',
    );
    expect(parsed.headers['Referer'], 'https://site.example/');
    expect(parsed.headers['Origin'], 'https://site.example');
    expect(parsed.headers['User-Agent'], 'CustomUA');
  });
}
