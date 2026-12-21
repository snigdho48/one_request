import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_request/one_request.dart';

class _FakeConnectivitySource implements ConnectivitySource {
  List<NetworkKind> current = const [NetworkKind.wifi];
  final StreamController<List<NetworkKind>> controller =
      StreamController<List<NetworkKind>>.broadcast();

  @override
  Future<List<NetworkKind>> check() async => current;

  @override
  Stream<List<NetworkKind>> get onChanged => controller.stream;

  void emit(List<NetworkKind> next) {
    current = next;
    controller.add(next);
  }
}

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
    return _onFetch(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(int status, Object body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HttpClientAdapter previousAdapter;
  late _FakeConnectivitySource source;

  setUp(() {
    previousAdapter = OneRequest.client.httpClientAdapter;
    source = _FakeConnectivitySource();
    OneRequest.resetConfig();
    ConnectivityWatch.debugSource = source;
    OneRequest.configure(
      enableLoader: false,
      enableErrorOverlay: false,
      enableSuccessOverlay: false,
    );
  });

  tearDown(() async {
    OneRequest.client.httpClientAdapter = previousAdapter;
    OneRequest.clearConnectivity();
    ConnectivityWatch.debugSource = null;
    OneRequest.resetConfig();
    await source.controller.close();
  });

  test('offline queue is off by default and does not enqueue until opted in',
      () async {
    expect(OneRequest.isOfflineQueueEnabled(), isFalse);
    OneRequest.client.httpClientAdapter = _ScriptedAdapter((options) async {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'offline',
      );
    });

    final res = await OneRequest().send<dynamic>(
      url: 'https://api.example.com/posts',
      method: RequestType.POST,
      body: {'title': 'hi'},
      queueIfOffline: true,
    );

    expect(res.isLeft, isTrue);
    expect(OneRequest.offlineQueueLength, 0);
  });

  test('enqueues while offline and auto-replays FIFO when connectivity returns',
      () async {
    source.current = const [NetworkKind.none];
    OneRequest.setConnectivity(ui: ConnectivityUi.none);
    await Future<void>.delayed(Duration.zero);

    final replayedPaths = <String>[];
    final replayedResults = <OfflineQueueResult>[];
    final streamResults = <OfflineQueueResult>[];
    final bothReplayed = Completer<void>();
    final sub = OneRequest.offlineQueueStream.listen((res) {
      streamResults.add(res);
      if (streamResults.length == 2 && !bothReplayed.isCompleted) {
        bothReplayed.complete();
      }
    });

    OneRequest.setOfflineQueue(
      enabled: true,
      onReplayed: replayedResults.add,
    );

    OneRequest.client.httpClientAdapter = _ScriptedAdapter((options) async {
      replayedPaths.add(options.uri.path);
      return _jsonBody(200, {'replayed': options.uri.path});
    });

    final r1 = await OneRequest().send<dynamic>(
      url: 'https://api.example.com/first',
      method: RequestType.POST,
      body: {'order': 1},
      queueIfOffline: true,
    );
    final r2 = await OneRequest().send<dynamic>(
      url: 'https://api.example.com/second',
      method: RequestType.POST,
      body: {'order': 2},
      queueIfOffline: true,
    );

    expect(r1.isLeft, isTrue);
    expect(r2.isLeft, isTrue);
    expect(OneRequest.offlineQueueLength, 2);
    expect(replayedPaths, isEmpty);

    // Transition back online -> auto-replays FIFO
    source.emit(const [NetworkKind.wifi]);
    await bothReplayed.future.timeout(const Duration(seconds: 5));

    expect(replayedPaths, ['/first', '/second']);
    expect(OneRequest.offlineQueueLength, 0);
    expect(replayedResults.length, 2);
    expect(replayedResults.every((r) => r.succeeded), isTrue);
    expect(streamResults.length, 2);

    await sub.cancel();
  });

  test('enqueues on connection error and supports manual flush & persistence',
      () async {
    var failNetwork = true;
    List<Map<String, dynamic>> savedStore = <Map<String, dynamic>>[];

    OneRequest.setOfflineQueue(
      enabled: true,
      autoReplay: false,
      saver: (items) async {
        savedStore = items;
      },
      loader: () async => savedStore,
    );

    OneRequest.client.httpClientAdapter = _ScriptedAdapter((options) async {
      if (failNetwork) {
        throw DioException.connectionError(
          requestOptions: options,
          reason: 'no route',
        );
      }
      return _jsonBody(200, {'ok': true});
    });

    await OneRequest().send<dynamic>(
      url: 'https://api.example.com/sync',
      method: RequestType.POST,
      body: {'k': 'v'},
      queueIfOffline: true,
    );

    expect(OneRequest.offlineQueueLength, 1);
    expect(savedStore.length, 1);

    // Flush while still failing keeps item in queue
    final failedFlush = await OneRequest.flushOfflineQueue();
    expect(failedFlush, isEmpty);
    expect(OneRequest.offlineQueueLength, 1);

    // Simulate app restart restoring from loader
    final snapshot = List<Map<String, dynamic>>.from(savedStore);
    await OneRequest.clearOfflineQueue();
    expect(OneRequest.offlineQueueLength, 0);
    savedStore = snapshot;
    await OneRequest.loadOfflineQueue();
    expect(OneRequest.offlineQueueLength, 1);

    // Network recovers -> manual flush succeeds
    failNetwork = false;
    final flushed = await OneRequest.flushOfflineQueue();
    expect(flushed.length, 1);
    expect(flushed.single.succeeded, isTrue);
    expect(OneRequest.offlineQueueLength, 0);
    expect(savedStore, isEmpty);
  });
}
