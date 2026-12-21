import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

/// Colored console logger for [OneRequest] HTTP traffic.
class RequestLogger {
  RequestLogger._();

  static final Logger logger = Logger('OneRequest');

  static const String _reset = '\x1B[0m';
  static const String _bold = '\x1B[1m';
  static const String _red = '\x1B[31m';
  static const String _green = '\x1B[32m';
  static const String _yellow = '\x1B[33m';
  static const String _blue = '\x1B[34m';
  static const String _magenta = '\x1B[35m';
  static const String _cyan = '\x1B[36m';
  static const String _gray = '\x1B[90m';
  static const String _white = '\x1B[37m';

  static Map<String, String> maskSensitiveHeaders(
    Map<String, String> headers, {
    required String authHeaderName,
  }) {
    final Map<String, String> masked = Map<String, String>.from(headers);
    final sensitive = <String>{
      'authorization',
      'cookie',
      'set-cookie',
      authHeaderName.toLowerCase(),
    };
    for (final key in masked.keys.toList()) {
      if (!sensitive.contains(key.toLowerCase())) continue;
      final value = masked[key]!;
      masked[key] = value.length > 12 ? '${value.substring(0, 8)}...' : '***';
    }
    return masked;
  }

  static void logRequest({
    required bool enabled,
    required String authHeaderName,
    required String method,
    required String url,
    Map<String, String>? headers,
    Map<String, dynamic>? queryParameters,
    Map<String, dynamic>? body,
    bool formData = false,
  }) {
    if (!enabled) return;

    final StringBuffer buffer = StringBuffer();
    buffer.writeln(
        '$_cyan━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━$_reset');
    buffer.writeln(
        '$_bold$_blue📤 ONE_REQUEST:$_reset $_bold$_white$method$_reset $_cyan$url$_reset');
    buffer.writeln(
        '$_cyan━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━$_reset');

    if (queryParameters != null && queryParameters.isNotEmpty) {
      buffer.writeln('$_yellow📋 Query Parameters:$_reset');
      queryParameters.forEach((key, value) {
        buffer.writeln('$_gray   $key:$_reset $_white$value$_reset');
      });
    }

    if (headers != null && headers.isNotEmpty) {
      final maskedHeaders =
          maskSensitiveHeaders(headers, authHeaderName: authHeaderName);
      buffer.writeln('$_yellow📨 Headers:$_reset');
      maskedHeaders.forEach((key, value) {
        buffer.writeln('$_gray   $key:$_reset $_white$value$_reset');
      });
    }

    if (body != null && body.isNotEmpty) {
      buffer.writeln('$_yellow📦 Request Body:$_reset');
      if (formData) {
        buffer.writeln('$_gray   [FormData] ${body.length} fields$_reset');
      } else {
        final String bodyStr = body.toString();
        if (bodyStr.length > 500) {
          buffer.writeln(
              '$_gray   ${bodyStr.substring(0, 500)}... (truncated)$_reset');
        } else {
          buffer.writeln('$_gray   $bodyStr$_reset');
        }
      }
    }
    buffer.writeln(
        '$_cyan━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━$_reset');

    debugPrint(buffer.toString());
  }

  static void logResponse({
    required bool enabled,
    required int? statusCode,
    required String? statusMessage,
    dynamic data,
    required String url,
    required Duration duration,
  }) {
    if (!enabled) return;
    if (statusCode != null && statusCode >= 400) return;

    String statusColor = _green;
    String statusIcon = '✅';
    if (statusCode != null && statusCode >= 300 && statusCode < 400) {
      statusColor = _yellow;
      statusIcon = '⚠️';
    }

    final StringBuffer buffer = StringBuffer();
    buffer.writeln(
        '$_cyan━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━$_reset');
    buffer.writeln(
        '$_bold$_green📥 ONE_REQUEST RESPONSE:$_reset $_cyan$url$_reset');
    buffer.writeln(
        '$_cyan━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━$_reset');
    buffer.writeln(
        '$_magenta⏱️  Duration:$_reset $_white${duration.inMilliseconds}ms$_reset');
    buffer.writeln(
        '$_magenta📊 Status:$_reset $statusColor$statusIcon $statusCode${statusMessage != null ? ' $statusMessage' : ''}$_reset');

    if (data != null) {
      buffer.writeln('$_yellow📦 Response Data:$_reset');
      String formattedData = '';
      try {
        if (data is Map || data is List) {
          const encoder = JsonEncoder.withIndent('  ');
          formattedData = encoder.convert(data);
        } else if (data is String) {
          try {
            final dynamic decoded = jsonDecode(data);
            const encoder = JsonEncoder.withIndent('  ');
            formattedData = encoder.convert(decoded);
          } catch (_) {
            formattedData = data;
          }
        } else {
          formattedData = data.toString();
        }
      } catch (_) {
        formattedData = data.toString();
      }

      debugPrint(buffer.toString());
      buffer.clear();

      for (final line in formattedData.split('\n')) {
        debugPrint('$_gray   $line$_reset');
      }

      debugPrint(
          '$_cyan━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━$_reset');
    } else {
      buffer.writeln('$_gray   (empty response)$_reset');
      buffer.writeln(
          '$_cyan━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━$_reset');
      debugPrint(buffer.toString());
    }
  }

  static void logError({
    required bool enabled,
    required String error,
    required String url,
    int? statusCode,
  }) {
    if (!enabled) return;

    final StringBuffer buffer = StringBuffer();
    buffer.writeln(
        '$_cyan━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━$_reset');
    buffer.writeln('$_bold$_red❌ ONE_REQUEST ERROR:$_reset $_cyan$url$_reset');
    buffer.writeln(
        '$_cyan━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━$_reset');
    if (statusCode != null) {
      buffer.writeln('$_yellow📊 Status Code:$_reset $_red$statusCode$_reset');
    }
    buffer.writeln('$_red💥 Error:$_reset $_white$error$_reset');
    buffer.writeln(
        '$_cyan━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━$_reset');

    debugPrint(buffer.toString());
  }

  static void logWarning({
    required bool enabled,
    required String message,
    required String url,
  }) {
    if (!enabled) return;
    debugPrint(
        '$_yellow⚠️  WARNING:$_reset $_cyan$url$_reset\n$_yellow   $message$_reset');
  }

  static void logInfo({
    required bool enabled,
    required String message,
    String? url,
  }) {
    if (!enabled) return;
    final formattedMessage = url != null
        ? '$_blueℹ️  INFO:$_reset $_cyan$url$_reset\n$_blue   $message$_reset'
        : '$_blueℹ️  INFO:$_reset\n$_blue   $message$_reset';
    debugPrint(formattedMessage);
  }
}
