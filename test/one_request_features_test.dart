import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_request/one_request.dart';

class _ScriptedAdapter implements HttpClientAdapter {
  _ScriptedAdapter(this._onFetch);

  final Future<ResponseBody> Function(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) _onFetch;

  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return _onFetch(options, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(int status, Object body) {
  final encoded = body is String ? body : jsonEncode(body);
  final bytes = utf8.encode(encoded);
  return ResponseBody.fromBytes(
    bytes,
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      Headers.contentLengthHeader: [bytes.length.toString()],
    },
  );
}

class _User {
  const _User({required this.id, required this.name});

  factory _User.fromJson(dynamic json) {
    final map = json as Map<String, dynamic>;
    return _User(
      id: map['id'] as int,
      name: map['name'] as String,
    );
  }

  final int id;
  final String name;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HttpClientAdapter previousAdapter;

  setUp(() {
    previousAdapter = OneRequest.client.httpClientAdapter;
    OneRequest.resetConfig();
    OneRequest.resetErrorHandler();
    OneRequest.clearAuth();
    OneRequest.clearCache();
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
  });

  group('progress callbacks', () {
    test('send() and request() invoke onSendProgress and onReceiveProgress',
        () async {
      final adapter = _ScriptedAdapter((options, requestStream, _) async {
        if (requestStream != null) {
          await requestStream.drain<void>();
        }
        return _jsonBody(200, {'ok': true, 'payload': 'hello world'});
      });
      OneRequest.client.httpClientAdapter = adapter;

      final sendEvents = <(int, int)>[];
      final recvEvents = <(int, int)>[];

      final res = await OneRequest().send<Map<String, dynamic>>(
        url: 'https://api.example.com/upload',
        method: RequestType.POST,
        body: {'title': 'demo', 'content': '0123456789'},
        onSendProgress: (sent, total) => sendEvents.add((sent, total)),
        onReceiveProgress: (rec, total) => recvEvents.add((rec, total)),
      );

      expect(res.isRight, isTrue);
      expect(sendEvents, isNotEmpty);
      expect(recvEvents, isNotEmpty);
      expect(recvEvents.last.$1, greaterThan(0));

      final reqRecvEvents = <(int, int)>[];
      final reqRes = await OneRequest().request<Map<String, dynamic>>(
        url: 'https://api.example.com/download',
        method: RequestType.GET,
        onReceiveProgress: (rec, total) => reqRecvEvents.add((rec, total)),
      );
      expect(reqRes['ok'], isTrue);
      expect(reqRecvEvents, isNotEmpty);
    });

    test('batch() forwards onSendProgress and onReceiveProgress', () async {
      OneRequest.client.httpClientAdapter = _ScriptedAdapter(
        (options, requestStream, _) async {
          if (requestStream != null) {
            await requestStream.drain<void>();
          }
          return _jsonBody(200, {'path': options.uri.path});
        },
      );

      var recvCalled = false;
      final results = await OneRequest.batch<Map<String, dynamic>>([
        {
          'url': 'https://api.example.com/batch-progress',
          'method': RequestType.GET,
          'onReceiveProgress': (int count, int total) {
            if (count > 0) recvCalled = true;
          },
        },
      ]);

      expect(results.single.isRight, isTrue);
      expect(recvCalled, isTrue);
    });
  });

  group('request cancellation helpers', () {
    test('cancel(key) cancels in-flight request and cleans up registry',
        () async {
      final started = Completer<void>();
      final adapter = _ScriptedAdapter((options, _, cancelFuture) async {
        if (!started.isCompleted) started.complete();
        final completer = Completer<ResponseBody>();
        cancelFuture?.then((_) {
          if (!completer.isCompleted) {
            completer.completeError(
              DioException.requestCancelled(
                requestOptions: options,
                reason: 'cancelled by key',
              ),
            );
          }
        });
        return completer.future;
      });
      OneRequest.client.httpClientAdapter = adapter;

      final future = OneRequest().send<dynamic>(
        url: 'https://api.example.com/slow',
        method: RequestType.GET,
        cancelKey: 'search',
      );

      await started.future;
      expect(OneRequest.hasActiveRequest('search'), isTrue);
      expect(OneRequest.activeRequestKeys, contains('search'));

      OneRequest.cancel('search');
      final outcome = await future;
      expect(outcome.isLeft, isTrue);
      expect(outcome.leftOrNull(), contains('cancelled'));
      expect(OneRequest.hasActiveRequest('search'), isFalse);
      expect(OneRequest.activeRequestKeys, isEmpty);
    });

    test('cancelPrevious cancels earlier request with the same key', () async {
      var callNum = 0;
      final firstStarted = Completer<void>();
      final adapter = _ScriptedAdapter((options, _, cancelFuture) async {
        callNum++;
        if (callNum == 1) {
          firstStarted.complete();
          final completer = Completer<ResponseBody>();
          cancelFuture?.then((_) {
            if (!completer.isCompleted) {
              completer.completeError(
                DioException.requestCancelled(
                  requestOptions: options,
                  reason: 'superseded',
                ),
              );
            }
          });
          return completer.future;
        }
        return _jsonBody(200, {'call': 2});
      });
      OneRequest.client.httpClientAdapter = adapter;

      final first = OneRequest().send<Map<String, dynamic>>(
        url: 'https://api.example.com/typeahead?q=a',
        method: RequestType.GET,
        cancelKey: 'typeahead',
        cancelPrevious: true,
      );
      await firstStarted.future;

      final second = await OneRequest().send<Map<String, dynamic>>(
        url: 'https://api.example.com/typeahead?q=ab',
        method: RequestType.GET,
        cancelKey: 'typeahead',
        cancelPrevious: true,
      );
      final firstRes = await first;

      expect(firstRes.isLeft, isTrue);
      expect(second.isRight, isTrue);
      expect(second.orNull()?['call'], 2);
      expect(OneRequest.hasActiveRequest('typeahead'), isFalse);
    });

    test('cancelAll() cancels all active keyed requests', () async {
      var startedCount = 0;
      final bothStarted = Completer<void>();
      OneRequest.client.httpClientAdapter = _ScriptedAdapter(
        (options, _, cancelFuture) async {
          startedCount++;
          if (startedCount == 2 && !bothStarted.isCompleted) {
            bothStarted.complete();
          }
          final completer = Completer<ResponseBody>();
          cancelFuture?.then((_) {
            if (!completer.isCompleted) {
              completer.completeError(
                DioException.requestCancelled(
                  requestOptions: options,
                  reason: 'cancelAll',
                ),
              );
            }
          });
          return completer.future;
        },
      );

      final f1 = OneRequest().send<dynamic>(
        url: 'https://api.example.com/a',
        method: RequestType.GET,
        cancelKey: 'k1',
      );
      final f2 = OneRequest().send<dynamic>(
        url: 'https://api.example.com/b',
        method: RequestType.GET,
        cancelKey: 'k2',
      );

      await bothStarted.future;
      expect(OneRequest.activeRequestKeys, containsAll(<String>['k1', 'k2']));

      OneRequest.cancelAll();
      final results = await Future.wait([f1, f2]);
      expect(results[0].isLeft, isTrue);
      expect(results[1].isLeft, isTrue);
      expect(OneRequest.activeRequestKeys, isEmpty);
    });
  });

  group('typed response parsing', () {
    test('parser transforms response after innerData and unwrap', () async {
      OneRequest.client.httpClientAdapter =
          _ScriptedAdapter((options, _, __) async {
        return _jsonBody(200, {
          'data': {'id': 42, 'name': 'Rafi'},
        });
      });

      final eitherUser = await OneRequest().send<_User>(
        url: 'https://api.example.com/user',
        method: RequestType.GET,
        innerData: true,
        parser: _User.fromJson,
      );
      expect(eitherUser.isRight, isTrue);
      expect(eitherUser.orNull()?.id, 42);
      expect(eitherUser.orNull()?.name, 'Rafi');

      final directUser = await OneRequest().request<_User>(
        url: 'https://api.example.com/user',
        method: RequestType.GET,
        unwrap: true,
        parser: _User.fromJson,
      );
      expect(directUser.id, 42);
      expect(directUser.name, 'Rafi');
    });

    test('parser exceptions are surfaced cleanly in send() and request()',
        () async {
      OneRequest.client.httpClientAdapter =
          _ScriptedAdapter((options, _, __) async {
        return _jsonBody(200, {'id': 'not-an-int', 'name': 'Rafi'});
      });

      final either = await OneRequest().send<_User>(
        url: 'https://api.example.com/bad-user',
        method: RequestType.GET,
        parser: _User.fromJson,
      );
      expect(either.isLeft, isTrue);
      expect(either.leftOrNull(), contains('Failed to parse response'));

      await expectLater(
        () => OneRequest().request<_User>(
          url: 'https://api.example.com/bad-user',
          method: RequestType.GET,
          parser: _User.fromJson,
        ),
        throwsA(
          isA<RequestException>().having((e) => e.code, 'code', 'PARSE_ERROR'),
        ),
      );
    });
  });

  group('cache TTL, LRU size cap, strategies & invalidation', () {
    test('cacheTtl expires cached entry and re-fetches from network', () async {
      var hits = 0;
      OneRequest.client.httpClientAdapter =
          _ScriptedAdapter((options, _, __) async {
        hits++;
        return _jsonBody(200, {'hit': hits});
      });

      final first = await OneRequest().request<Map<String, dynamic>>(
        url: 'https://api.example.com/ttl',
        method: RequestType.GET,
        cacheStrategy: CacheStrategy.cacheFirst,
        cacheTtl: const Duration(milliseconds: 50),
      );
      final second = await OneRequest().request<Map<String, dynamic>>(
        url: 'https://api.example.com/ttl',
        method: RequestType.GET,
        cacheStrategy: CacheStrategy.cacheFirst,
        cacheTtl: const Duration(milliseconds: 50),
      );
      expect(first['hit'], 1);
      expect(second['hit'], 1);
      expect(hits, 1);

      await Future<void>.delayed(const Duration(milliseconds: 80));

      final third = await OneRequest().request<Map<String, dynamic>>(
        url: 'https://api.example.com/ttl',
        method: RequestType.GET,
        cacheStrategy: CacheStrategy.cacheFirst,
        cacheTtl: const Duration(milliseconds: 50),
      );
      expect(third['hit'], 2);
      expect(hits, 2);
    });

    test('maxCacheEntries evicts least-recently-used entry', () async {
      var hits = 0;
      OneRequest.configure(maxCacheEntries: 2);
      OneRequest.client.httpClientAdapter =
          _ScriptedAdapter((options, _, __) async {
        hits++;
        return _jsonBody(200, {'path': options.uri.path, 'hit': hits});
      });

      // Fill cache with /a and /b
      await OneRequest().request<Map<String, dynamic>>(
        url: 'https://api.example.com/a',
        method: RequestType.GET,
        useCache: true,
      );
      await OneRequest().request<Map<String, dynamic>>(
        url: 'https://api.example.com/b',
        method: RequestType.GET,
        useCache: true,
      );
      // Touch /a so /b becomes LRU
      await OneRequest().request<Map<String, dynamic>>(
        url: 'https://api.example.com/a',
        method: RequestType.GET,
        useCache: true,
      );
      expect(hits, 2);

      // Insert /c -> evicts /b
      await OneRequest().request<Map<String, dynamic>>(
        url: 'https://api.example.com/c',
        method: RequestType.GET,
        useCache: true,
      );
      expect(hits, 3);

      // /a is still cached
      final aRes = await OneRequest().request<Map<String, dynamic>>(
        url: 'https://api.example.com/a',
        method: RequestType.GET,
        useCache: true,
      );
      expect(aRes['hit'], 1);
      expect(hits, 3);

      // /b was evicted -> hits network
      final bRes = await OneRequest().request<Map<String, dynamic>>(
        url: 'https://api.example.com/b',
        method: RequestType.GET,
        useCache: true,
      );
      expect(bRes['hit'], 4);
      expect(hits, 4);
    });

    test('networkFirst returns fresh data and falls back to cache on error',
        () async {
      var fail = false;
      var version = 0;
      OneRequest.client.httpClientAdapter =
          _ScriptedAdapter((options, _, __) async {
        if (fail) {
          throw DioException.connectionError(
            requestOptions: options,
            reason: 'offline',
          );
        }
        version++;
        return _jsonBody(200, {'v': version});
      });

      final r1 = await OneRequest().request<Map<String, dynamic>>(
        url: 'https://api.example.com/nf',
        method: RequestType.GET,
        cacheStrategy: CacheStrategy.networkFirst,
      );
      expect(r1['v'], 1);

      fail = true;
      final r2 = await OneRequest().request<Map<String, dynamic>>(
        url: 'https://api.example.com/nf',
        method: RequestType.GET,
        cacheStrategy: CacheStrategy.networkFirst,
      );
      expect(r2['v'], 1);
    });

    test(
        'staleWhileRevalidate returns cached value immediately and revalidates',
        () async {
      var version = 0;
      OneRequest.client.httpClientAdapter =
          _ScriptedAdapter((options, _, __) async {
        version++;
        return _jsonBody(200, {'id': version, 'name': 'v$version'});
      });

      // Cold cache -> network v1
      final first = await OneRequest().request<_User>(
        url: 'https://api.example.com/swr',
        method: RequestType.GET,
        cacheStrategy: CacheStrategy.staleWhileRevalidate,
        parser: _User.fromJson,
      );
      expect(first.name, 'v1');

      // Warm cache -> returns v1 immediately, background fetches v2
      final revalidated = Completer<_User>();
      final second = await OneRequest().request<_User>(
        url: 'https://api.example.com/swr',
        method: RequestType.GET,
        cacheStrategy: CacheStrategy.staleWhileRevalidate,
        parser: _User.fromJson,
        onCacheRevalidated: (fresh) {
          if (!revalidated.isCompleted) revalidated.complete(fresh);
        },
      );
      expect(second.name, 'v1');

      final fresh = await revalidated.future;
      expect(fresh.name, 'v2');

      // Subsequent cacheOnly read sees updated v2
      final cached = await OneRequest().request<_User>(
        url: 'https://api.example.com/swr',
        method: RequestType.GET,
        cacheStrategy: CacheStrategy.cacheOnly,
        parser: _User.fromJson,
      );
      expect(cached.name, 'v2');
    });

    test('cacheOnly fails when missing, and invalidateCache / prefix work',
        () async {
      var hits = 0;
      OneRequest.client.httpClientAdapter =
          _ScriptedAdapter((options, _, __) async {
        hits++;
        return _jsonBody(200, {'hit': hits});
      });

      final miss = await OneRequest().send<dynamic>(
        url: 'https://api.example.com/only',
        method: RequestType.GET,
        cacheStrategy: CacheStrategy.cacheOnly,
      );
      expect(miss.isLeft, isTrue);
      expect(hits, 0);

      await OneRequest().request<Map<String, dynamic>>(
        url: 'https://api.example.com/items/1',
        method: RequestType.GET,
        useCache: true,
      );
      await OneRequest().request<Map<String, dynamic>>(
        url: 'https://api.example.com/items/2',
        method: RequestType.GET,
        useCache: true,
      );
      expect(hits, 2);

      OneRequest.invalidateCache('https://api.example.com/items/1');
      final afterSingle = await OneRequest().request<Map<String, dynamic>>(
        url: 'https://api.example.com/items/1',
        method: RequestType.GET,
        useCache: true,
      );
      expect(afterSingle['hit'], 3);

      OneRequest.invalidateCachePrefix('https://api.example.com/items/');
      final afterPrefix = await OneRequest().request<Map<String, dynamic>>(
        url: 'https://api.example.com/items/2',
        method: RequestType.GET,
        useCache: true,
      );
      expect(afterPrefix['hit'], 4);
    });
  });
}
