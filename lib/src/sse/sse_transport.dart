import 'dart:async';

import 'package:dio/dio.dart' as dio;

/// Byte stream pipe used by [OneSse]. Tests inject a fake; production uses
/// [DioSseTransport].
abstract class SseTransport {
  /// Incoming UTF-8 byte chunks from the server.
  Stream<List<int>> get stream;

  /// Abort/close the underlying HTTP stream.
  Future<void> close();
}

/// Opens an [SseTransport] for [uri]. Production default uses [DioSseTransport].
typedef SseTransportFactory = Future<SseTransport> Function(
  Uri uri, {
  required String method,
  Map<String, String>? headers,
  dynamic body,
  Duration? connectTimeout,
});

/// Cross-platform SSE transport over Dio (works on mobile, desktop, and web
/// without importing dart:io).
class DioSseTransport implements SseTransport {
  DioSseTransport._(this._stream, this._cancelToken);

  final Stream<List<int>> _stream;
  final dio.CancelToken _cancelToken;

  static Future<SseTransport> connect(
    Uri uri, {
    required String method,
    Map<String, String>? headers,
    dynamic body,
    Duration? connectTimeout,
    dio.Dio? client,
  }) async {
    final cancelToken = dio.CancelToken();
    final http = client ?? dio.Dio();
    final response = await http.request<dio.ResponseBody>(
      uri.toString(),
      data: body,
      cancelToken: cancelToken,
      options: dio.Options(
        method: method,
        headers: headers,
        responseType: dio.ResponseType.stream,
        sendTimeout: connectTimeout,
        receiveTimeout: null,
        validateStatus: (status) =>
            status != null && status >= 200 && status < 300,
      ),
    );
    final responseBody = response.data;
    if (responseBody == null) {
      throw StateError('SSE response returned an empty body for $uri');
    }
    return DioSseTransport._(responseBody.stream, cancelToken);
  }

  @override
  Stream<List<int>> get stream => _stream;

  @override
  Future<void> close() async {
    if (!_cancelToken.isCancelled) {
      _cancelToken.cancel('SSE stream closed');
    }
  }
}
