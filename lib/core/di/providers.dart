import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../network/api_client.dart';
import '../network/stream_preflight.dart';

final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('Override sharedPreferencesProvider in main()');
});

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient());

final streamPreflightProvider = Provider<StreamPreflight>(
  (ref) => StreamPreflight(ref.read(apiClientProvider)),
);
