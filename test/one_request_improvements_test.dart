import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:one_request/src/resourses/circulerprogressindictor_customize.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_request/one_request.dart';

class _ScriptedAdapter implements HttpClientAdapter {
  _ScriptedAdapter(this._onFetch);

  final Future<ResponseBody> Function(RequestOptions options) _onFetch;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (requestStream != null) {
      await requestStream.drain<void>();
    }
    return _onFetch(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

class _Fact {
  const _Fact(this.text);
  factory _Fact.fromJson(dynamic json) =>
      _Fact((json as Map)['fact'] as String);
  final String text;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpClientAdapter previousAdapter;

  setUp(() {
    previousAdapter = OneRequest.client.httpClientAdapter;
    OneRequest.resetConfig();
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
    OneRequest.clearCache();
  });

  group('shorthand verbs', () {
    test('get/post/put/patch/delete send the right method, body, and parser',
        () async {
      final adapter = _ScriptedAdapter((options) async {
        return _json(200, {
          'method': options.method,
          'fact': 'hello',
          'query': options.uri.query,
        });
      });
      OneRequest.client.httpClientAdapter = adapter;
      final api = OneRequest(baseUrl: 'https://api.example.com');

      final g = await api.get<Map<String, dynamic>>(
        '/items',
        queryParameters: {'page': 2},
      );
      expect(g['method'], 'GET');
      expect(g['query'], 'page=2');

      final fact = await api.get<_Fact>('/fact', parser: _Fact.fromJson);
      expect(fact.text, 'hello');

      for (final call in <Future<Map<String, dynamic>> Function()>[
        () => api.post<Map<String, dynamic>>('/items', body: {'a': 1}),
        () => api.put<Map<String, dynamic>>('/items/1', body: {'a': 2}),
        () => api.patch<Map<String, dynamic>>('/items/1', body: [
              {'op': 'replace'}
            ]),
        () => api.delete<Map<String, dynamic>>('/items/1'),
      ]) {
        await call();
      }
      expect(
        adapter.requests.map((r) => r.method).toList(),
        ['GET', 'GET', 'POST', 'PUT', 'PATCH', 'DELETE'],
      );
      expect(adapter.requests[4].data, [
        {'op': 'replace'}
      ]);
    });

    test('shorthand throws RequestException on errors', () async {
      OneRequest.client.httpClientAdapter =
          _ScriptedAdapter((options) async => _json(404, {'detail': 'nope'}));
      await expectLater(
        () => OneRequest().get<dynamic>('https://api.example.com/missing'),
        throwsA(isA<RequestException>()
            .having((e) => e.statusCode, 'statusCode', 404)),
      );
    });
  });

  group('silent mode', () {
    test('silent: true turns overlays off; explicit flags override it', () {
      OneRequest.configure(silent: true);
      var s = OneRequest.getOverlaySettings();
      expect(s['loader'], isFalse);
      expect(s['errorOverlay'], isFalse);
      expect(s['successOverlay'], isFalse);

      OneRequest.configure(silent: true, enableErrorOverlay: true);
      s = OneRequest.getOverlaySettings();
      expect(s['loader'], isFalse);
      expect(s['errorOverlay'], isTrue);

      OneRequest.configure(silent: false);
      s = OneRequest.getOverlaySettings();
      expect(s['loader'], isTrue);
      expect(s['successOverlay'], isTrue);
    });
  });

  group('in-flight GET deduplication', () {
    test('off by default: concurrent identical GETs both hit the network',
        () async {
      final adapter = _ScriptedAdapter((options) async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return _json(200, {'ok': true});
      });
      OneRequest.client.httpClientAdapter = adapter;
      final api = OneRequest();
      await Future.wait([
        api.get<dynamic>('https://api.example.com/same'),
        api.get<dynamic>('https://api.example.com/same'),
      ]);
      expect(adapter.requests.length, 2);
    });

    test('same key coalesces into one call; each caller gets its own copy',
        () async {
      final adapter = _ScriptedAdapter((options) async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        return _json(200, {
          'items': [1, 2],
        });
      });
      OneRequest.client.httpClientAdapter = adapter;
      OneRequest.configure(defaultDeduplicateInFlight: true);
      final api = OneRequest();

      final results = await Future.wait([
        api.send<Map<String, dynamic>>(
          url: 'https://api.example.com/list',
          method: RequestType.GET,
        ),
        api.get<Map<String, dynamic>>('https://api.example.com/list'),
        api.get<_Fact>(
          'https://api.example.com/list',
          parser: (_) => const _Fact('typed'),
        ),
      ]);
      expect(adapter.requests.length, 1);

      final a =
          (results[0] as Either<String, Map<String, dynamic>>).getOrNull()!;
      final b = results[1] as Map<String, dynamic>;
      expect(a, {
        'items': [1, 2],
      });
      expect(b, {
        'items': [1, 2],
      });
      expect(identical(a, b), isFalse);
      (a['items'] as List).add(3);
      expect(b['items'], [1, 2]);
      expect((results[2] as _Fact).text, 'typed');

      // Entry removed after completion: next call hits the network again.
      await api.get<dynamic>('https://api.example.com/list');
      expect(adapter.requests.length, 2);
    });

    test('different auth headers and different queries do not coalesce',
        () async {
      final adapter = _ScriptedAdapter((options) async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return _json(200, {'ok': true});
      });
      OneRequest.client.httpClientAdapter = adapter;
      final api = OneRequest();
      await Future.wait([
        api.get<dynamic>('https://api.example.com/me',
            header: {'Authorization': 'Bearer a'}, deduplicateInFlight: true),
        api.get<dynamic>('https://api.example.com/me',
            header: {'Authorization': 'Bearer b'}, deduplicateInFlight: true),
        api.get<dynamic>('https://api.example.com/me',
            queryParameters: {'x': 1}, deduplicateInFlight: true),
        api.get<dynamic>('https://api.example.com/me',
            queryParameters: {'x': 1}, deduplicateInFlight: true),
      ]);
      expect(adapter.requests.length, 3);
    });

    test('errors are shared, clean up, and keyed cancel skips dedup', () async {
      var fail = true;
      final adapter = _ScriptedAdapter((options) async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        if (fail) {
          throw DioException.connectionError(
            requestOptions: options,
            reason: 'offline',
          );
        }
        return _json(200, {'ok': true});
      });
      OneRequest.client.httpClientAdapter = adapter;
      final api = OneRequest();
      final results = await Future.wait([
        api.send<dynamic>(
            url: 'https://api.example.com/err',
            method: RequestType.GET,
            deduplicateInFlight: true),
        api.send<dynamic>(
            url: 'https://api.example.com/err',
            method: RequestType.GET,
            deduplicateInFlight: true),
      ]);
      expect(adapter.requests.length, 1);
      expect(results.every((r) => r.isLeft), isTrue);

      fail = false;
      final ok = await api.send<dynamic>(
          url: 'https://api.example.com/err',
          method: RequestType.GET,
          deduplicateInFlight: true);
      expect(ok.isRight, isTrue);
      expect(adapter.requests.length, 2);

      // cancelKey requests are never coalesced.
      await Future.wait([
        api.get<dynamic>('https://api.example.com/keyed',
            cancelKey: 'k', deduplicateInFlight: true),
        api.get<dynamic>('https://api.example.com/keyed',
            cancelKey: 'k', deduplicateInFlight: true),
      ]);
      expect(adapter.requests.length, 4);
    });
  });

  group('cached parser path', () {
    test('parsed cache hits are independent objects; raw hits stay copies',
        () async {
      final adapter = _ScriptedAdapter(
        (options) async => _json(200, {'fact': 'cached'}),
      );
      OneRequest.client.httpClientAdapter = adapter;
      final api = OneRequest();

      await api.get<dynamic>('https://api.example.com/c', useCache: true);
      final seen = <Map>[];
      _Fact parse(dynamic json) {
        seen.add(json as Map);
        return _Fact(json['fact'] as String);
      }

      final p1 = await api.get<_Fact>('https://api.example.com/c',
          useCache: true, parser: parse);
      final p2 = await api.get<_Fact>('https://api.example.com/c',
          useCache: true, parser: parse);
      expect(p1.text, 'cached');
      expect(p2.text, 'cached');
      expect(seen.length, 2);
      // Parser hits read the stored value directly (no deep copy per hit).
      expect(identical(seen[0], seen[1]), isTrue);

      final raw1 = await api.get<Map<String, dynamic>>(
          'https://api.example.com/c',
          useCache: true);
      raw1['fact'] = 'mutated';
      final raw2 = await api.get<Map<String, dynamic>>(
          'https://api.example.com/c',
          useCache: true);
      expect(raw2['fact'], 'cached');
      expect(adapter.requests.length, 1);
    });
  });

  testWidgets('wave indicator renders without vector_math', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SpinKitWave(color: Colors.blue),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(SpinKitWave), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
