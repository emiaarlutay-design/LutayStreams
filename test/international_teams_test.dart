import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/data/international_teams.dart';

void main() {
  test('contains major football and cricket nations', () {
    final names = InternationalTeams.all().map((entry) => entry.$1).toList();
    expect(
      names,
      containsAll(<String>[
        'India',
        'Australia',
        'England',
        'Pakistan',
        'Brazil',
        'Argentina',
        'France',
        'Germany',
        'Egypt',
        'Nigeria',
      ]),
    );
  });

  test('flags use flagcdn and national teams have flags', () {
    expect(
      InternationalTeams.flagFor('India'),
      'https://flagcdn.com/w80/in.png',
    );
    expect(
      InternationalTeams.flagFor('Brazil'),
      'https://flagcdn.com/w80/br.png',
    );
    expect(
      InternationalTeams.flagFor('England'),
      'https://flagcdn.com/w80/gb-eng.png',
    );
    expect(InternationalTeams.flagFor('Manchester City'), isNull);
  });

  test('handles alternative country names', () {
    expect(
      InternationalTeams.flagFor('United States'),
      'https://flagcdn.com/w80/us.png',
    );
    expect(
      InternationalTeams.flagFor('Czech Republic'),
      'https://flagcdn.com/w80/cz.png',
    );
  });
}
