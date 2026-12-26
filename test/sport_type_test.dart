import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/data/models/sport_event.dart';

void main() {
  test('NFL is American football, not soccer', () {
    expect(SportTypeX.parse('American Football'), SportType.americanFootball);
    expect(SportTypeX.parse('NFL'), SportType.americanFootball);
    expect(
      SportTypeX.parse('Cleveland Browns vs Las Vegas Raiders | NFL'),
      SportType.americanFootball,
    );
  });

  test('soccer competitions stay in the football bucket', () {
    expect(SportTypeX.parse('Soccer'), SportType.football);
    expect(SportTypeX.parse('Premier League | Football'), SportType.football);
    expect(
      SportTypeX.parse('UEFA Champions League | Soccer'),
      SportType.football,
    );
  });
}
