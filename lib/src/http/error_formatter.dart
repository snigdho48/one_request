import '../model/request_exception.dart';

/// Shared pure helpers for error formatting, header lookups, and exception
/// construction.
String finalizeErrorMessage(
  String message, {
  required bool sanitizeErrorMessages,
  required int maxErrorMessageLength,
  required bool showStatusCodeInError,
  int? statusCode,
}) {
  String sanitized = message.trim();
  if (sanitized.isEmpty) {
    sanitized = 'An unexpected error occurred.';
  }

  if (sanitizeErrorMessages) {
    sanitized = sanitized
        .replaceFirst(RegExp(r'^DioException(?:\s*\[[^\]]+\])?:\s*'), '')
        .replaceAll(RegExp(r'\s+'), ' ');
    if (sanitized.contains('\n')) {
      sanitized = sanitized.split('\n').first.trim();
    }
  }

  if (sanitized.length > maxErrorMessageLength) {
    sanitized = '${sanitized.substring(0, maxErrorMessageLength)}...';
  }

  if (showStatusCodeInError && statusCode != null) {
    sanitized = '[$statusCode] $sanitized';
  }
  return sanitized;
}

Map<String, dynamic>? asStringKeyedMap(dynamic data) {
  if (data is Map<String, dynamic>) return data;
  if (data is Map) return Map<String, dynamic>.from(data);
  return null;
}

String? headerValue(Map<String, String> headers, String name) {
  final target = name.toLowerCase();
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == target) return entry.value;
  }
  return null;
}

bool isTransientError(String? message) {
  if (message == null) return false;
  final text = message.toLowerCase();
  return text.contains('timeout') ||
      text.contains('timedout') ||
      text.contains('connection') ||
      text.contains('network') ||
      text.contains('socket') ||
      text.contains('unable to connect');
}

RequestException exceptionFromFailure(
  String message, {
  String? url,
  int? statusCode,
  dynamic body,
  String? code,
}) {
  final map = asStringKeyedMap(body);
  if (map != null) {
    final parsed = RequestException.fromBody(
      map,
      statusCode: statusCode,
      url: url,
      fallback: message,
    );
    return RequestException(
      message,
      code: code ?? parsed.code ?? map['code']?.toString(),
      data: parsed.data,
      statusCode: statusCode,
      url: url,
    );
  }
  final fromText = RequestException.fromClient(
    message,
    statusCode: statusCode,
    url: url,
  );
  return RequestException(
    message,
    code: code ?? fromText.code,
    data: fromText.data,
    statusCode: statusCode,
    url: url,
  );
}
