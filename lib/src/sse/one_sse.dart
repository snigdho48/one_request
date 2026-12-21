import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart' as dio;
import 'package:flutter/foundation.dart';

import '../http/error_formatter.dart';
import '../resolve_url.dart';
import '../resourses/types.dart';
import 'sse_transport.dart';
import 'sse_types.dart';

/// Optional Server-Sent Events (SSE) client.
///
/// Nothing connects until [OneRequest.sse], [OneRequest.openSse], or
/// [OneSse.connect] is called. Supports GET and POST (e.g. AI/LLM streaming),
/// Last-Event-ID on reconnect, optional JSON decoding, and works on all 6
/// Flutter platforms without dart:io.
class OneSse {
  OneSse._({
    required this.url,
    required this.uri,
    required this.method,
    required this.body,
    required Map<String, String> headers,
    required this.connectTimeout,
    required this.autoReconnect,
    required this.maxReconnectAttempts,
    required Duration reconnectDelay,
    required this.decodeJson,
    required SseTransportFactory transportFactory,
    String? lastEventId,
    this.onEvent,
    this.onState,
    this.onError,
  })  : _headers = headers,
        _reconnectDelay = reconnectDelay,
        _transportFactory = transportFactory,
        _lastEventId = lastEventId,
        _parser = SseParser(decodeJson: decodeJson) {
    _startConnect();
  }

  /// Open an SSE stream. Throws [StateError] when globally disabled via
  /// [OneRequest.configure] with enableSse: false.
  factory OneSse.connect({
    required String url,
    String? baseUrl,
    RequestType method = RequestType.GET,
    Map<String, dynamic>? body,
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    Map<String, String>? globalHeaders,
    Duration? connectTimeout,
    bool? autoReconnect,
    int? maxReconnectAttempts,
    Duration? reconnectDelay,
    bool? decodeJson,
    String? lastEventId,
    dio.Dio? client,
    SseTransportFactory? transportFactory,
    void Function(SseEvent event)? onEvent,
    void Function(SseState state)? onState,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) {
    if (!_enabled) {
      throw StateError(
        'SSE is disabled via OneRequest.configure(enableSse: false).',
      );
    }

    final resolved = resolveRequestUrl(url, baseUrl: baseUrl);
    var parsedUri = Uri.parse(resolved);
    if (queryParameters != null && queryParameters.isNotEmpty) {
      final mergedQuery = <String, dynamic>{
        ...parsedUri.queryParameters,
        for (final entry in queryParameters.entries)
          entry.key: entry.value?.toString() ?? '',
      };
      parsedUri = parsedUri.replace(queryParameters: mergedQuery);
    }

    final mergedHeaders = <String, String>{
      if (globalHeaders != null) ...globalHeaders,
      if (headers != null) ...headers,
    };
    if (headerValue(mergedHeaders, 'accept') == null) {
      mergedHeaders['Accept'] = 'text/event-stream';
    }
    if (headerValue(mergedHeaders, 'cache-control') == null) {
      mergedHeaders['Cache-Control'] = 'no-cache';
    }
    if (body != null && headerValue(mergedHeaders, 'content-type') == null) {
      mergedHeaders['Content-Type'] = 'application/json';
    }

    final factory = transportFactory ??
        debugTransportFactory ??
        (
          Uri u, {
          required String method,
          Map<String, String>? headers,
          dynamic body,
          Duration? connectTimeout,
        }) =>
            DioSseTransport.connect(
              u,
              method: method,
              headers: headers,
              body: body,
              connectTimeout: connectTimeout,
              client: client,
            );

    return OneSse._(
      url: url,
      uri: parsedUri,
      method: method,
      body: body,
      headers: mergedHeaders,
      connectTimeout: connectTimeout,
      autoReconnect: autoReconnect ?? _defaultAutoReconnect,
      maxReconnectAttempts:
          maxReconnectAttempts ?? _defaultMaxReconnectAttempts,
      reconnectDelay: reconnectDelay ?? _defaultReconnectDelay,
      decodeJson: decodeJson ?? _defaultDecodeJson,
      transportFactory: factory,
      lastEventId: lastEventId,
      onEvent: onEvent,
      onState: onState,
      onError: onError,
    );
  }

  static bool _enabled = true;
  static bool _defaultAutoReconnect = false;
  static bool _defaultDecodeJson = true;
  static int _defaultMaxReconnectAttempts = 5;
  static Duration _defaultReconnectDelay = const Duration(seconds: 2);

  /// Test hook: overrides the transport factory for all [OneSse.connect] calls.
  @visibleForTesting
  static SseTransportFactory? debugTransportFactory;

  static bool get isEnabled => _enabled;
  static bool get defaultAutoReconnect => _defaultAutoReconnect;
  static bool get defaultDecodeJson => _defaultDecodeJson;
  static int get defaultMaxReconnectAttempts => _defaultMaxReconnectAttempts;
  static Duration get defaultReconnectDelay => _defaultReconnectDelay;

  static void setEnabled(bool enabled) => _enabled = enabled;

  static void configureDefaults({
    bool? autoReconnect,
    bool? decodeJson,
    int? maxReconnectAttempts,
    Duration? reconnectDelay,
  }) {
    if (autoReconnect != null) {
      _defaultAutoReconnect = autoReconnect;
    }
    if (decodeJson != null) {
      _defaultDecodeJson = decodeJson;
    }
    if (maxReconnectAttempts != null && maxReconnectAttempts >= 0) {
      _defaultMaxReconnectAttempts = maxReconnectAttempts;
    }
    if (reconnectDelay != null) {
      _defaultReconnectDelay = reconnectDelay;
    }
  }

  static void resetConfig() {
    _enabled = true;
    _defaultAutoReconnect = false;
    _defaultDecodeJson = true;
    _defaultMaxReconnectAttempts = 5;
    _defaultReconnectDelay = const Duration(seconds: 2);
    debugTransportFactory = null;
  }

  final String url;
  final Uri uri;
  final RequestType method;
  final Map<String, dynamic>? body;
  final Map<String, String> _headers;
  final Duration? connectTimeout;
  final bool autoReconnect;
  final int maxReconnectAttempts;
  Duration _reconnectDelay;
  final bool decodeJson;
  final SseTransportFactory _transportFactory;
  final void Function(SseEvent event)? onEvent;
  final void Function(SseState state)? onState;
  final void Function(Object error, StackTrace stackTrace)? onError;

  final SseParser _parser;
  final StreamController<SseEvent> _events =
      StreamController<SseEvent>.broadcast();
  final StreamController<SseState> _states =
      StreamController<SseState>.broadcast();

  SseTransport? _transport;
  StreamSubscription<String>? _sub;
  Timer? _reconnectTimer;
  final Completer<void> _readyCompleter = Completer<void>();

  SseState _state = SseState.disconnected;
  String? _lastEventId;
  int _reconnectAttempts = 0;
  bool _manualClose = false;
  bool _disposed = false;

  /// Stream of parsed [SseEvent] items.
  Stream<SseEvent> get events => _events.stream;

  /// Stream of connection lifecycle transitions.
  Stream<SseState> get states => _states.stream;

  /// Current connection state.
  SseState get state => _state;

  /// Whether the SSE stream is currently connected.
  bool get isConnected => _state == SseState.connected;

  /// Whether this stream has been closed.
  bool get isClosed => _disposed || _manualClose;

  /// Last received non-null event ID (sent as Last-Event-ID on reconnect).
  String? get lastEventId => _lastEventId;

  /// Completes when the stream connects, or with an error if the initial
  /// connection fails without reconnect.
  Future<void> get ready => _readyCompleter.future;

  void _setState(SseState next) {
    if (_state == next) return;
    _state = next;
    if (!_states.isClosed) {
      _states.add(next);
    }
    onState?.call(next);
  }

  Future<void> _startConnect({bool reconnecting = false}) async {
    if (_manualClose || _disposed) return;
    _setState(reconnecting ? SseState.reconnecting : SseState.connecting);
    _parser.reset();

    final requestHeaders = Map<String, String>.from(_headers);
    if (_lastEventId != null && _lastEventId!.isNotEmpty) {
      requestHeaders['Last-Event-ID'] = _lastEventId!;
    }

    try {
      final transport = await _transportFactory(
        uri,
        method: method.value,
        headers: requestHeaders,
        body: body,
        connectTimeout: connectTimeout,
      );

      if (_manualClose || _disposed) {
        await transport.close();
        return;
      }

      _transport = transport;
      _reconnectAttempts = 0;
      _setState(SseState.connected);
      if (!_readyCompleter.isCompleted) {
        _readyCompleter.complete();
      }

      _sub = transport.stream.transform(utf8.decoder).listen(
        (chunk) {
          if (_manualClose || _disposed) return;
          _parser.addChunk(chunk, _handleEvent);
        },
        onError: (Object error, StackTrace stackTrace) {
          _reportError(error, stackTrace);
          _handleDisconnect();
        },
        onDone: () {
          if (!_manualClose && !_disposed) {
            _parser.flush(_handleEvent);
          }
          _handleDisconnect();
        },
        cancelOnError: true,
      );
    } catch (error, stackTrace) {
      _reportError(error, stackTrace);
      if (!_readyCompleter.isCompleted && !autoReconnect) {
        _readyCompleter.completeError(error, stackTrace);
      }
      _handleDisconnect();
    }
  }

  void _handleEvent(SseEvent event) {
    if (event.id != null) {
      _lastEventId = event.id;
    }
    if (event.retry != null) {
      _reconnectDelay = event.retry!;
    }
    if (!_events.isClosed) {
      _events.add(event);
    }
    onEvent?.call(event);
  }

  void _reportError(Object error, StackTrace stackTrace) {
    onError?.call(error, stackTrace);
    if (!_events.isClosed && _events.hasListener) {
      _events.addError(error, stackTrace);
    }
  }

  void _handleDisconnect() {
    _sub = null;
    _transport = null;
    if (_manualClose || _disposed) {
      _setState(SseState.disconnected);
      return;
    }

    if (autoReconnect && _reconnectAttempts < maxReconnectAttempts) {
      _reconnectAttempts++;
      _setState(SseState.reconnecting);
      _reconnectTimer?.cancel();
      _reconnectTimer = Timer(_reconnectDelay, () {
        if (!_manualClose && !_disposed) {
          _startConnect(reconnecting: true);
        }
      });
    } else {
      _setState(SseState.disconnected);
      if (!_readyCompleter.isCompleted) {
        _readyCompleter.complete();
      }
    }
  }

  /// Close the SSE connection and stop any pending reconnect timer.
  Future<void> close() async {
    if (_disposed) return;
    _manualClose = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _setState(SseState.closing);

    final sub = _sub;
    _sub = null;
    await sub?.cancel();

    final transport = _transport;
    _transport = null;
    await transport?.close();

    _setState(SseState.disconnected);
    _disposed = true;
    if (!_readyCompleter.isCompleted) {
      _readyCompleter.complete();
    }
    await _events.close();
    await _states.close();
  }
}
