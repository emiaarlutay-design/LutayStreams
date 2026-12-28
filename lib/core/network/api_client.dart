import 'dart:convert';

import 'package:dio/dio.dart';

import '../constants/app_constants.dart';
import '../constants/source_endpoints.dart';

/// Result of a playback preflight GET. Kept small: only a body *snippet* is
/// retained so diagnostics never dump an entire playlist.
typedef UrlProbe = ({
  int status,
  String contentType,
  String body,
  String finalUrl,
  String cookies,
});

/// Thin, reusable HTTP layer. Every source goes through this so timeouts,
/// headers and cancellation behave identically across providers.
class ApiClient {
  ApiClient({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: AppConstants.httpTimeout,
              receiveTimeout: AppConstants.httpTimeout,
              sendTimeout: AppConstants.httpTimeout,
              responseType: ResponseType.json,
              followRedirects: true,
              maxRedirects: 5,
              headers: const <String, dynamic>{
                'Accept':
                    'application/json, application/x-mpegURL, text/plain, */*',
                'User-Agent': 'LutayStreams/${AppConstants.version} (Flutter)',
              },
            ),
          );

  final Dio _dio;

  Dio get dio => _dio;

  Future<String> getText(
    String url, {
    Map<String, String>? headers,
    CancelToken? cancelToken,
  }) async {
    Response<String> response;
    final options = Options(responseType: ResponseType.plain, headers: headers);
    try {
      response = await _getWithTimeoutRetry<String>(url, options, cancelToken);
    } on DioException catch (error) {
      // WRONG_VERSION_NUMBER means the host answered plain HTTP on :443.
      // Retry once over HTTP before declaring the catalogue dead.
      if (url.startsWith('https://') && _isTlsMismatch(error)) {
        response = await _getWithTimeoutRetry<String>(
          url.replaceFirst('https://', 'http://'),
          options,
          cancelToken,
        );
      } else {
        rethrow;
      }
    }
    return response.data ?? '';
  }

  static bool _isTlsMismatch(DioException error) {
    final text = error.error?.toString() ?? '';
    return text.contains('WRONG_VERSION_NUMBER') ||
        text.contains('HandshakeException') ||
        text.contains('SSL');
  }

  static bool _isTimeout(DioException error) {
    return error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout ||
        error.error.toString().contains('TimeoutException');
  }

  /// Some feeds sit behind CDNs that take longer than the default timeout to
  /// establish a connection on mobile networks. Retry a transport timeout
  /// once with a longer budget; never retry HTTP errors or cancellations.
  Future<Response<T>> _getWithTimeoutRetry<T>(
    String url,
    Options options,
    CancelToken? cancelToken,
  ) async {
    try {
      return await _dio.get<T>(url, options: options, cancelToken: cancelToken);
    } on DioException catch (error) {
      if (!_isTimeout(error) || (cancelToken?.isCancelled ?? false)) rethrow;
      final retry = Options(
        headers: options.headers,
        responseType: options.responseType,
        connectTimeout: AppConstants.retryHttpTimeout,
        receiveTimeout: AppConstants.retryHttpTimeout,
        sendTimeout: AppConstants.retryHttpTimeout,
        followRedirects: options.followRedirects,
        maxRedirects: options.maxRedirects,
        validateStatus: options.validateStatus,
      );
      return await _dio.get<T>(url, options: retry, cancelToken: cancelToken);
    }
  }

  Future<dynamic> getJson(
    String url, {
    Map<String, String>? headers,
    CancelToken? cancelToken,
    bool relayFallback = false,
  }) async {
    Future<dynamic> decode(Response<dynamic> response) async {
      final data = response.data;
      // Hosts like raw.githubusercontent.com serve .json files as
      // text/plain, so Dio hands back the raw String instead of decoding
      // it. Decode JSON-looking bodies here so getJsonList callers don't
      // silently see an empty catalogue.
      if (data is String) {
        final start = _jsonStart(data);
        if (start == 0) {
          try {
            return jsonDecode(data);
          } catch (_) {
            return data;
          }
        }
      }
      return data;
    }

    try {
      final response = await _getWithTimeoutRetry<dynamic>(
        url,
        Options(headers: headers),
        cancelToken,
      );
      return await decode(response);
    } on DioException catch (error) {
      // Some origins answer plain HTTP on :443 (WRONG_VERSION_NUMBER).
      // Match getText's downgrade retry before trying a relay or failing.
      if (url.startsWith('https://') && _isTlsMismatch(error)) {
        final downgraded = await _getWithTimeoutRetry<dynamic>(
          url.replaceFirst('https://', 'http://'),
          Options(headers: headers),
          cancelToken,
        );
        return await decode(downgraded);
      }
      if (!relayFallback) rethrow;
      // r.jina.ai can still read JSON from hosts with a broken TLS setup.
      final text = await _getWithTimeoutRetry<String>(
        SourceEndpoints.relayFor(url),
        Options(
          responseType: ResponseType.plain,
          headers: const <String, dynamic>{'Accept': 'text/plain'},
        ),
        cancelToken,
      );
      final start = _jsonStart(text.data ?? '');
      if (start < 0) rethrow;
      return jsonDecode((text.data as String).substring(start));
    }
  }

  static int _jsonStart(String text) {
    final object = text.indexOf('{');
    final array = text.indexOf('[');
    if (object < 0) return array;
    if (array < 0) return object;
    return object < array ? object : array;
  }

  /// Follows redirects via Dio and returns the final URL. ExoPlayer drops
  /// custom headers on cross-domain redirects, so the player should receive
  /// the final URL directly.
  Future<String> resolveUrl(String url, {Map<String, String>? headers}) async {
    final response = await _dio.get<dynamic>(
      url,
      options: Options(
        headers: headers,
        responseType: ResponseType.plain,
        followRedirects: true,
        maxRedirects: 5,
        validateStatus: (status) => status != null && status < 400,
      ),
    );
    final status = response.statusCode ?? 0;
    if (status >= 300 && status < 400) {
      final location = response.headers.value('location');
      if (location != null && location.isNotEmpty) {
        return resolveUrl(
          Uri.parse(url).resolve(location).toString(),
          headers: headers,
        );
      }
    }
    return response.realUri.toString();
  }

  /// Single GET that never throws on an HTTP error status. Used by playback
  /// preflight: we need the status, content type, a short body snippet and any
  /// session cookies. Redirects are followed manually so cookies set on an
  /// intermediate hop are not lost — Media3 has no cookie jar and would
  /// otherwise request segments without the session token.
  Future<UrlProbe> probeUrl(String url, {Map<String, String>? headers}) async {
    try {
      return await _probeUrl(url, headers: headers);
    } on DioException catch (error) {
      // Some misconfigured hosts answer plain HTTP on :443. Retry over HTTP
      // before declaring the stream dead.
      if (url.startsWith('https://') && _isTlsMismatch(error)) {
        return _probeUrl(
          url.replaceFirst('https://', 'http://'),
          headers: headers,
        );
      }
      rethrow;
    }
  }

  Future<UrlProbe> _probeUrl(String url, {Map<String, String>? headers}) async {
    var current = url;
    final cookies = <String, String>{};
    dynamic data;
    int status = 0;
    String contentType = '';

    for (var hop = 0; hop < 6; hop++) {
      final response = await _dio.get<dynamic>(
        current,
        options: Options(
          headers: headers,
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (value) => true,
        ),
      );
      status = response.statusCode ?? 0;
      contentType = response.headers.value('content-type') ?? '';
      data = response.data;
      for (final entry in response.headers.map.entries) {
        if (entry.key.toLowerCase() != 'set-cookie') continue;
        for (final raw in entry.value) {
          final pair = raw.split(';').first.trim();
          final index = pair.indexOf('=');
          if (index <= 0) continue;
          cookies[pair.substring(0, index).trim()] = pair
              .substring(index + 1)
              .trim();
        }
      }
      if (status >= 300 && status < 400) {
        final location = response.headers.value('location');
        if (location != null && location.isNotEmpty) {
          current = Uri.parse(current).resolve(location).toString();
          continue;
        }
      }
      break;
    }

    final text = data?.toString() ?? '';
    return (
      status: status,
      contentType: contentType,
      body: text.length > 1200 ? text.substring(0, 1200) : text,
      finalUrl: current,
      cookies: cookies.entries
          .map((entry) => '${entry.key}=${entry.value}')
          .join('; '),
    );
  }

  Future<List<int>> getBytes(
    String url, {
    Map<String, String>? headers,
    CancelToken? cancelToken,
  }) async {
    final response = await _dio.get<List<int>>(
      url,
      options: Options(responseType: ResponseType.bytes, headers: headers),
      cancelToken: cancelToken,
    );
    return response.data ?? const <int>[];
  }

  Future<dynamic> postJson(
    String url, {
    Object? body,
    Map<String, String>? headers,
    CancelToken? cancelToken,
  }) async {
    final response = await _dio.post<dynamic>(
      url,
      data: body,
      options: Options(headers: headers),
      cancelToken: cancelToken,
    );
    return response.data;
  }

  Future<List<dynamic>> getJsonList(
    String url, {
    Map<String, String>? headers,
    CancelToken? cancelToken,
  }) async {
    final data = await getJson(url, headers: headers, cancelToken: cancelToken);
    if (data is List) return data;
    if (data is Map && data['events'] is List) {
      return data['events'] as List<dynamic>;
    }
    return const <dynamic>[];
  }
}
