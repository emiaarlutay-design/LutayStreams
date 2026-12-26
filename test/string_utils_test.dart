import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/utils/string_utils.dart';

void main() {
  test('strips flags, sport emoji and channel markers', () {
    expect(StringUtils.cleanFeedText('NBA Basketball 🏀'), 'NBA Basketball');
    expect(
      StringUtils.cleanFeedText('Sabah FC vs FC Barcelona --- CH 2'),
      'Sabah FC vs FC Barcelona',
    );
    expect(StringUtils.cleanFeedText('Atlético Madrid'), 'Atlético Madrid');
  });

  test('rejects dates, venues and competition labels as teams', () {
    for (final value in <String>[
      '13 December 2026',
      '19 November – 13 December 2026',
      'Canada | Bologna, Italy | 24 November 2026',
      'NBA',
      'World Cup',
      'TBD',
      'null',
      '?',
    ]) {
      expect(StringUtils.isPlausibleTeam(value), isFalse, reason: value);
    }
    expect(StringUtils.isPlausibleTeam('Philadelphia 76ers'), isTrue);
    expect(StringUtils.isPlausibleTeam('Atlético Madrid'), isTrue);
  });

  test('recovers real teams from dirty schedule titles', () {
    expect(
      StringUtils.teamsFromTitle(
        'NBA : Philadelphia 76ers 🇺🇸 vs Miami Heat 🇺🇸',
      ),
      ('Philadelphia 76ers', 'Miami Heat'),
    );
    expect(
      StringUtils.teamsFromTitle(
        'England - Championship : Bolton Wanderers 🏴󠁧󠁢󠁥󠁮󠁧󠁿 vs '
        'West Bromwich Albion 🏴󠁧󠁢󠁥󠁮󠁧󠁿',
      ),
      ('Bolton Wanderers', 'West Bromwich Albion'),
    );
    expect(
      StringUtils.teamsFromTitle(
        'Davis Cup Finals – Quarter-Final: Czechia vs Canada | '
        'Bologna, Italy | 24 November 2026',
      ),
      ('Czechia', 'Canada'),
    );
    expect(
      StringUtils.teamsFromTitle(
        '🥊 Boxing WBA : Tyson Fury vs Anthony Joshua Fight live on '
        'Friday, December 11, 2026',
      ),
      ('Tyson Fury', 'Anthony Joshua'),
    );
    expect(StringUtils.teamsFromTitle('Miami Heat vs. Philadelphia 76ers'), (
      'Miami Heat',
      'Philadelphia 76ers',
    ));
    expect(
      StringUtils.teamsFromTitle(
        'FIFA U-17 World Cup | Qatar | 19 November – 13 December 2026',
      ),
      (null, null),
    );
  });
}
