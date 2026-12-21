import '../resourses/types.dart';

/// A deferred HTTP request stored in [OfflineQueue] for later replay.
class QueuedRequest {
  QueuedRequest({
    required this.id,
    required this.url,
    required this.method,
    this.body,
    this.queryParameters,
    this.header,
    this.contentType = ContentType.json,
    this.responseType = ResponseType.json,
    this.innerData = false,
    DateTime? createdAt,
    this.attempts = 0,
  }) : createdAt = createdAt ?? DateTime.now();

  factory QueuedRequest.fromJson(Map<String, dynamic> json) {
    return QueuedRequest(
      id: json['id']?.toString() ?? '',
      url: json['url']?.toString() ?? '',
      method: _parseMethod(json['method']?.toString()),
      body: json['body'] is Map
          ? Map<String, dynamic>.from(json['body'] as Map)
          : null,
      queryParameters: json['queryParameters'] is Map
          ? Map<String, dynamic>.from(json['queryParameters'] as Map)
          : null,
      header: json['header'] is Map
          ? Map<String, String>.from(
              (json['header'] as Map).map(
                (k, v) => MapEntry(k.toString(), v.toString()),
              ),
            )
          : null,
      contentType: _parseContentType(json['contentType']?.toString()),
      responseType: _parseResponseType(json['responseType']?.toString()),
      innerData: json['innerData'] == true,
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'].toString()) ?? DateTime.now()
          : DateTime.now(),
      attempts: (json['attempts'] as num?)?.toInt() ?? 0,
    );
  }

  final String id;
  final String url;
  final RequestType method;
  final Map<String, dynamic>? body;
  final Map<String, dynamic>? queryParameters;
  final Map<String, String>? header;
  final ContentType contentType;
  final ResponseType responseType;
  final bool innerData;
  final DateTime createdAt;
  final int attempts;

  QueuedRequest copyWith({int? attempts}) => QueuedRequest(
        id: id,
        url: url,
        method: method,
        body: body,
        queryParameters: queryParameters,
        header: header,
        contentType: contentType,
        responseType: responseType,
        innerData: innerData,
        createdAt: createdAt,
        attempts: attempts ?? this.attempts,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'url': url,
        'method': method.value,
        if (body != null) 'body': body,
        if (queryParameters != null) 'queryParameters': queryParameters,
        if (header != null) 'header': header,
        'contentType': contentType.name,
        'responseType': responseType.name,
        'innerData': innerData,
        'createdAt': createdAt.toIso8601String(),
        'attempts': attempts,
      };

  static RequestType _parseMethod(String? value) {
    switch (value?.toUpperCase()) {
      case 'POST':
        return RequestType.POST;
      case 'PUT':
        return RequestType.PUT;
      case 'DELETE':
        return RequestType.DELETE;
      case 'PATCH':
        return RequestType.PATCH;
      default:
        return RequestType.GET;
    }
  }

  static ContentType _parseContentType(String? value) {
    for (final item in ContentType.values) {
      if (item.name == value) return item;
    }
    return ContentType.json;
  }

  static ResponseType _parseResponseType(String? value) {
    for (final item in ResponseType.values) {
      if (item.name == value) return item;
    }
    return ResponseType.json;
  }
}

/// Outcome of replaying a single [QueuedRequest].
class OfflineQueueResult {
  OfflineQueueResult({
    required this.request,
    required this.succeeded,
    this.data,
    this.error,
    DateTime? replayedAt,
  }) : replayedAt = replayedAt ?? DateTime.now();

  final QueuedRequest request;
  final bool succeeded;
  final dynamic data;
  final String? error;
  final DateTime replayedAt;
}

/// Optional persistence callback to save serialized queued requests.
typedef OfflineQueueSaver = Future<void> Function(
  List<Map<String, dynamic>> items,
);

/// Optional persistence callback to load serialized queued requests.
typedef OfflineQueueLoader = Future<List<Map<String, dynamic>>> Function();

/// Optional callback invoked each time a queued request finishes replaying.
typedef OfflineQueueReplayCallback = void Function(OfflineQueueResult result);

/// Internal executor used by [OfflineQueue] to replay a [QueuedRequest].
typedef OfflineRequestExecutor = Future<
        ({
          bool succeeded,
          dynamic data,
          String? error,
          bool isNetworkFailure,
        })>
    Function(QueuedRequest request);
