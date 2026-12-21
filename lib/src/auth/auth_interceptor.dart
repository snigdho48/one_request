import 'package:dio/dio.dart';

typedef TokenReader = Future<String?> Function();
typedef TokenWriter = Future<void> Function(String access, String refresh);

/// Bearer auth + single-flight refresh on 401.
///
/// Attach via [OneRequest.setAuth]. Add only `one_request` to the app pubspec.
///
/// Works when callers accept every status (`validateStatus: (_) => true`) and
/// when 401 surfaces as [DioException]. Refresh uses the failed request origin
/// so a relative [refreshPath] is not sent against an unset Dio `baseUrl`.
class AuthInterceptor extends Interceptor {
  AuthInterceptor({
    required this.getAccessToken,
    this.getRefreshToken,
    this.saveTokens,
    this.refreshPath = '/auth/token/refresh/',
    this.skipPathContains = const ['/auth/token'],
    this.headerName = 'Authorization',
    this.headerPrefix = 'Bearer ',
    this.onRefreshFailed,
    required Dio client,
  }) : _client = client;

  static const _retryExtra = 'one_request_auth_retry';

  final TokenReader getAccessToken;
  final TokenReader? getRefreshToken;
  final TokenWriter? saveTokens;
  final String refreshPath;
  final List<String> skipPathContains;
  final String headerName;
  final String headerPrefix;
  final Future<void> Function()? onRefreshFailed;
  final Dio _client;

  Future<String?>? _refreshInFlight;

  bool _shouldSkip(String path) {
    return skipPathContains.any(path.contains);
  }

  @override
  void onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    try {
      final token = await getAccessToken();
      if (token != null && token.isNotEmpty) {
        options.headers[headerName] = '$headerPrefix$token';
      }
      handler.next(options);
    } catch (e, st) {
      handler.reject(
        DioException(requestOptions: options, error: e, stackTrace: st),
      );
    }
  }

  @override
  void onResponse(
    Response response,
    ResponseInterceptorHandler handler,
  ) async {
    if (response.statusCode != 401) {
      handler.next(response);
      return;
    }

    final retry = await _retryAfterRefresh(response.requestOptions);
    if (retry != null) {
      handler.resolve(retry);
      return;
    }
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    final response = err.response;
    if (response?.statusCode != 401) {
      handler.next(err);
      return;
    }

    final retry = await _retryAfterRefresh(err.requestOptions);
    if (retry != null) {
      handler.resolve(retry);
      return;
    }
    handler.next(err);
  }

  Future<Response<dynamic>?> _retryAfterRefresh(RequestOptions options) async {
    final alreadyRetried = options.extra[_retryExtra] == true;
    final path = options.uri.path.isNotEmpty ? options.uri.path : options.path;
    if (alreadyRetried || _shouldSkip(path) || _shouldSkip(options.path)) {
      return null;
    }

    try {
      final access = await _refreshAccessTokenOnce(options);
      if (access == null || access.isEmpty) {
        return null;
      }

      options.headers[headerName] = '$headerPrefix$access';
      options.extra[_retryExtra] = true;
      return await _client.fetch<dynamic>(options);
    } catch (_) {
      return null;
    }
  }

  Future<String?> _refreshAccessTokenOnce(RequestOptions failed) {
    return _refreshInFlight ??= () async {
      try {
        final refresh = await getRefreshToken?.call();
        if (refresh == null || refresh.isEmpty) {
          await onRefreshFailed?.call();
          return null;
        }

        final refreshClient = Dio(
          BaseOptions(
            connectTimeout: _client.options.connectTimeout,
            sendTimeout: _client.options.sendTimeout,
            receiveTimeout: _client.options.receiveTimeout,
            validateStatus: (status) => true,
          ),
        )..httpClientAdapter = _client.httpClientAdapter;

        final res = await refreshClient.post<dynamic>(
          _resolveRefreshUrl(failed),
          data: {'refresh': refresh},
        );
        if (res.statusCode == null ||
            res.statusCode! < 200 ||
            res.statusCode! >= 300) {
          await onRefreshFailed?.call();
          return null;
        }
        final data = res.data is Map
            ? Map<String, dynamic>.from(res.data as Map)
            : <String, dynamic>{};
        final nested = data['data'] is Map
            ? Map<String, dynamic>.from(data['data'] as Map)
            : data;
        final access =
            nested['access']?.toString() ?? data['access']?.toString() ?? '';
        if (access.isEmpty) {
          await onRefreshFailed?.call();
          return null;
        }
        final newRefresh = nested['refresh']?.toString() ??
            data['refresh']?.toString() ??
            refresh;
        await saveTokens?.call(access, newRefresh);
        return access;
      } catch (_) {
        await onRefreshFailed?.call();
        return null;
      } finally {
        _refreshInFlight = null;
      }
    }();
  }

  String _resolveRefreshUrl(RequestOptions failed) {
    final path = refreshPath.trim();
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return path;
    }
    final uri = failed.uri;
    if (uri.hasScheme && uri.host.isNotEmpty) {
      final normalized = path.startsWith('/') ? path : '/$path';
      return uri.resolve(normalized).toString();
    }
    return path;
  }
}
