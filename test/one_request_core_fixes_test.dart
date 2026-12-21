import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_request/one_request.dart';

/// Scriptable Dio adapter for VM and Chrome tests.
class ScriptedAdapter implements HttpClientAdapter {
  ScriptedAdapter(this._onFetch);

  final Future<ResponseBody> Function(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) _onFetch;

  final List<RequestOptions> requests = <RequestOptions>[];
  int cancelCount = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    cancelFuture?.then((_) {
      cancelCount++;
    });
    return _onFetch(options, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody jsonBody(int status, Object body,
    {Map<String, List<String>>? headers}) {
  return ResponseBody.fromString(
    body is String ? body : jsonEncode(body),
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...?headers,
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HttpClientAdapter previousAdapter;
  late DebugPrintCallback originalDebugPrint;

  setUp(() {
    originalDebugPrint = debugPrint;
    previousAdapter = OneRequest.client.httpClientAdapter;
    OneRequest.resetConfig();
    OneRequest.resetErrorHandler();
    OneRequest.clearAuth();
    OneRequest.clearCache();
    LoadingStuff.resetCustomBuilders();
    OneRequest.configure(
      enableLoader: false,
      enableErrorOverlay: false,
      enableSuccessOverlay: false,
    );
  });

  tearDown(() {
    OneRequest.client.httpClientAdapter = previousAdapter;
    OneRequest.resetConfig();
    OneRequest.clearAuth();
    OneRequest.clearCache();
    debugPrint = originalDebugPrint;
    EasyLoading.dismiss();
  });

  group('JWT 401 refresh', () {
    test('refreshes on 401 and retries the original request once', () async {
      var access = 'old-access';
      var refreshCalls = 0;
      final adapter = ScriptedAdapter((options, _, __) async {
        final path = options.uri.path;
        if (path.endsWith('/auth/token/refresh/')) {
          refreshCalls++;
          return jsonBody(200, {
            'access': 'new-access',
            'refresh': 'new-refresh',
          });
        }
        final auth = options.headers['Authorization']?.toString() ??
            options.headers['authorization']?.toString();
        if (auth == 'Bearer new-access') {
          return jsonBody(200, {'ok': true});
        }
        return jsonBody(401, {'detail': 'expired'});
      });
      OneRequest.client.httpClientAdapter = adapter;
      OneRequest.configure(baseUrl: 'https://api.example.test');
      OneRequest.setAuth(
        getAccessToken: () async => access,
        getRefreshToken: () async => 'refresh-token',
        saveTokens: (nextAccess, nextRefresh) async {
          access = nextAccess;
        },
      );

      final result = await OneRequest().send<Map<String, dynamic>>(
        url: '/users/me',
        method: RequestType.GET,
        loader: false,
        resultOverlay: false,
      );

      expect(result.isRight, isTrue, reason: result.leftOrNull());
      expect(result.getOrNull()?['ok'], true);
      expect(refreshCalls, 1);
      expect(access, 'new-access');
      expect(
        adapter.requests.where((r) => r.uri.path.endsWith('/users/me')).length,
        2,
      );
      expect(
        adapter.requests.any(
          (r) =>
              r.uri.toString() ==
              'https://api.example.test/auth/token/refresh/',
        ),
        isTrue,
      );
    });

    test('single-flight refresh is shared across concurrent 401s', () async {
      var access = 'old-access';
      var refreshCalls = 0;
      final refreshStarted = Completer<void>();
      final adapter = ScriptedAdapter((options, _, __) async {
        final path = options.uri.path;
        if (path.endsWith('/auth/token/refresh/')) {
          refreshCalls++;
          if (!refreshStarted.isCompleted) refreshStarted.complete();
          await Future<void>.delayed(const Duration(milliseconds: 80));
          return jsonBody(200, {'access': 'new-access', 'refresh': 'r2'});
        }
        final auth = options.headers['Authorization']?.toString();
        if (auth == 'Bearer new-access') {
          return jsonBody(200, {'path': path});
        }
        return jsonBody(401, {'detail': 'expired'});
      });
      OneRequest.client.httpClientAdapter = adapter;
      OneRequest.configure(baseUrl: 'https://api.example.test');
      OneRequest.setAuth(
        getAccessToken: () async => access,
        getRefreshToken: () async => 'refresh-token',
        saveTokens: (nextAccess, _) async {
          access = nextAccess;
        },
      );

      final results = await Future.wait([
        OneRequest().send<Map<String, dynamic>>(
          url: '/a',
          method: RequestType.GET,
          loader: false,
          resultOverlay: false,
        ),
        OneRequest().send<Map<String, dynamic>>(
          url: '/b',
          method: RequestType.GET,
          loader: false,
          resultOverlay: false,
        ),
      ]);

      expect(results.every((r) => r.isRight), isTrue);
      expect(refreshCalls, 1);
    });
  });

  group('timeouts', () {
    test('timeout returns a clear timeout message', () async {
      OneRequest.client.httpClientAdapter = ScriptedAdapter(
        (options, _, cancelFuture) async {
          await Future.any<void>([
            Future<void>.delayed(const Duration(seconds: 3)),
            if (cancelFuture != null) cancelFuture,
          ]);
          return jsonBody(200, {'ok': true});
        },
      );

      final result = await OneRequest().send<Map<String, dynamic>>(
        url: 'https://example.test/slow',
        method: RequestType.GET,
        timeout: 1,
        loader: false,
        resultOverlay: false,
      );

      expect(result.isLeft, isTrue);
      expect(result.leftOrNull()!.toLowerCase(), contains('timeout'));
      expect(result.leftOrNull(), isNot(contains('Unknown error occured')));
    });

    test('timeout cancels the in-flight adapter request', () async {
      final adapter = ScriptedAdapter((options, _, cancelFuture) async {
        await Future.any<void>([
          Future<void>.delayed(const Duration(seconds: 3)),
          if (cancelFuture != null) cancelFuture,
        ]);
        return jsonBody(200, {'ok': true});
      });
      OneRequest.client.httpClientAdapter = adapter;

      await OneRequest().send<Map<String, dynamic>>(
        url: 'https://example.test/slow',
        method: RequestType.GET,
        timeout: 1,
        loader: false,
        resultOverlay: false,
      );

      await Future<void>.delayed(Duration.zero);
      expect(adapter.cancelCount, greaterThan(0));
    });

    test('ApiNotRespondingException maps to a timeout string', () {
      expect(
        CustomExceptionHandlers(
          error: ApiNotRespondingException('Request timeout', '/x'),
        ).getExceptionString().toLowerCase(),
        contains('timeout'),
      );
    });
  });

  group('redirects', () {
    test('default maxRedirects follows a 302 to the Location URL', () async {
      final adapter = ScriptedAdapter((options, _, __) async {
        if (options.uri.path == '/start') {
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': ['https://example.test/final'],
            },
          );
        }
        return jsonBody(200, {'landed': true});
      });
      OneRequest.client.httpClientAdapter = adapter;

      final result = await OneRequest().send<Map<String, dynamic>>(
        url: 'https://example.test/start',
        method: RequestType.GET,
        loader: false,
        resultOverlay: false,
      );

      expect(result.isRight, isTrue, reason: result.leftOrNull());
      expect(result.getOrNull()?['landed'], true);
    });

    test('maxRedirects 0 does not follow redirects', () async {
      OneRequest.client.httpClientAdapter = ScriptedAdapter(
        (options, _, __) async {
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': ['https://example.test/final'],
            },
          );
        },
      );

      final result = await OneRequest().send<Map<String, dynamic>>(
        url: 'https://example.test/start',
        method: RequestType.GET,
        maxRedirects: 0,
        loader: false,
        resultOverlay: false,
      );

      expect(result.isLeft, isTrue);
    });
  });

  group('request() error metadata', () {
    test('preserves statusCode, url, code, and data', () async {
      OneRequest.client.httpClientAdapter = ScriptedAdapter(
        (options, _, __) async {
          return jsonBody(400, {
            'error':
                'below pack size for this long payload that should still parse',
            'code': 'below_pack_size',
            'data': {'pack_size': 6, 'sku': 'ABC'},
          });
        },
      );

      try {
        await OneRequest().request<Map<String, dynamic>>(
          url: 'https://example.test/cart/add',
          method: RequestType.POST,
          body: {'qty': 1},
          loader: false,
          resultOverlay: false,
        );
        fail('expected RequestException');
      } on RequestException catch (e) {
        expect(e.statusCode, 400);
        expect(e.url, 'https://example.test/cart/add');
        expect(e.code, 'below_pack_size');
        expect(e.data?['pack_size'], 6);
        expect(e.message, contains('below pack'));
      }
    });
  });

  group('batch()', () {
    test('uses configure defaults instead of hardcoded timeout/cache',
        () async {
      var hits = 0;
      OneRequest.client.httpClientAdapter = ScriptedAdapter(
        (options, _, __) async {
          hits++;
          return jsonBody(200, {
            'data': {'n': hits},
          });
        },
      );
      OneRequest.configure(defaultUseCache: true);

      final first = await OneRequest.batch<Map<String, dynamic>>([
        {
          'url': 'https://example.test/cached',
          'method': RequestType.GET,
          'loader': false,
          'resultOverlay': false,
          'innerData': true,
        },
      ]);
      final second = await OneRequest.batch<Map<String, dynamic>>([
        {
          'url': 'https://example.test/cached',
          'method': RequestType.GET,
          'loader': false,
          'resultOverlay': false,
          'innerData': true,
        },
      ]);

      expect(first.single.getOrNull()?['n'], 1);
      expect(second.single.getOrNull()?['n'], 1);
      expect(hits, 1);
    });

    test('retries transient failures with backoff', () async {
      var hits = 0;
      OneRequest.client.httpClientAdapter = ScriptedAdapter(
        (options, _, cancelFuture) async {
          hits++;
          if (hits < 3) {
            await Future.any<void>([
              Future<void>.delayed(const Duration(seconds: 3)),
              if (cancelFuture != null) cancelFuture,
            ]);
          }
          return jsonBody(200, {'ok': true, 'hits': hits});
        },
      );

      final started = DateTime.now();
      final results = await OneRequest.batch<Map<String, dynamic>>(
        [
          {
            'url': 'https://example.test/flaky',
            'method': RequestType.GET,
            'timeout': 1,
            'loader': false,
            'resultOverlay': false,
          },
        ],
        maxRetries: 2,
        retryDelay: const Duration(milliseconds: 20),
        exponentialBackoff: true,
      );

      expect(results.single.isRight, isTrue,
          reason: results.single.leftOrNull());
      expect(hits, 3);
      expect(
        DateTime.now().difference(started).inMilliseconds,
        greaterThanOrEqualTo(20),
      );
    });
  });

  group('retries', () {
    test('retries connection errors and honors retryDelay', () async {
      var hits = 0;
      OneRequest.client.httpClientAdapter = ScriptedAdapter(
        (options, _, __) async {
          hits++;
          if (hits < 3) {
            throw DioException(
              requestOptions: options,
              type: DioExceptionType.connectionError,
              message: 'connection failed',
            );
          }
          return jsonBody(200, {'ok': true});
        },
      );

      final started = DateTime.now();
      final result = await OneRequest().send<Map<String, dynamic>>(
        url: 'https://example.test/retry',
        method: RequestType.GET,
        maxRetries: 2,
        retryDelay: const Duration(milliseconds: 40),
        loader: false,
        resultOverlay: false,
      );

      expect(result.isRight, isTrue, reason: result.leftOrNull());
      expect(hits, 3);
      expect(
        DateTime.now().difference(started).inMilliseconds,
        greaterThanOrEqualTo(80),
      );
    });

    test('retries outer timeouts', () async {
      var hits = 0;
      OneRequest.client.httpClientAdapter = ScriptedAdapter(
        (options, _, cancelFuture) async {
          hits++;
          if (hits == 1) {
            await Future.any<void>([
              Future<void>.delayed(const Duration(seconds: 3)),
              if (cancelFuture != null) cancelFuture,
            ]);
          }
          return jsonBody(200, {'ok': true});
        },
      );

      final result = await OneRequest().send<Map<String, dynamic>>(
        url: 'https://example.test/timeout-retry',
        method: RequestType.GET,
        timeout: 1,
        maxRetries: 1,
        retryDelay: const Duration(milliseconds: 10),
        loader: false,
        resultOverlay: false,
      );

      expect(result.isRight, isTrue, reason: result.leftOrNull());
      expect(hits, 2);
    });
  });

  group('interceptors and cache', () {
    test('per-call interceptors do not leak into concurrent requests',
        () async {
      final seen = <String, List<String>>{};
      OneRequest.client.httpClientAdapter = ScriptedAdapter(
        (options, _, __) async {
          await Future<void>.delayed(const Duration(milliseconds: 40));
          seen[options.uri.path] =
              options.headers.keys.map((k) => k.toString()).toList();
          return jsonBody(200, {'path': options.uri.path});
        },
      );

      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) {
          options.headers['X-Only-A'] = '1';
          handler.next(options);
        },
      );

      await Future.wait([
        OneRequest().send<Map<String, dynamic>>(
          url: 'https://example.test/a',
          method: RequestType.GET,
          interceptors: [interceptor],
          loader: false,
          resultOverlay: false,
        ),
        OneRequest().send<Map<String, dynamic>>(
          url: 'https://example.test/b',
          method: RequestType.GET,
          loader: false,
          resultOverlay: false,
        ),
      ]);

      expect(seen['/a'], contains('X-Only-A'));
      expect(seen['/b'], isNot(contains('X-Only-A')));
    });

    test('GET cache is isolated by Authorization and returns copies', () async {
      var hits = 0;
      OneRequest.client.httpClientAdapter = ScriptedAdapter(
        (options, _, __) async {
          hits++;
          final auth = options.headers['Authorization']?.toString() ??
              options.headers['authorization']?.toString() ??
              '';
          return jsonBody(200, {'user': auth, 'n': hits});
        },
      );

      final first = await OneRequest().send<Map<String, dynamic>>(
        url: 'https://example.test/me',
        method: RequestType.GET,
        header: {'Authorization': 'Bearer user-a'},
        useCache: true,
        loader: false,
        resultOverlay: false,
      );
      first.getOrNull()!['user'] = 'mutated';

      final cachedSameUser = await OneRequest().send<Map<String, dynamic>>(
        url: 'https://example.test/me',
        method: RequestType.GET,
        header: {'Authorization': 'Bearer user-a'},
        useCache: true,
        loader: false,
        resultOverlay: false,
      );
      final otherUser = await OneRequest().send<Map<String, dynamic>>(
        url: 'https://example.test/me',
        method: RequestType.GET,
        header: {'Authorization': 'Bearer user-b'},
        useCache: true,
        loader: false,
        resultOverlay: false,
      );

      expect(cachedSameUser.getOrNull()?['user'], 'Bearer user-a');
      expect(otherUser.getOrNull()?['user'], 'Bearer user-b');
      expect(hits, 2);
    });
  });

  group('headers, logging, loading', () {
    test('formData does not force Content-Type application/json', () async {
      RequestOptions? captured;
      OneRequest.client.httpClientAdapter = ScriptedAdapter(
        (options, _, __) async {
          captured = options;
          return jsonBody(200, {'ok': true});
        },
      );

      await OneRequest().send<Map<String, dynamic>>(
        url: 'https://example.test/upload',
        method: RequestType.POST,
        formData: true,
        body: {'name': 'rafi'},
        loader: false,
        resultOverlay: false,
      );

      final contentType = captured?.contentType ??
          captured?.headers['Content-Type']?.toString() ??
          captured?.headers['content-type']?.toString() ??
          '';
      expect(contentType.toLowerCase(), isNot(contains('application/json')));
    });

    test('log masking is case-insensitive and covers custom auth header',
        () async {
      final logs = <String>[];
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) logs.add(message);
      };
      OneRequest.configure(enableResponseLogger: true);
      OneRequest.setAuth(
        getAccessToken: () async => 'super-secret-token-value',
        headerName: 'X-Access-Token',
        headerPrefix: '',
      );
      OneRequest.client.httpClientAdapter = ScriptedAdapter(
        (options, _, __) async => jsonBody(200, {'ok': true}),
      );

      await OneRequest().send<Map<String, dynamic>>(
        url: 'https://example.test/log',
        method: RequestType.GET,
        header: {
          'authorization': 'Bearer another-secret-token-value',
        },
        loader: false,
        resultOverlay: false,
      );

      final joined = logs.join('\n');
      expect(joined, isNot(contains('super-secret-token-value')));
      expect(joined, isNot(contains('another-secret-token-value')));
    });

    test('loadingconfig accepts EdgeInsetsDirectional padding', () {
      expect(
        () => OneRequest.loadingconfig(
          contentPadding: const EdgeInsetsDirectional.only(start: 12, end: 8),
        ),
        returnsNormally,
      );
    });

    testWidgets('wrap() binds a host context for custom loading builders',
        (tester) async {
      BuildContext? seen;
      LoadingStuff.setCustomBuilders(
        loadingBuilder: (context, status) {
          seen = context;
          return const SizedBox.shrink();
        },
      );
      await tester.pumpWidget(MaterialApp(
        builder: OneRequest.wrap(),
        home: Builder(
          builder: (context) {
            LoadingStuff.customLoadingBuilder?.call(context, 'wait');
            return const SizedBox.shrink();
          },
        ),
      ));
      expect(seen, isNotNull);
    });
  });
}
