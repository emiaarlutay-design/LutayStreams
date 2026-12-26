import '../core/utils/string_utils.dart';

/// A curated catalog of national teams with their flag images.
///
/// Used by the favourite-team picker's "International" step. National teams
/// are clubs' counterparts: India, Brazil, England, etc. — not domestic sides
/// that merely played a national team in a friendly.
abstract final class InternationalTeams {
  static const String label = 'International';

  static const Map<String, String> _aliases = <String, String>{
    'united states': 'usa',
    'usa': 'usa',
    'united states of america': 'usa',
    'south korea': 'south korea',
    'korea republic': 'south korea',
    'korea': 'south korea',
    'north korea': 'north korea',
    'russia': 'russia',
    'czech republic': 'czechia',
    'united arab emirates': 'uae',
    'ivory coast': 'ivory coast',
    'cote divoire': 'ivory coast',
    'dr congo': 'dr congo',
    'democratic republic of the congo': 'dr congo',
    'congо': 'congo',
    'west indies': 'west indies',
    'great britain': 'great britain',
    'uk': 'england',
    'england': 'england',
    'scotland': 'scotland',
    'wales': 'wales',
    'northern ireland': 'northern ireland',
    'republic of ireland': 'ireland',
    'ireland': 'ireland',
    'new zealand': 'new zealand',
    'south africa': 'south africa',
    'saudi arabia': 'saudi arabia',
    'united states u20': 'usa',
  };

  /// name → flagcdn code. Flags work for soccer, cricket, rugby, basketball
  /// and any other sport with national sides.
  static const Map<String, String> countries = <String, String>{
    // Cricket nations
    'India': 'in',
    'Australia': 'au',
    'England': 'gb-eng',
    'Pakistan': 'pk',
    'Bangladesh': 'bd',
    'Sri Lanka': 'lk',
    'New Zealand': 'nz',
    'South Africa': 'za',
    'Afghanistan': 'af',
    'Ireland': 'ie',
    'Zimbabwe': 'zw',
    'Nepal': 'np',
    'Netherlands': 'nl',
    'Scotland': 'gb-sct',
    'UAE': 'ae',
    'Oman': 'om',
    'Qatar': 'qa',
    'Kuwait': 'kw',
    'Canada': 'ca',
    'USA': 'us',
    'West Indies': '',
    'Thailand': 'th',
    'Malaysia': 'my',
    'Singapore': 'sg',
    'Hong Kong': 'hk',
    'Italy': 'it',
    // Football nations
    'Argentina': 'ar',
    'Brazil': 'br',
    'France': 'fr',
    'Germany': 'de',
    'Spain': 'es',
    'Portugal': 'pt',
    'Belgium': 'be',
    'Croatia': 'hr',
    'Serbia': 'rs',
    'Switzerland': 'ch',
    'Austria': 'at',
    'Denmark': 'dk',
    'Sweden': 'se',
    'Norway': 'no',
    'Finland': 'fi',
    'Poland': 'pl',
    'Ukraine': 'ua',
    'Russia': 'ru',
    'Czechia': 'cz',
    'Greece': 'gr',
    'Hungary': 'hu',
    'Romania': 'ro',
    'Slovakia': 'sk',
    'Slovenia': 'si',
    'Bulgaria': 'bg',
    'Albania': 'al',
    'North Macedonia': 'mk',
    'Bosnia and Herzegovina': 'ba',
    'Montenegro': 'me',
    'Kosovo': 'xk',
    'Georgia': 'ge',
    'Armenia': 'am',
    'Azerbaijan': 'az',
    'Belarus': 'by',
    'Lithuania': 'lt',
    'Latvia': 'lv',
    'Estonia': 'ee',
    'Iceland': 'is',
    'Malta': 'mt',
    'Luxembourg': 'lu',
    'Wales': 'gb-wls',
    'Northern Ireland': 'gb-nir',
    'Turkey': 'tr',
    'Egypt': 'eg',
    'Nigeria': 'ng',
    'Senegal': 'sn',
    'Morocco': 'ma',
    'Ghana': 'gh',
    'Cameroon': 'cm',
    'Tunisia': 'tn',
    'Algeria': 'dz',
    'Kenya': 'ke',
    'Ethiopia': 'et',
    'Tanzania': 'tz',
    'Uganda': 'ug',
    'Zambia': 'zm',
    'Namibia': 'na',
    'Botswana': 'bw',
    'Ivory Coast': 'ci',
    'Mali': 'ml',
    'Burkina Faso': 'bf',
    'Guinea': 'gn',
    'Sierra Leone': 'sl',
    'Liberia': 'lr',
    'Gambia': 'gm',
    'Gabon': 'ga',
    'Congo': 'cg',
    'DR Congo': 'cd',
    'Angola': 'ao',
    'Mozambique': 'mz',
    'Rwanda': 'rw',
    'Sudan': 'sd',
    'Libya': 'ly',
    'Somalia': 'so',
    // The Americas
    'Uruguay': 'uy',
    'Colombia': 'co',
    'Chile': 'cl',
    'Peru': 'pe',
    'Ecuador': 'ec',
    'Bolivia': 'bo',
    'Paraguay': 'py',
    'Venezuela': 've',
    'Mexico': 'mx',
    'Costa Rica': 'cr',
    'Panama': 'pa',
    'Jamaica': 'jm',
    'Honduras': 'hn',
    'Guatemala': 'gt',
    'El Salvador': 'sv',
    'Nicaragua': 'ni',
    'Cuba': 'cu',
    'Dominican Republic': 'do',
    'Haiti': 'ht',
    'Trinidad and Tobago': 'tt',
    'Guyana': 'gy',
    'Suriname': 'sr',
    // Asia & Oceania
    'Japan': 'jp',
    'South Korea': 'kr',
    'North Korea': 'kp',
    'China': 'cn',
    'Chinese Taipei': 'tw',
    'Indonesia': 'id',
    'Philippines': 'ph',
    'Vietnam': 'vn',
    'Iran': 'ir',
    'Iraq': 'iq',
    'Jordan': 'jo',
    'Syria': 'sy',
    'Lebanon': 'lb',
    'Uzbekistan': 'uz',
    'Kazakhstan': 'kz',
    'Saudi Arabia': 'sa',
    'Bahrain': 'bh',
    'Yemen': 'ye',
    'Myanmar': 'mm',
    'Cambodia': 'kh',
    'Laos': 'la',
    'Mongolia': 'mn',
    'Maldives': 'mv',
    'Bhutan': 'bt',
    'Palestine': 'ps',
    'Israel': 'il',
    'Cyprus': 'cy',
    'Fiji': 'fj',
    'Papua New Guinea': 'pg',
    'Samoa': 'ws',
    'Tonga': 'to',
    'Solomon Islands': 'sb',
  };

  /// All national teams, sorted, with flag URLs.
  static List<(String name, String? flag)> all() {
    final names = countries.keys.toList()..sort();
    return [for (final name in names) (name, _flagUrl(countries[name] ?? ''))];
  }

  static String? flagFor(String? raw) {
    if (raw == null) return null;
    final key = StringUtils.normalize(raw).replaceAll(RegExp(r'\s+'), ' ');
    final canonical = _aliases[key] ?? key;
    for (final entry in countries.entries) {
      if (StringUtils.normalize(entry.key) == canonical) {
        return _flagUrl(entry.value);
      }
    }
    return null;
  }

  static String? _flagUrl(String code) {
    if (code.isEmpty) return null;
    return 'https://flagcdn.com/w80/$code.png';
  }
}
