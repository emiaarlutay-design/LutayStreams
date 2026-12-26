import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/data/models/iptv_channel.dart';
import 'package:lutaystreams/data/models/sport_event.dart';
import 'package:lutaystreams/domain/services/channel_matcher_service.dart';

IptvChannel channel(String name, {String group = 'Sports'}) => IptvChannel(
  id: name,
  name: name,
  url: 'https://example.com/${name.hashCode}.m3u8',
  group: group,
);

void main() {
  final match = SportEvent(
    id: 'e1',
    title: 'India A vs United Arab Emirates',
    sport: 'Cricket',
    homeTeam: 'India A',
    awayTeam: 'United Arab Emirates',
    startTime: DateTime.now(),
    status: EventStatus.live,
  );

  test('generic sports channels do not match a single shared word', () {
    final results = ChannelMatcherService.match(match, [
      channel('ESPN 2 (United States) HD (720p)'),
      channel('ESPN (United States) (432p)'),
      channel('FIFA+ United States (720p)'),
      channel('Golf Channel (United States) (576p)'),
      channel('Pluto TV Snooker 900 (United States)'),
      channel(
        '[NBA] Indiana Pacers vs Oklahoma City Thunder | NBA League Pass 3',
      ),
    ]);
    expect(results, isEmpty);
  });

  test('a channel naming both teams is matched', () {
    final results = ChannelMatcherService.match(match, [
      channel('Star Sports India A vs United Arab Emirates'),
    ]);
    expect(results, hasLength(1));
    expect(results.first.channel.name, contains('India A'));
  });
}
