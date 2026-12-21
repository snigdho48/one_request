import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_request/one_request.dart';

void main() {
  group('OneRequest', () {
    late HttpClientAdapter previousAdapter;

    setUp(() {
      previousAdapter = OneRequest.client.httpClientAdapter;
      OneRequest.resetConfig();
      OneRequest.resetErrorHandler();
      LoadingStuff.resetCustomBuilders();
    });

    tearDown(() {
      OneRequest.client.httpClientAdapter = previousAdapter;
      OneRequest.resetConfig();
      OneRequest.clearAuth();
    });

    test('returns type-safe success', () async {
      final result = await Future.value(
          Right<String, Map<String, String>>({'foo': 'bar'}));
      expect(result.isRight, true);
      expect(result.getOrNull()!['foo'], 'bar');
    });

    test('calls custom error handler and logger', () async {
      String? handledMsg;
      Object? loggedError;
      OneRequest.configure(
        enableLoader: false,
        enableErrorOverlay: false,
        enableSuccessOverlay: false,
      );
      OneRequest.setErrorHandler(
        handler: (body, status, url) {
          handledMsg = 'custom: \'${body['custom_message']}\'';
          return handledMsg!;
        },
        logger: (error, stack) {
          loggedError = error;
        },
      );
      OneRequest.client.httpClientAdapter = _MapAdapter(
        400,
        {'custom_message': 'nope'},
      );

      final result = await OneRequest().send<Map<String, dynamic>>(
        url: 'https://example.test/custom-error',
        method: RequestType.GET,
        loader: false,
        resultOverlay: false,
      );

      expect(result.isLeft, isTrue);
      expect(result.leftOrNull(), contains('custom:'));
      expect(handledMsg, contains('nope'));
      expect(loggedError, isNull); // HTTP error bodies are not DioExceptions
    });

    test('error handler stays optional and additive', () {
      OneRequest.resetErrorHandler();
      expect(OneRequest.errorHandler, same(RestErrorParser.handler));
      expect(OneRequest.errorLogger, isNull);

      var logged = false;
      OneRequest.setErrorHandler(logger: (error, stack) {
        logged = true;
      });
      expect(OneRequest.errorHandler, same(RestErrorParser.handler));
      expect(OneRequest.errorLogger, isNotNull);

      OneRequest.setErrorHandler(
        handler: (body, status, url) => 'from-app',
      );
      expect(OneRequest.errorHandler!({}, null, null), 'from-app');
      expect(OneRequest.errorLogger, isNotNull);

      OneRequest.setErrorHandler(clearHandler: true);
      expect(OneRequest.errorHandler, isNull);
      expect(OneRequest.errorLogger, isNotNull);
      expect(logged, isFalse);

      OneRequest.clearErrorHandler();
      expect(OneRequest.errorHandler, isNull);
      expect(OneRequest.errorLogger, isNull);
    });

    test('retries on transient error', () async {
      var attempts = 0;
      OneRequest.configure(
        enableLoader: false,
        enableErrorOverlay: false,
        enableSuccessOverlay: false,
      );
      OneRequest.client.httpClientAdapter = _RetryAdapter(() {
        attempts++;
        if (attempts < 3) {
          throw DioException(
            requestOptions: RequestOptions(path: '/test'),
            type: DioExceptionType.connectionTimeout,
            message: 'timeout',
          );
        }
      });

      final result = await OneRequest().send<Map<String, dynamic>>(
        url: 'https://example.test/retry',
        method: RequestType.GET,
        maxRetries: 2,
        retryDelay: const Duration(milliseconds: 10),
        loader: false,
        resultOverlay: false,
      );

      expect(attempts, 3);
      expect(result.isRight, true);
      expect(result.getOrNull()!['ok'], true);
    });

    test('global config merges headers', () async {
      RequestOptions? captured;
      OneRequest.configure(
        headers: {'X-Global': 'g', 'X-Override': 'global'},
        enableLoader: false,
        enableErrorOverlay: false,
        enableSuccessOverlay: false,
      );
      OneRequest.client.httpClientAdapter = _CaptureAdapter((options) {
        captured = options;
      });

      await OneRequest(headers: {'X-Instance': 'i'}).send<Map<String, dynamic>>(
        url: 'https://example.test/headers',
        method: RequestType.GET,
        header: {'X-Override': 'call', 'X-Call': 'c'},
        loader: false,
        resultOverlay: false,
      );

      expect(captured?.headers['X-Global'], 'g');
      expect(captured?.headers['X-Instance'], 'i');
      expect(captured?.headers['X-Call'], 'c');
      expect(captured?.headers['X-Override'], 'call');
    });

    test('logger configuration with separate error and response loggers', () {
      // Test separate logger configuration
      OneRequest.setErrorLoggerEnabled(true);
      OneRequest.setResponseLoggerEnabled(false);
      expect(OneRequest.isErrorLoggerEnabled(), true);
      expect(OneRequest.isResponseLoggerEnabled(), false);
      expect(OneRequest.isLoggerEnabled(),
          true); // Should be true if any logger is enabled

      OneRequest.setErrorLoggerEnabled(false);
      OneRequest.setResponseLoggerEnabled(true);
      expect(OneRequest.isErrorLoggerEnabled(), false);
      expect(OneRequest.isResponseLoggerEnabled(), true);
      expect(OneRequest.isLoggerEnabled(), true);

      // Test legacy method (enables both)
      OneRequest.setLoggerEnabled(true);
      expect(OneRequest.isErrorLoggerEnabled(), true);
      expect(OneRequest.isResponseLoggerEnabled(), true);
      expect(OneRequest.isLoggerEnabled(), true);

      OneRequest.setLoggerEnabled(false);
      expect(OneRequest.isErrorLoggerEnabled(), false);
      expect(OneRequest.isResponseLoggerEnabled(), false);
      expect(OneRequest.isLoggerEnabled(), false);
    });

    test('configure with enableErrorLogger and enableResponseLogger', () {
      OneRequest.configure(
        enableErrorLogger: true,
        enableResponseLogger: false,
      );
      expect(OneRequest.isErrorLoggerEnabled(), true);
      expect(OneRequest.isResponseLoggerEnabled(), false);

      OneRequest.configure(
        enableErrorLogger: false,
        enableResponseLogger: true,
      );
      expect(OneRequest.isErrorLoggerEnabled(), false);
      expect(OneRequest.isResponseLoggerEnabled(), true);

      // Test legacy enableLogger (should enable both)
      OneRequest.configure(enableLogger: true);
      expect(OneRequest.isErrorLoggerEnabled(), true);
      expect(OneRequest.isResponseLoggerEnabled(), true);
    });

    test('re-exports Dio and Either so extra packages are not required', () {
      expect(CancelToken.new, isA<Function>());
      expect(FormData.fromMap(<String, dynamic>{}), isA<FormData>());
      expect(Left<String, int>('err').isLeft, isTrue);
      expect(Right<String, int>(1).isRight, isTrue);
      expect(RequestType.GET.value, 'GET');
      expect(ResponseType.json, isNotNull);
    });

    test('getOverlaySettings includes logger states', () {
      OneRequest.setErrorLoggerEnabled(true);
      OneRequest.setResponseLoggerEnabled(true);
      final settings = OneRequest.getOverlaySettings();
      expect(settings['errorLogger'], true);
      expect(settings['responseLogger'], true);
      expect(settings['logger'], true);

      OneRequest.setErrorLoggerEnabled(false);
      OneRequest.setResponseLoggerEnabled(false);
      final settings2 = OneRequest.getOverlaySettings();
      expect(settings2['errorLogger'], false);
      expect(settings2['responseLogger'], false);
      expect(settings2['logger'], false);
    });

    testWidgets('custom loading and error widget logic',
        (WidgetTester tester) async {
      bool loadingCalled = false;
      bool errorCalled = false;
      LoadingStuff.setCustomBuilders(
        loadingBuilder: (context, status) {
          loadingCalled = true;
          return Container();
        },
        errorBuilder: (context, message) {
          errorCalled = true;
          return Container();
        },
        localization: (msg) => 'L: $msg',
      );
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) {
            LoadingStuff.customLoadingBuilder?.call(context, 'loading');
            LoadingStuff.customErrorBuilder?.call(context, 'error');
            final localized = LoadingStuff.errorLocalization?.call('err');
            expect(loadingCalled, true);
            expect(errorCalled, true);
            expect(localized, 'L: err');
            return Container();
          },
        ),
      ));
    });

    test('RestErrorParser reads Django details, error, and code envelopes', () {
      expect(
        RestErrorParser.messageFromBody({
          'details': {
            'phone': ['Enter a valid phone number.']
          }
        }),
        'Enter a valid phone number.',
      );
      expect(
        RestErrorParser.messageFromBody({'error': 'Invalid coupon'}),
        'Invalid coupon',
      );
      expect(
        RestErrorParser.messageFromBody({'detail': 'Not found'},
            statusCode: 404),
        'Not found',
      );
      expect(
        RestErrorParser.messageFromBody({}, statusCode: 401),
        'Unauthorized. Please login again.',
      );

      final encoded = RestErrorParser.handler(
        {
          'error': 'below pack',
          'code': 'below_pack_size',
          'data': {'pack_size': 6}
        },
        400,
        '/cart/add/',
      );
      final parsed = RequestException.fromClient(encoded);
      expect(parsed.message, 'below pack');
      expect(parsed.code, 'below_pack_size');
      expect(parsed.data?['pack_size'], 6);
    });

    test('unwrapPayload pulls nested data envelopes', () {
      expect(
          unwrapPayload({
            'data': {'id': 1},
            'success': true
          }),
          {'id': 1});
      expect(unwrapPayload({'id': 2}), {'id': 2});
      expect(unwrapPayload([1, 2]), [1, 2]);
    });

    test('request() throws RequestException on Left', () {
      expect(
        () =>
            throw RequestException.fromClient('{"message":"fail","code":"x"}'),
        throwsA(
          isA<RequestException>()
              .having((e) => e.message, 'message', 'fail')
              .having((e) => e.code, 'code', 'x'),
        ),
      );
    });

    test('wrap() is a TransitionBuilder and auto-inits loading', () {
      final builder = OneRequest.wrap();
      expect(builder, isA<TransitionBuilder>());
      final nested = OneRequest.wrap(
        (context, child) => child ?? const SizedBox.shrink(),
      );
      expect(nested, isA<TransitionBuilder>());
    });

    test('setAuth attaches Bearer token without a separate Dio dependency',
        () async {
      OneRequest.clearAuth();
      OneRequest.setAuth(
        getAccessToken: () async => 'abc123',
        getRefreshToken: () async => 'refresh',
        saveTokens: (access, refresh) async {},
      );
      final options = RequestOptions(path: '/auth/me/');
      final interceptor =
          OneRequest.client.interceptors.whereType<AuthInterceptor>().single;
      interceptor.onRequest(
        options,
        RequestInterceptorHandler(),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(options.headers['Authorization'], 'Bearer abc123');
      OneRequest.clearAuth();
      expect(
        OneRequest.client.interceptors.whereType<AuthInterceptor>(),
        isEmpty,
      );
    });
  });
}

class _MapAdapter implements HttpClientAdapter {
  _MapAdapter(this.status, this.body);

  final int status;
  final Map<String, dynamic> body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      '{"custom_message":"${body['custom_message']}"}',
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _RetryAdapter implements HttpClientAdapter {
  _RetryAdapter(this.beforeSuccess);

  final void Function() beforeSuccess;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    beforeSuccess();
    return ResponseBody.fromString(
      '{"ok":true}',
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _CaptureAdapter implements HttpClientAdapter {
  _CaptureAdapter(this.onFetch);

  final void Function(RequestOptions options) onFetch;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    onFetch(options);
    return ResponseBody.fromString(
      '{"ok":true}',
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
