import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:one_request/one_request.dart';

class _FakeSseTransport implements SseTransport {
  final StreamController<List<int>> controller = StreamController<List<int>>();
  bool closed = false;

  void pushText(String text) {
    if (!controller.isClosed) {
      controller.add(utf8.encode(text));
    }
  }

  Future<void> finish() => controller.close();

  @override
  Stream<List<int>> get stream => controller.stream;

  @override
  Future<void> close() async {
    closed = true;
    if (!controller.isClosed) {
      await controller.close();
    }
  }
}

void main() {
  setUp(() {
    OneRequest.resetConfig();
  });

  tearDown(() {
    OneSse.debugTransportFactory = null;
    OneRequest.resetConfig();
  });

  test('parses SSE events, multiline data, comments, custom event, and JSON',
      () async {
    final fake = _FakeSseTransport();
    late Uri seenUri;
    late String seenMethod;
    Map<String, String>? seenHeaders;
    dynamic seenBody;

    OneSse.debugTransportFactory = (
      uri, {
      required method,
      headers,
      body,
      connectTimeout,
    }) async {
      seenUri = uri;
      seenMethod = method;
      seenHeaders = headers;
      seenBody = body;
      return fake;
    };

    final received = <SseEvent>[];
    final sse = OneRequest.sse(
      url: 'https://api.example.com/chat/stream',
      method: RequestType.POST,
      body: {'prompt': 'hello'},
      queryParameters: {'model': 'fast'},
      headers: {'X-Custom': '1'},
      onEvent: received.add,
    );

    await sse.ready;
    expect(sse.isConnected, isTrue);
    expect(seenMethod, 'POST');
    expect(
        seenUri.toString(), 'https://api.example.com/chat/stream?model=fast');
    expect(seenHeaders?['Accept'], 'text/event-stream');
    expect(seenHeaders?['Content-Type'], 'application/json');
    expect(seenHeaders?['X-Custom'], '1');
    expect(seenBody, {'prompt': 'hello'});

    fake.pushText(': keep-alive comment\n\n');
    fake.pushText('id: 1\nevent: delta\ndata: {"token":"hi"}\n\n');
    fake.pushText('id: 2\r\ndata: line1\r\ndata: line2\r\n\r\n');

    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(received.length, 2);

    expect(received[0].id, '1');
    expect(received[0].event, 'delta');
    expect(received[0].data, '{"token":"hi"}');
    expect(received[0].json, {'token': 'hi'});

    expect(received[1].id, '2');
    expect(received[1].event, 'message');
    expect(received[1].data, 'line1\nline2');
    expect(received[1].json, isNull);
    expect(sse.lastEventId, '2');

    await sse.close();
    expect(fake.closed, isTrue);
    expect(sse.state, SseState.disconnected);
  });

  test('reconnects with Last-Event-ID and respects server retry field',
      () async {
    final transports = <_FakeSseTransport>[];
    final seenLastIds = <String?>[];

    OneSse.debugTransportFactory = (
      uri, {
      required method,
      headers,
      body,
      connectTimeout,
    }) async {
      seenLastIds.add(headers?['Last-Event-ID']);
      final t = _FakeSseTransport();
      transports.add(t);
      return t;
    };

    final events = <SseEvent>[];
    final sse = OneRequest.sse(
      url: 'https://api.example.com/events',
      autoReconnect: true,
      maxReconnectAttempts: 2,
      reconnectDelay: const Duration(milliseconds: 30),
      onEvent: events.add,
    );

    await sse.ready;
    transports.first.pushText('id: evt-99\nretry: 15\ndata: first\n\n');
    await Future<void>.delayed(const Duration(milliseconds: 10));

    // Simulate server drop -> triggers reconnect
    await transports.first.finish();
    await Future<void>.delayed(const Duration(milliseconds: 60));

    expect(transports.length, 2);
    expect(seenLastIds, [null, 'evt-99']);

    transports[1].pushText('id: evt-100\ndata: second\n\n');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(events.map((e) => e.data).toList(), ['first', 'second']);

    await sse.close();
  });

  test('enableSse: false acts as a global kill switch', () {
    expect(OneRequest.isSseEnabled(), isTrue);
    OneRequest.configure(enableSse: false);
    expect(OneRequest.isSseEnabled(), isFalse);
    expect(
      () => OneRequest.sse(url: 'https://api.example.com/events'),
      throwsStateError,
    );
  });
}
