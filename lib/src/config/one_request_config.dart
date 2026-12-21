import '../cache/request_cache.dart';
import '../model/request_exception.dart';

typedef ErrorHandler = String Function(
    Map<String, dynamic> errorBody, int? statusCode, String? url);
typedef ErrorLogger = void Function(Object error, StackTrace? stackTrace);

/// Mutable global configuration backing [OneRequest].
class OneRequestConfig {
  String? baseUrl;
  Map<String, String>? globalHeaders;

  // Global overlay settings
  bool globalLoaderEnabled = true;
  bool globalErrorOverlayEnabled = true;
  bool globalSuccessOverlayEnabled = true;

  // Global logger settings (off by default)
  bool loggerEnabled = false;
  bool errorLoggerEnabled = false;
  bool responseLoggerEnabled = false;

  // Error formatting
  bool sanitizeErrorMessages = true;
  int maxErrorMessageLength = 220;
  bool showStatusCodeInError = false;

  // Request defaults
  int defaultTimeoutSeconds = 60;
  int defaultMaxRetries = 0;
  Duration defaultRetryDelay = const Duration(seconds: 1);
  int defaultMaxRedirects = 1;
  bool defaultUseCache = false;
  Duration? defaultCacheTtl;
  CacheStrategy defaultCacheStrategy = CacheStrategy.cacheFirst;
  bool defaultDeduplicateInFlight = false;

  // Auth / loading / error callbacks
  String authHeaderName = 'Authorization';
  bool loadingConfigured = false;
  ErrorHandler? customErrorHandler = RestErrorParser.handler;
  ErrorLogger? customLogger;

  void updateLoggerEnabled() {
    loggerEnabled = errorLoggerEnabled || responseLoggerEnabled;
  }

  void reset() {
    baseUrl = null;
    globalHeaders = null;
    loadingConfigured = false;
    globalLoaderEnabled = true;
    globalErrorOverlayEnabled = true;
    globalSuccessOverlayEnabled = true;
    loggerEnabled = false;
    errorLoggerEnabled = false;
    responseLoggerEnabled = false;
    sanitizeErrorMessages = true;
    maxErrorMessageLength = 220;
    showStatusCodeInError = false;
    defaultTimeoutSeconds = 60;
    defaultMaxRetries = 0;
    defaultRetryDelay = const Duration(seconds: 1);
    defaultMaxRedirects = 1;
    defaultUseCache = false;
    defaultCacheTtl = null;
    defaultCacheStrategy = CacheStrategy.cacheFirst;
    defaultDeduplicateInFlight = false;
    authHeaderName = 'Authorization';
  }
}
