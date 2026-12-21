import 'dart:async';
import 'dart:core';

import 'package:dart_either/dart_either.dart';
import 'package:dio/dio.dart' as dio;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:logging/logging.dart';

import 'auth/auth_interceptor.dart';
import 'cache/request_cache.dart';
import 'cancellation/request_cancellation.dart';
import 'config/one_request_config.dart';
import 'connectivity/connectivity_notice_host.dart';
import 'connectivity/connectivity_watch.dart';
import 'http/error_formatter.dart';
import 'logging/request_logger.dart';
import 'model/error.dart';
import 'model/request_exception.dart';
import 'offline/offline_queue.dart';
import 'offline/offline_queue_types.dart';
import 'platform/io_types.dart';
import 'resolve_url.dart';
import 'resourses/types.dart';
import 'resourses/utils.dart';
import 'socket/one_socket.dart';
import 'sse/one_sse.dart';
import 'sse/sse_types.dart';

export 'config/one_request_config.dart' show ErrorHandler, ErrorLogger;

class _HttpOutcome<T> {
  _HttpOutcome.success(this.data)
      : error = null,
        exception = null,
        statusCode = null,
        url = null,
        isNetworkFailure = false;

  _HttpOutcome.failure({
    required this.error,
    this.exception,
    this.statusCode,
    this.url,
    this.isNetworkFailure = false,
  }) : data = null;

  final T? data;
  final String? error;
  final RequestException? exception;
  final int? statusCode;
  final String? url;
  final bool isNetworkFailure;

  bool get isFailure => error != null;

  Either<String, T> toEither() =>
      isFailure ? Left<String, T>(error!) : Right<String, T>(data as T);
}

// ignore: camel_case_types
class OneRequest {
  /// Optional per-service client. Omit [baseUrl] / [headers] to use
  /// [configure]. One app can hold many instances (shop API, chat API, …).
  OneRequest({
    this.baseUrl,
    this.headers,
  }) {
    _ensureOfflineExecutor();
  }

  /// Per-instance HTTP / relative-socket prefix. null -> [configure] baseUrl.
  final String? baseUrl;

  /// Per-instance headers. Merged after [configure] headers, before per-call.
  final Map<String, String>? headers;

  static final OneRequestConfig _config = OneRequestConfig();
  static final RequestCache _cache = RequestCache();
  static final RequestCancellationRegistry _cancellation =
      RequestCancellationRegistry();
  static final dio.Dio _dio = dio.Dio();
  static AuthInterceptor? _authInterceptor;
  static final List<dio.Interceptor> _attachedGlobalInterceptors =
      <dio.Interceptor>[];
  static bool _offlineExecutorAttached = false;

  String? get _effectiveBaseUrl => baseUrl ?? _config.baseUrl;

  Map<String, String> get _effectiveHeaders => <String, String>{
        if (_config.globalHeaders != null) ..._config.globalHeaders!,
        if (headers != null) ...headers!,
      };

  /// Shared Dio client. Prefer [send]/[request]/[setAuth] over using this directly.
  static dio.Dio get client => _dio;

  static void _ensureOfflineExecutor() {
    if (_offlineExecutorAttached) return;
    _offlineExecutorAttached = true;
    OfflineQueue.instance.attachExecutor((QueuedRequest req) async {
      final outcome = await OneRequest()._httpequest<dynamic>(
        url: req.url,
        method: req.method,
        body: req.body,
        queryParameters: req.queryParameters,
        header: req.header,
        contentType: req.contentType,
        responsetype: req.responseType,
        innderData: req.innerData,
        loader: false,
        resultOverlay: false,
        queueIfOffline: false,
      );
      return (
        succeeded: !outcome.isFailure,
        data: outcome.data,
        error: outcome.error,
        isNetworkFailure: outcome.isNetworkFailure,
      );
    });
  }

  /// Configure global options for all requests. Every argument is optional;
  /// omit a field to leave the current value unchanged. Overlays, logging,
  /// retries, cache, WebSocket, SSE, connectivity, and offline queue can all
  /// be turned off from the consuming app.
  static void configure({
    String? baseUrl,
    Map<String, String>? headers,
    List<dio.Interceptor>? interceptors,
    bool? enableLoader,
    bool? enableErrorOverlay,
    bool? enableSuccessOverlay,
    bool? enableLogger,
    bool? enableErrorLogger,
    bool? enableResponseLogger,
    bool? sanitizeErrorMessages,
    int? maxErrorMessageLength,
    bool? showStatusCodeInError,
    int? defaultTimeoutSeconds,
    int? defaultMaxRetries,
    Duration? defaultRetryDelay,
    int? defaultMaxRedirects,
    bool? defaultUseCache,
    Duration? defaultCacheTtl,
    int? maxCacheEntries,
    CacheStrategy? defaultCacheStrategy,
    bool? enableWebSocket,
    bool? wsAutoReconnect,
    bool? wsEncodeJson,
    bool? wsDecodeJson,
    int? wsMaxReconnectAttempts,
    Duration? wsReconnectDelay,
    bool? enableSse,
    bool? sseAutoReconnect,
    Duration? sseReconnectDelay,
    int? sseMaxReconnectAttempts,
    bool? sseDecodeJson,
    bool? enableConnectivity,
    ConnectivityUi? connectivityUi,
    bool? showOfflineNotice,
    bool? showOnlineNotice,
    String? offlineMessage,
    String? onlineMessage,
    Duration? connectivityNoticeDuration,
    bool? enableOfflineQueue,
    int? offlineQueueMaxSize,
    bool? offlineQueueAutoReplay,
  }) {
    _ensureOfflineExecutor();
    if (baseUrl != null) {
      _config.baseUrl = baseUrl;
    }
    if (headers != null) {
      _config.globalHeaders = headers;
    }
    if (interceptors != null) {
      for (final interceptor in _attachedGlobalInterceptors) {
        _dio.interceptors.remove(interceptor);
      }
      _attachedGlobalInterceptors.clear();
      for (final interceptor in interceptors) {
        if (!_dio.interceptors.contains(interceptor)) {
          _dio.interceptors.add(interceptor);
          _attachedGlobalInterceptors.add(interceptor);
        }
      }
    }
    if (enableLoader != null) {
      _config.globalLoaderEnabled = enableLoader;
    }
    if (enableErrorOverlay != null) {
      _config.globalErrorOverlayEnabled = enableErrorOverlay;
    }
    if (enableSuccessOverlay != null) {
      _config.globalSuccessOverlayEnabled = enableSuccessOverlay;
    }
    if (enableLogger != null) {
      _config.errorLoggerEnabled = enableLogger;
      _config.responseLoggerEnabled = enableLogger;
    }
    if (enableErrorLogger != null) {
      _config.errorLoggerEnabled = enableErrorLogger;
    }
    if (enableResponseLogger != null) {
      _config.responseLoggerEnabled = enableResponseLogger;
    }
    if (sanitizeErrorMessages != null) {
      _config.sanitizeErrorMessages = sanitizeErrorMessages;
    }
    if (maxErrorMessageLength != null && maxErrorMessageLength > 0) {
      _config.maxErrorMessageLength = maxErrorMessageLength;
    }
    if (showStatusCodeInError != null) {
      _config.showStatusCodeInError = showStatusCodeInError;
    }
    if (defaultTimeoutSeconds != null && defaultTimeoutSeconds > 0) {
      _config.defaultTimeoutSeconds = defaultTimeoutSeconds;
    }
    if (defaultMaxRetries != null && defaultMaxRetries >= 0) {
      _config.defaultMaxRetries = defaultMaxRetries;
    }
    if (defaultRetryDelay != null) {
      _config.defaultRetryDelay = defaultRetryDelay;
    }
    if (defaultMaxRedirects != null && defaultMaxRedirects > 0) {
      _config.defaultMaxRedirects = defaultMaxRedirects;
    }
    if (defaultUseCache != null) {
      _config.defaultUseCache = defaultUseCache;
    }
    if (defaultCacheTtl != null) {
      _config.defaultCacheTtl = defaultCacheTtl;
    }
    if (maxCacheEntries != null && maxCacheEntries > 0) {
      _cache.maxEntries = maxCacheEntries;
    }
    if (defaultCacheStrategy != null) {
      _config.defaultCacheStrategy = defaultCacheStrategy;
    }
    if (enableWebSocket != null) {
      OneSocket.setEnabled(enableWebSocket);
    }
    OneSocket.configureDefaults(
      autoReconnect: wsAutoReconnect,
      encodeJson: wsEncodeJson,
      decodeJson: wsDecodeJson,
      maxReconnectAttempts: wsMaxReconnectAttempts,
      reconnectDelay: wsReconnectDelay,
    );
    if (enableSse != null) {
      OneSse.setEnabled(enableSse);
    }
    OneSse.configureDefaults(
      autoReconnect: sseAutoReconnect,
      decodeJson: sseDecodeJson,
      maxReconnectAttempts: sseMaxReconnectAttempts,
      reconnectDelay: sseReconnectDelay,
    );
    if (enableConnectivity != null ||
        connectivityUi != null ||
        showOfflineNotice != null ||
        showOnlineNotice != null ||
        offlineMessage != null ||
        onlineMessage != null ||
        connectivityNoticeDuration != null) {
      ConnectivityWatch.configure(
        enabled: enableConnectivity,
        ui: connectivityUi,
        showOffline: showOfflineNotice,
        showOnline: showOnlineNotice,
        offlineMessage: offlineMessage,
        onlineMessage: onlineMessage,
        noticeDuration: connectivityNoticeDuration,
      );
    }
    if (enableOfflineQueue != null ||
        offlineQueueMaxSize != null ||
        offlineQueueAutoReplay != null) {
      OfflineQueue.instance.configure(
        enabled: enableOfflineQueue,
        maxQueueSize: offlineQueueMaxSize,
        autoReplay: offlineQueueAutoReplay,
      );
    }
    _config.updateLoggerEnabled();
  }

  /// Set global overlay settings.
  static void setOverlaySettings({
    bool? enableLoader,
    bool? enableErrorOverlay,
    bool? enableSuccessOverlay,
  }) {
    if (enableLoader != null) {
      _config.globalLoaderEnabled = enableLoader;
    }
    if (enableErrorOverlay != null) {
      _config.globalErrorOverlayEnabled = enableErrorOverlay;
    }
    if (enableSuccessOverlay != null) {
      _config.globalSuccessOverlayEnabled = enableSuccessOverlay;
    }
  }

  /// Get current overlay and feature toggle settings.
  static Map<String, bool> getOverlaySettings() {
    return {
      'loader': _config.globalLoaderEnabled,
      'errorOverlay': _config.globalErrorOverlayEnabled,
      'successOverlay': _config.globalSuccessOverlayEnabled,
      'logger': _config.loggerEnabled,
      'errorLogger': _config.errorLoggerEnabled,
      'responseLogger': _config.responseLoggerEnabled,
      'sanitizeErrorMessages': _config.sanitizeErrorMessages,
      'showStatusCodeInError': _config.showStatusCodeInError,
      'defaultUseCache': _config.defaultUseCache,
      'webSocket': OneSocket.isEnabled,
      'sse': OneSse.isEnabled,
      'connectivity': ConnectivityWatch.isEnabled,
      'offlineQueue': OfflineQueue.instance.isEnabled,
    };
  }

  /// Enable or disable logger globally (enables both error and response logging).
  static void setLoggerEnabled(bool enabled) {
    _config.errorLoggerEnabled = enabled;
    _config.responseLoggerEnabled = enabled;
    _config.updateLoggerEnabled();
  }

  /// Enable or disable error logger.
  static void setErrorLoggerEnabled(bool enabled) {
    _config.errorLoggerEnabled = enabled;
    _config.updateLoggerEnabled();
  }

  /// Enable or disable response logger.
  static void setResponseLoggerEnabled(bool enabled) {
    _config.responseLoggerEnabled = enabled;
    _config.updateLoggerEnabled();
  }

  /// Check if logger is enabled (any type).
  static bool isLoggerEnabled() => _config.loggerEnabled;

  /// Check if error logger is enabled.
  static bool isErrorLoggerEnabled() => _config.errorLoggerEnabled;

  /// Check if response logger is enabled.
  static bool isResponseLoggerEnabled() => _config.responseLoggerEnabled;

  /// Get the logger instance for custom logging.
  static Logger get logger => RequestLogger.logger;

  /// Reset global configuration.
  static void resetConfig() {
    for (final interceptor in _attachedGlobalInterceptors) {
      _dio.interceptors.remove(interceptor);
    }
    _attachedGlobalInterceptors.clear();
    _config.reset();
    _cache.reset();
    _cancellation.clear();
    OneSocket.resetConfig();
    OneSse.resetConfig();
    ConnectivityWatch.resetConfig();
    OfflineQueue.instance.resetConfig();
    clearAuth();
  }

  // ---------------------------------------------------------------------------
  // Request cancellation helpers
  // ---------------------------------------------------------------------------

  /// Cancel all active requests registered under [key].
  static void cancel(String key, [Object? reason]) =>
      _cancellation.cancel(key, reason);

  /// Cancel every active keyed request.
  static void cancelAll([Object? reason]) => _cancellation.cancelAll(reason);

  /// Whether at least one request is currently in flight for [key].
  static bool hasActiveRequest(String key) => _cancellation.hasActive(key);

  /// Unmodifiable set of all currently active request keys.
  static Set<String> get activeRequestKeys => _cancellation.activeKeys;

  // ---------------------------------------------------------------------------
  // WebSocket helpers
  // ---------------------------------------------------------------------------

  /// Optional WebSocket. Each call returns a new [OneSocket] — hold as many
  /// as you need, on any host. Disable with [configure] enableWebSocket: false.
  static OneSocket socket({
    required String url,
    String? baseUrl,
    Map<String, String>? headers,
    Iterable<String>? protocols,
    Duration? pingInterval,
    Duration? connectTimeout,
    bool? autoReconnect,
    int? maxReconnectAttempts,
    Duration? reconnectDelay,
    bool? encodeJson,
    bool? decodeJson,
    void Function(dynamic message)? onMessage,
    void Function(SocketState state)? onState,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) {
    return OneRequest(baseUrl: baseUrl).openSocket(
      url: url,
      baseUrl: baseUrl,
      headers: headers,
      protocols: protocols,
      pingInterval: pingInterval,
      connectTimeout: connectTimeout,
      autoReconnect: autoReconnect,
      maxReconnectAttempts: maxReconnectAttempts,
      reconnectDelay: reconnectDelay,
      encodeJson: encodeJson,
      decodeJson: decodeJson,
      onMessage: onMessage,
      onState: onState,
      onError: onError,
    );
  }

  /// Same as [socket], using this instance's [baseUrl] / [headers].
  OneSocket openSocket({
    required String url,
    String? baseUrl,
    Map<String, String>? headers,
    Iterable<String>? protocols,
    Duration? pingInterval,
    Duration? connectTimeout,
    bool? autoReconnect,
    int? maxReconnectAttempts,
    Duration? reconnectDelay,
    bool? encodeJson,
    bool? decodeJson,
    void Function(dynamic message)? onMessage,
    void Function(SocketState state)? onState,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) {
    return OneSocket.connect(
      url: url,
      baseUrl: baseUrl ?? _effectiveBaseUrl,
      headers: headers,
      globalHeaders: _effectiveHeaders.isEmpty ? null : _effectiveHeaders,
      protocols: protocols,
      pingInterval: pingInterval,
      connectTimeout: connectTimeout,
      autoReconnect: autoReconnect,
      maxReconnectAttempts: maxReconnectAttempts,
      reconnectDelay: reconnectDelay,
      encodeJson: encodeJson,
      decodeJson: decodeJson,
      onMessage: onMessage,
      onState: onState,
      onError: onError,
    );
  }

  static bool isWebSocketEnabled() => OneSocket.isEnabled;

  // ---------------------------------------------------------------------------
  // Server-Sent Events (SSE) helpers
  // ---------------------------------------------------------------------------

  /// Optional Server-Sent Events stream. Supports GET and POST (with [body],
  /// e.g. for AI/LLM streaming). Disable with [configure] enableSse: false.
  static OneSse sse({
    required String url,
    String? baseUrl,
    RequestType method = RequestType.GET,
    Map<String, dynamic>? body,
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    Duration? connectTimeout,
    bool? autoReconnect,
    int? maxReconnectAttempts,
    Duration? reconnectDelay,
    bool? decodeJson,
    String? lastEventId,
    void Function(SseEvent event)? onEvent,
    void Function(SseState state)? onState,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) {
    return OneRequest(baseUrl: baseUrl).openSse(
      url: url,
      baseUrl: baseUrl,
      method: method,
      body: body,
      queryParameters: queryParameters,
      headers: headers,
      connectTimeout: connectTimeout,
      autoReconnect: autoReconnect,
      maxReconnectAttempts: maxReconnectAttempts,
      reconnectDelay: reconnectDelay,
      decodeJson: decodeJson,
      lastEventId: lastEventId,
      onEvent: onEvent,
      onState: onState,
      onError: onError,
    );
  }

  /// Same as [sse], using this instance's [baseUrl] / [headers].
  OneSse openSse({
    required String url,
    String? baseUrl,
    RequestType method = RequestType.GET,
    Map<String, dynamic>? body,
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    Duration? connectTimeout,
    bool? autoReconnect,
    int? maxReconnectAttempts,
    Duration? reconnectDelay,
    bool? decodeJson,
    String? lastEventId,
    void Function(SseEvent event)? onEvent,
    void Function(SseState state)? onState,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) {
    return OneSse.connect(
      url: url,
      baseUrl: baseUrl ?? _effectiveBaseUrl,
      method: method,
      body: body,
      queryParameters: queryParameters,
      headers: headers,
      globalHeaders: _effectiveHeaders.isEmpty ? null : _effectiveHeaders,
      connectTimeout: connectTimeout,
      autoReconnect: autoReconnect,
      maxReconnectAttempts: maxReconnectAttempts,
      reconnectDelay: reconnectDelay,
      decodeJson: decodeJson,
      lastEventId: lastEventId,
      client: _dio,
      onEvent: onEvent,
      onState: onState,
      onError: onError,
    );
  }

  static bool isSseEnabled() => OneSse.isEnabled;

  // ---------------------------------------------------------------------------
  // Connectivity helpers
  // ---------------------------------------------------------------------------

  /// Opt into connectivity notices. Off until you call this or
  /// [configure] with enableConnectivity: true.
  static void setConnectivity({
    bool enabled = true,
    ConnectivityUi? ui,
    bool? showOffline,
    bool? showOnline,
    String? offlineMessage,
    String? onlineMessage,
    Duration? noticeDuration,
    ConnectivityBuilder? builder,
    ConnectivityChanged? onChanged,
    bool clearBuilder = false,
    bool clearOnChanged = false,
  }) {
    ConnectivityWatch.configure(
      enabled: enabled,
      ui: ui,
      showOffline: showOffline,
      showOnline: showOnline,
      offlineMessage: offlineMessage,
      onlineMessage: onlineMessage,
      noticeDuration: noticeDuration,
      builder: builder,
      onChanged: onChanged,
      clearBuilder: clearBuilder,
      clearOnChanged: clearOnChanged,
    );
  }

  /// Stop watching and drop custom builders / callbacks.
  static void clearConnectivity() => ConnectivityWatch.disable();

  static bool isConnectivityEnabled() => ConnectivityWatch.isEnabled;

  static ConnectivityUi get connectivityUi => ConnectivityWatch.ui;

  static ConnectivityStatus get connectivityStatus =>
      ConnectivityWatch.instance.status;

  static Stream<ConnectivityStatus> get connectivity =>
      ConnectivityWatch.instance.statuses;

  static Future<ConnectivityStatus> checkConnectivity() =>
      ConnectivityWatch.instance.checkOnce();

  /// Use when you skip [wrap] but still want the default connectivity overlay.
  static Widget connectivityOverlay({required Widget child}) =>
      ConnectivityNoticeHost(child: child);

  // ---------------------------------------------------------------------------
  // Offline request queue helpers
  // ---------------------------------------------------------------------------

  /// Configure and opt into the offline request queue. Off by default.
  static void setOfflineQueue({
    bool enabled = true,
    int? maxQueueSize,
    bool? autoReplay,
    OfflineQueueSaver? saver,
    OfflineQueueLoader? loader,
    OfflineQueueReplayCallback? onReplayed,
    bool clearSaver = false,
    bool clearLoader = false,
    bool clearOnReplayed = false,
  }) {
    _ensureOfflineExecutor();
    OfflineQueue.instance.configure(
      enabled: enabled,
      maxQueueSize: maxQueueSize,
      autoReplay: autoReplay,
      saver: saver,
      loader: loader,
      onReplayed: onReplayed,
      clearSaver: clearSaver,
      clearLoader: clearLoader,
      clearOnReplayed: clearOnReplayed,
    );
  }

  /// Load persisted requests via the configured [OfflineQueueLoader].
  static Future<void> loadOfflineQueue() {
    _ensureOfflineExecutor();
    return OfflineQueue.instance.loadFromStorage();
  }

  /// Clear all pending requests from the offline queue.
  static Future<void> clearOfflineQueue() => OfflineQueue.instance.clear();

  /// Manually replay all pending requests in FIFO order.
  static Future<List<OfflineQueueResult>> flushOfflineQueue() {
    _ensureOfflineExecutor();
    return OfflineQueue.instance.flush();
  }

  /// Number of pending requests currently in the offline queue.
  static int get offlineQueueLength => OfflineQueue.instance.length;

  /// Unmodifiable snapshot of pending requests in the offline queue.
  static List<QueuedRequest> get offlineQueueItems =>
      OfflineQueue.instance.pending;

  /// Stream of results emitted as queued requests are replayed.
  static Stream<OfflineQueueResult> get offlineQueueStream =>
      OfflineQueue.instance.results;

  static bool isOfflineQueueEnabled() => OfflineQueue.instance.isEnabled;

  // ---------------------------------------------------------------------------
  // Loading / overlay helpers
  // ---------------------------------------------------------------------------

  static Future<void>? get dismissLoading => LoadingStuff.loadingDismiss();
  static TransitionBuilder get initLoading => wrap();

  /// Composes EasyLoading with an extra overlay (GetMaterialApp, banners, etc).
  /// Optional — skip this and use your own builder if you do not want EasyLoading.
  static TransitionBuilder wrap([TransitionBuilder? overlay]) {
    _ensureLoadingConfig();
    final loading = LoadingStuff.initLoading;
    return (context, child) {
      LoadingStuff.bindHostContext(context);
      Widget built = loading(context, child);
      if (overlay != null) {
        built = overlay(context, built);
      }
      return ConnectivityNoticeHost(child: built);
    };
  }

  static void _ensureLoadingConfig() {
    if (_config.loadingConfigured) return;
    loadingconfig();
  }

  /// Returns the loading function.
  static Future<void>? Function({
    String? status,
    Color? color,
    Widget? indicator,
    BuildContext? context,
  }) get loading => LoadingStuff.loading;

  /// Displays a loading widget with an optional status message, color, and indicator.
  static void loadingWidget({
    String? status,
    Color? color,
    Widget? indicator,
  }) =>
      LoadingStuff.loading(
        status: status,
        color: color,
        indicator: indicator,
      );

  /// Configures the loading widget appearance.
  static void loadingconfig({
    Widget? indicator,
    Color? progressColor,
    Color? backgroundColor,
    Color? indicatorColor,
    Color? textColor,
    Widget? success,
    Widget? error,
    Widget? info,
    double? radius,
    double? fontSize,
    double? progressWidth,
    double? indicatorSize,
    EdgeInsetsGeometry? contentPadding,
    EasyLoadingMaskType? maskType,
    Color? maskColor,
  }) {
    _config.loadingConfigured = true;
    LoadingStuff.configLoad(
      indicator: indicator,
      progressColor: progressColor,
      backgroundColor: backgroundColor,
      indicatorColor: indicatorColor,
      textColor: textColor,
      success: success,
      error: error,
      info: info,
      radius: radius,
      fontSize: fontSize,
      progressWidth: progressWidth,
      indicatorSize: indicatorSize,
      contentPadding: contentPadding,
      maskType: maskType,
      maskColor: maskColor,
    );
  }

  // ---------------------------------------------------------------------------
  // File upload helpers
  // ---------------------------------------------------------------------------

  dio.MultipartFile fileFromByte({required List<int> filebyte}) =>
      dio.MultipartFile.fromBytes(filebyte);

  dio.MultipartFile fileFormString({required String filestring}) =>
      dio.MultipartFile.fromString(filestring);

  /// Native (dart:io) only — Android, iOS, Windows, macOS, Linux.
  /// On web use [fileFromByte] or [fileFormString].
  dio.MultipartFile file({required File file, String? filename}) =>
      multipartFromFile(file, filename: filename);

  /// Native (dart:io) only. On web use [fileFromByte].
  Future<dio.MultipartFile> fileFromPath({
    required String path,
    String? filename,
  }) =>
      multipartFromPath(path, filename: filename);

  // ---------------------------------------------------------------------------
  // Auth & error handler configuration
  // ---------------------------------------------------------------------------

  /// Attach JWT access tokens and optional refresh-on-401.
  /// Optional — skip this and pass headers/interceptors from the app instead.
  static void setAuth({
    required TokenReader getAccessToken,
    TokenReader? getRefreshToken,
    TokenWriter? saveTokens,
    String refreshPath = '/auth/token/refresh/',
    List<String> skipPathContains = const ['/auth/token'],
    String headerName = 'Authorization',
    String headerPrefix = 'Bearer ',
    Future<void> Function()? onRefreshFailed,
  }) {
    clearAuth();
    _authInterceptor = AuthInterceptor(
      getAccessToken: getAccessToken,
      getRefreshToken: getRefreshToken,
      saveTokens: saveTokens,
      refreshPath: refreshPath,
      skipPathContains: skipPathContains,
      headerName: headerName,
      headerPrefix: headerPrefix,
      onRefreshFailed: onRefreshFailed,
      client: _dio,
    );
    _config.authHeaderName = headerName;
    _dio.interceptors.add(_authInterceptor!);
  }

  /// Remove the interceptor installed by [setAuth].
  static void clearAuth() {
    if (_authInterceptor != null) {
      _dio.interceptors.remove(_authInterceptor);
      _authInterceptor = null;
    }
    _config.authHeaderName = 'Authorization';
  }

  /// Current error handler, or null if the app cleared it.
  static ErrorHandler? get errorHandler => _config.customErrorHandler;

  /// Current error logger, or null if none is set.
  static ErrorLogger? get errorLogger => _config.customLogger;

  /// Replace only the pieces you pass. Omitted arguments stay as they are.
  static void setErrorHandler({
    ErrorHandler? handler,
    ErrorLogger? logger,
    bool clearHandler = false,
    bool clearLogger = false,
  }) {
    if (clearHandler) {
      _config.customErrorHandler = null;
    } else if (handler != null) {
      _config.customErrorHandler = handler;
    }
    if (clearLogger) {
      _config.customLogger = null;
    } else if (logger != null) {
      _config.customLogger = logger;
    }
  }

  /// Restore the built-in REST parser and clear the logger.
  static void resetErrorHandler() {
    _config.customErrorHandler = RestErrorParser.handler;
    _config.customLogger = null;
  }

  /// Turn off the custom parser and logger. Payload extraction still runs.
  static void clearErrorHandler() {
    _config.customErrorHandler = null;
    _config.customLogger = null;
  }

  // ---------------------------------------------------------------------------
  // Cache helpers
  // ---------------------------------------------------------------------------

  /// Clear the entire in-memory GET cache.
  static void clearCache() => _cache.clear();

  /// Invalidate cached entries for [url] (and optional [queryParameters]).
  ///
  /// Pass [headers] to target a specific auth/cookie variant, or omit [headers]
  /// to invalidate all variants for that URL and query.
  static void invalidateCache(
    String url, {
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
  }) {
    _cache.invalidate(
      url,
      baseUrl: _config.baseUrl,
      queryParameters: queryParameters,
      headers: headers,
      authHeaderName: _config.authHeaderName,
    );
  }

  /// Invalidate all cached entries whose URL starts with [prefix].
  static void invalidateCachePrefix(String prefix) {
    _cache.invalidatePrefix(prefix, baseUrl: _config.baseUrl);
  }

  // ---------------------------------------------------------------------------
  // HTTP request methods: send(), request(), batch()
  // ---------------------------------------------------------------------------

  /// Sends an HTTP request and returns an [Either] of error [String] (Left)
  /// or response data [T] (Right).
  Future<Either<String, T>> send<T extends Object?>({
    Map<String, dynamic>? body,
    Map<String, dynamic>? queryParameters,
    bool formData = false,
    ResponseType responsetype = ResponseType.json,
    required String url,
    required RequestType method,
    Map<String, String>? header,
    int? maxRedirects,
    ContentType contentType = ContentType.json,
    int? timeout,
    bool innderData = false,
    bool innerData = false,
    bool loader = true,
    bool resultOverlay = true,
    dio.CancelToken? cancelToken,
    String? cancelKey,
    bool cancelPrevious = false,
    List<dio.Interceptor>? interceptors,
    int? maxRetries,
    Duration? retryDelay,
    bool? useCache,
    CacheStrategy? cacheStrategy,
    Duration? cacheTtl,
    void Function(T data)? onCacheRevalidated,
    dio.ProgressCallback? onSendProgress,
    dio.ProgressCallback? onReceiveProgress,
    T Function(dynamic data)? parser,
    bool queueIfOffline = false,
  }) =>
      _httpequest<T>(
        body: body,
        queryParameters: queryParameters,
        url: url,
        formData: formData,
        method: method,
        header: header,
        maxRedirects: maxRedirects,
        timeout: timeout,
        responsetype: responsetype,
        contentType: contentType,
        innderData: innderData || innerData,
        unwrap: false,
        loader: loader,
        resultOverlay: resultOverlay,
        cancelToken: cancelToken,
        cancelKey: cancelKey,
        cancelPrevious: cancelPrevious,
        interceptors: interceptors,
        maxRetries: maxRetries,
        retryDelay: retryDelay,
        useCache: useCache,
        cacheStrategy: cacheStrategy,
        cacheTtl: cacheTtl,
        onCacheRevalidated: onCacheRevalidated,
        onSendProgress: onSendProgress,
        onReceiveProgress: onReceiveProgress,
        parser: parser,
        queueIfOffline: queueIfOffline,
      ).then((outcome) => outcome.toEither());

  /// Same as [send], but unwraps [Either]: returns [T] or throws [RequestException].
  Future<T> request<T extends Object?>({
    Map<String, dynamic>? body,
    Map<String, dynamic>? queryParameters,
    bool formData = false,
    ResponseType responsetype = ResponseType.json,
    required String url,
    required RequestType method,
    Map<String, String>? header,
    int? maxRedirects,
    ContentType contentType = ContentType.json,
    int? timeout,
    bool innderData = false,
    bool innerData = false,
    bool unwrap = false,
    bool loader = true,
    bool resultOverlay = true,
    dio.CancelToken? cancelToken,
    String? cancelKey,
    bool cancelPrevious = false,
    List<dio.Interceptor>? interceptors,
    int? maxRetries,
    Duration? retryDelay,
    bool? useCache,
    CacheStrategy? cacheStrategy,
    Duration? cacheTtl,
    void Function(T data)? onCacheRevalidated,
    dio.ProgressCallback? onSendProgress,
    dio.ProgressCallback? onReceiveProgress,
    T Function(dynamic data)? parser,
    bool queueIfOffline = false,
  }) async {
    final outcome = await _httpequest<T>(
      body: body,
      queryParameters: queryParameters,
      formData: formData,
      responsetype: responsetype,
      url: url,
      method: method,
      header: header,
      maxRedirects: maxRedirects,
      contentType: contentType,
      timeout: timeout,
      innderData: innderData || innerData,
      unwrap: unwrap,
      loader: loader,
      resultOverlay: resultOverlay,
      cancelToken: cancelToken,
      cancelKey: cancelKey,
      cancelPrevious: cancelPrevious,
      interceptors: interceptors,
      maxRetries: maxRetries,
      retryDelay: retryDelay,
      useCache: useCache,
      cacheStrategy: cacheStrategy,
      cacheTtl: cacheTtl,
      onCacheRevalidated: onCacheRevalidated,
      onSendProgress: onSendProgress,
      onReceiveProgress: onReceiveProgress,
      parser: parser,
      queueIfOffline: queueIfOffline,
    );
    if (outcome.isFailure) {
      throw outcome.exception ??
          RequestException.fromClient(
            outcome.error,
            statusCode: outcome.statusCode,
            url: outcome.url,
          );
    }
    return outcome.data as T;
  }

  /// Batch request support: send multiple requests in parallel.
  static Future<List<Either<String, T>>> batch<T extends Object?>(
    List<Map<String, dynamic>> requests, {
    int maxRetries = 0,
    Duration retryDelay = const Duration(seconds: 1),
    bool exponentialBackoff = false,
  }) async {
    Future<Either<String, T>> runWithRetry(Map<String, dynamic> params) async {
      int attempt = 0;
      Duration delay = retryDelay;
      final int itemRetries = (params['maxRetries'] as int?) ?? maxRetries;
      while (true) {
        try {
          final result = await OneRequest().send<T>(
            body: params['body'],
            queryParameters: params['queryParameters'],
            formData: params['formData'] ?? false,
            responsetype: params['responsetype'] ?? ResponseType.json,
            url: params['url'],
            method: params['method'],
            header: params['header'],
            maxRedirects: params['maxRedirects'],
            contentType: params['contentType'] ?? ContentType.json,
            timeout: params['timeout'],
            innderData: params['innderData'] ?? false,
            innerData: params['innerData'] ?? false,
            loader: params['loader'] ?? true,
            resultOverlay: params['resultOverlay'] ?? true,
            cancelToken: params['cancelToken'],
            cancelKey: params['cancelKey'] as String?,
            cancelPrevious: params['cancelPrevious'] == true,
            interceptors: params['interceptors'],
            maxRetries: itemRetries > 0 ? 0 : params['maxRetries'],
            retryDelay: params['retryDelay'] ?? retryDelay,
            useCache: params['useCache'],
            cacheStrategy: params['cacheStrategy'] as CacheStrategy?,
            cacheTtl: params['cacheTtl'] as Duration?,
            onCacheRevalidated:
                params['onCacheRevalidated'] as void Function(T data)?,
            onSendProgress: params['onSendProgress'] as dio.ProgressCallback?,
            onReceiveProgress:
                params['onReceiveProgress'] as dio.ProgressCallback?,
            parser: params['parser'] as T Function(dynamic data)?,
            queueIfOffline: params['queueIfOffline'] == true,
          );
          final errorText = result.leftOrNull();
          if (errorText == null ||
              attempt >= itemRetries ||
              !isTransientError(errorText)) {
            return result;
          }
        } catch (e) {
          if (attempt >= itemRetries) {
            return Left(e.toString());
          }
        }
        await Future.delayed(delay);
        attempt++;
        if (exponentialBackoff) {
          delay *= 2;
        }
      }
    }

    return Future.wait(requests.map(runWithRetry));
  }

  // ---------------------------------------------------------------------------
  // Internal HTTP pipeline
  // ---------------------------------------------------------------------------

  String _finalizeError(String message, {int? statusCode}) =>
      finalizeErrorMessage(
        message,
        sanitizeErrorMessages: _config.sanitizeErrorMessages,
        maxErrorMessageLength: _config.maxErrorMessageLength,
        showStatusCodeInError: _config.showStatusCodeInError,
        statusCode: statusCode,
      );

  _HttpOutcome<T> _transformData<T>(
    dynamic rawData, {
    required bool unwrap,
    required T Function(dynamic data)? parser,
    required String url,
    int? statusCode,
  }) {
    try {
      dynamic processed = rawData;
      if (unwrap) {
        processed = unwrapPayload(processed);
      }
      if (parser != null) {
        return _HttpOutcome.success(parser(processed));
      }
      return _HttpOutcome.success(processed as T);
    } catch (e, stack) {
      final msg = _finalizeError(
        'Failed to parse response: $e',
        statusCode: statusCode,
      );
      RequestLogger.logError(
        enabled: _config.errorLoggerEnabled,
        error: msg,
        url: url,
        statusCode: statusCode,
      );
      _config.customLogger?.call(e, stack);
      return _failure<T>(
        msg,
        url: url,
        statusCode: statusCode,
        code: 'PARSE_ERROR',
      );
    }
  }

  Future<_HttpOutcome<T>> _httpequest<T extends Object?>({
    Map<String, dynamic>? body,
    Map<String, dynamic>? queryParameters,
    bool formData = false,
    ResponseType responsetype = ResponseType.json,
    required String url,
    required RequestType method,
    Map<String, String>? header,
    int? maxRedirects,
    ContentType contentType = ContentType.json,
    int? timeout,
    dio.Options? options,
    bool innderData = false,
    bool unwrap = false,
    bool loader = true,
    bool resultOverlay = true,
    dio.CancelToken? cancelToken,
    String? cancelKey,
    bool cancelPrevious = false,
    List<dio.Interceptor>? interceptors,
    int? maxRetries,
    Duration? retryDelay,
    bool? useCache,
    CacheStrategy? cacheStrategy,
    Duration? cacheTtl,
    void Function(T data)? onCacheRevalidated,
    dio.ProgressCallback? onSendProgress,
    dio.ProgressCallback? onReceiveProgress,
    T Function(dynamic data)? parser,
    bool queueIfOffline = false,
  }) async {
    final int effectiveTimeout = timeout ?? _config.defaultTimeoutSeconds;
    final int effectiveMaxRetries = maxRetries ?? _config.defaultMaxRetries;
    final Duration effectiveRetryDelay =
        retryDelay ?? _config.defaultRetryDelay;
    final int effectiveMaxRedirects =
        maxRedirects ?? _config.defaultMaxRedirects;
    final bool effectiveUseCache = useCache ?? _config.defaultUseCache;
    final Duration? effectiveCacheTtl = cacheTtl ?? _config.defaultCacheTtl;

    final bool isGet = method == RequestType.GET;
    final CacheStrategy effectiveCacheStrategy = isGet
        ? (cacheStrategy ??
            (effectiveUseCache
                ? _config.defaultCacheStrategy
                : CacheStrategy.networkOnly))
        : CacheStrategy.networkOnly;

    url = resolveRequestUrl(url, baseUrl: _effectiveBaseUrl);

    // Merge: configure headers -> instance headers -> per-request (last wins)
    Map<String, String> finalHeaders = {
      ..._effectiveHeaders,
      if (header != null) ...header,
    };

    if (finalHeaders.isEmpty) {
      finalHeaders = {
        if (!formData) 'Content-Type': 'application/json',
        'Accept': 'application/json',
      };
    } else {
      if (!formData) {
        finalHeaders.putIfAbsent('Content-Type', () => 'application/json');
      }
      finalHeaders.putIfAbsent('Accept', () => 'application/json');
    }

    RequestLogger.logRequest(
      enabled: _config.loggerEnabled,
      authHeaderName: _config.authHeaderName,
      method: method.value,
      url: url,
      headers: finalHeaders,
      queryParameters: queryParameters,
      body: body,
      formData: formData,
    );

    // Cache key resolution for GET requests
    String? cacheKey;
    if (isGet && effectiveCacheStrategy != CacheStrategy.networkOnly) {
      final cacheHeaders = Map<String, String>.from(finalHeaders);
      if (_authInterceptor != null &&
          headerValue(cacheHeaders, _config.authHeaderName) == null) {
        final token = await _authInterceptor!.getAccessToken();
        if (token != null && token.isNotEmpty) {
          cacheHeaders[_config.authHeaderName] =
              '${_authInterceptor!.headerPrefix}$token';
        }
      }
      cacheKey = _cache.buildKey(
        url,
        queryParameters,
        cacheHeaders,
        authHeaderName: _config.authHeaderName,
      );
    }

    // Pre-network cache strategies
    if (isGet && cacheKey != null) {
      if (effectiveCacheStrategy == CacheStrategy.cacheFirst) {
        final hit = _cache.get(cacheKey, allowStale: false);
        if (hit != null) {
          return _transformData<T>(
            hit.value,
            unwrap: unwrap,
            parser: parser,
            url: url,
          );
        }
      } else if (effectiveCacheStrategy == CacheStrategy.cacheOnly) {
        final hit = _cache.get(cacheKey, allowStale: false);
        if (hit != null) {
          return _transformData<T>(
            hit.value,
            unwrap: unwrap,
            parser: parser,
            url: url,
          );
        }
        final msg = _finalizeError('No cached response available for $url');
        return _failure<T>(msg, url: url, code: 'CACHE_MISS');
      } else if (effectiveCacheStrategy == CacheStrategy.staleWhileRevalidate) {
        final hit = _cache.get(cacheKey, allowStale: true);
        if (hit != null) {
          final transformed = _transformData<T>(
            hit.value,
            unwrap: unwrap,
            parser: parser,
            url: url,
          );
          unawaited(
            _executeNetwork<T>(
              url: url,
              method: method,
              body: body,
              queryParameters: queryParameters,
              formData: formData,
              responsetype: responsetype,
              finalHeaders: finalHeaders,
              effectiveMaxRedirects: effectiveMaxRedirects,
              contentType: contentType,
              effectiveTimeout: effectiveTimeout,
              options: options,
              innderData: innderData,
              unwrap: unwrap,
              loader: false,
              resultOverlay: false,
              cancelToken: cancelToken,
              cancelKey: null,
              cancelPrevious: false,
              interceptors: interceptors,
              effectiveMaxRetries: effectiveMaxRetries,
              effectiveRetryDelay: effectiveRetryDelay,
              cacheKey: cacheKey,
              writeToCache: true,
              effectiveCacheTtl: effectiveCacheTtl,
              onSendProgress: onSendProgress,
              onReceiveProgress: onReceiveProgress,
              parser: parser,
            ).then((fresh) {
              if (!fresh.isFailure && onCacheRevalidated != null) {
                onCacheRevalidated(fresh.data as T);
              }
            }),
          );
          return transformed;
        }
      }
    }

    // Offline queue short-circuit when connectivity is known offline
    final bool canQueueOffline =
        queueIfOffline && OfflineQueue.instance.isEnabled;
    if (canQueueOffline &&
        ConnectivityWatch.isEnabled &&
        !ConnectivityWatch.instance.status.online) {
      await _enqueueOffline(
        url: url,
        method: method,
        body: body,
        queryParameters: queryParameters,
        header: header,
        contentType: contentType,
        responseType: responsetype,
        innerData: innderData,
      );
      const msg = 'Device is offline. Request queued for replay.';
      return _failure<T>(
        msg,
        url: url,
        code: 'QUEUED_OFFLINE',
        isNetworkFailure: true,
      );
    }

    final bool shouldWriteCache = isGet &&
        cacheKey != null &&
        effectiveCacheStrategy != CacheStrategy.networkOnly &&
        effectiveCacheStrategy != CacheStrategy.cacheOnly;

    final outcome = await _executeNetwork<T>(
      url: url,
      method: method,
      body: body,
      queryParameters: queryParameters,
      formData: formData,
      responsetype: responsetype,
      finalHeaders: finalHeaders,
      effectiveMaxRedirects: effectiveMaxRedirects,
      contentType: contentType,
      effectiveTimeout: effectiveTimeout,
      options: options,
      innderData: innderData,
      unwrap: unwrap,
      loader: loader,
      resultOverlay: resultOverlay,
      cancelToken: cancelToken,
      cancelKey: cancelKey,
      cancelPrevious: cancelPrevious,
      interceptors: interceptors,
      effectiveMaxRetries: effectiveMaxRetries,
      effectiveRetryDelay: effectiveRetryDelay,
      cacheKey: cacheKey,
      writeToCache: shouldWriteCache,
      effectiveCacheTtl: effectiveCacheTtl,
      onSendProgress: onSendProgress,
      onReceiveProgress: onReceiveProgress,
      parser: parser,
    );

    // networkFirst fallback on failure
    if (outcome.isFailure &&
        isGet &&
        cacheKey != null &&
        effectiveCacheStrategy == CacheStrategy.networkFirst) {
      final fallbackHit = _cache.get(cacheKey, allowStale: true);
      if (fallbackHit != null) {
        return _transformData<T>(
          fallbackHit.value,
          unwrap: unwrap,
          parser: parser,
          url: url,
        );
      }
    }

    // Enqueue on network failure when queueIfOffline is opted in
    if (outcome.isFailure && outcome.isNetworkFailure && canQueueOffline) {
      await _enqueueOffline(
        url: url,
        method: method,
        body: body,
        queryParameters: queryParameters,
        header: header,
        contentType: contentType,
        responseType: responsetype,
        innerData: innderData,
      );
    }

    return outcome;
  }

  Future<void> _enqueueOffline({
    required String url,
    required RequestType method,
    Map<String, dynamic>? body,
    Map<String, dynamic>? queryParameters,
    Map<String, String>? header,
    required ContentType contentType,
    required ResponseType responseType,
    required bool innerData,
  }) async {
    await OfflineQueue.instance.enqueue(
      QueuedRequest(
        id: OfflineQueue.instance.nextId(),
        url: url,
        method: method,
        body: body,
        queryParameters: queryParameters,
        header: header,
        contentType: contentType,
        responseType: responseType,
        innerData: innerData,
      ),
    );
  }

  Future<_HttpOutcome<T>> _executeNetwork<T extends Object?>({
    required String url,
    required RequestType method,
    Map<String, dynamic>? body,
    Map<String, dynamic>? queryParameters,
    required bool formData,
    required ResponseType responsetype,
    required Map<String, String> finalHeaders,
    required int effectiveMaxRedirects,
    required ContentType contentType,
    required int effectiveTimeout,
    dio.Options? options,
    required bool innderData,
    required bool unwrap,
    required bool loader,
    required bool resultOverlay,
    dio.CancelToken? cancelToken,
    String? cancelKey,
    required bool cancelPrevious,
    List<dio.Interceptor>? interceptors,
    required int effectiveMaxRetries,
    required Duration effectiveRetryDelay,
    required String? cacheKey,
    required bool writeToCache,
    required Duration? effectiveCacheTtl,
    dio.ProgressCallback? onSendProgress,
    dio.ProgressCallback? onReceiveProgress,
    T Function(dynamic data)? parser,
  }) async {
    final startTime = DateTime.now();
    final r = _dioForCall(interceptors);

    // Keyed & user cancellation wiring
    final requestCancelToken = dio.CancelToken();
    if (cancelKey != null) {
      _cancellation.register(
        cancelKey,
        requestCancelToken,
        cancelPrevious: cancelPrevious,
      );
    }
    if (cancelToken != null) {
      if (cancelToken.isCancelled) {
        requestCancelToken.cancel(cancelToken.cancelError?.message);
      } else {
        cancelToken.whenCancel.then((_) {
          if (!requestCancelToken.isCancelled) {
            requestCancelToken.cancel(cancelToken.cancelError?.message);
          }
        });
      }
    }

    final shouldShowLoader = loader && _config.globalLoaderEnabled;
    final shouldShowOverlay = resultOverlay &&
        (_config.globalErrorOverlayEnabled ||
            _config.globalSuccessOverlayEnabled);
    if (shouldShowLoader || shouldShowOverlay) {
      _ensureLoadingConfig();
    }
    if (shouldShowLoader) {
      LoadingStuff.loading();
    }

    int attempt = 0;
    int redirectsFollowed = 0;
    final timeoutDuration = Duration(seconds: effectiveTimeout);

    try {
      while (true) {
        final timeoutToken = dio.CancelToken();
        if (requestCancelToken.isCancelled) {
          timeoutToken.cancel(requestCancelToken.cancelError?.message);
        } else {
          requestCancelToken.whenCancel.then((_) {
            if (!timeoutToken.isCancelled) {
              timeoutToken.cancel(requestCancelToken.cancelError?.message);
            }
          });
        }

        try {
          final dio.Response response = await r
              .request(
            url,
            data: formData && body != null ? dio.FormData.fromMap(body) : body,
            queryParameters: queryParameters,
            onSendProgress: onSendProgress,
            onReceiveProgress: onReceiveProgress,
            options: options ??
                dio.Options(
                  contentType: formData ? null : contentType.value,
                  responseType: responsetype.value,
                  followRedirects: effectiveMaxRedirects > 0,
                  method: method.value,
                  headers: finalHeaders,
                  maxRedirects:
                      effectiveMaxRedirects > 0 ? effectiveMaxRedirects : 0,
                  sendTimeout: timeoutDuration,
                  receiveTimeout: timeoutDuration,
                  connectTimeout: kIsWeb ? null : timeoutDuration,
                  validateStatus: (status) => true,
                ),
            cancelToken: timeoutToken,
          )
              .timeout(
            timeoutDuration,
            onTimeout: () {
              if (!timeoutToken.isCancelled) {
                timeoutToken.cancel('Request timeout');
              }
              RequestLogger.logError(
                enabled: _config.errorLoggerEnabled,
                error: 'Request timeout after ${effectiveTimeout}s',
                url: url,
                statusCode: null,
              );
              throw ApiNotRespondingException('Request timeout', url);
            },
          );

          final duration = DateTime.now().difference(startTime);

          if (shouldShowLoader) {
            EasyLoading.dismiss();
          }

          if ([200, 201, 202, 203, 204].contains(response.statusCode)) {
            final dynamic responseJson = response.data;

            RequestLogger.logResponse(
              enabled: _config.responseLoggerEnabled,
              statusCode: response.statusCode,
              statusMessage: response.statusMessage,
              data: responseJson,
              url: url,
              duration: duration,
            );

            if (innderData) {
              try {
                if (responseJson is Map &&
                    responseJson['data'] != null &&
                    responseJson['data'] != '') {
                  final inner = responseJson['data'];
                  final parsed = _transformData<T>(
                    inner,
                    unwrap: unwrap,
                    parser: parser,
                    url: url,
                    statusCode: response.statusCode,
                  );
                  if (!parsed.isFailure && writeToCache && cacheKey != null) {
                    _cache.put(cacheKey, inner, ttl: effectiveCacheTtl);
                  }
                  if (parsed.isFailure &&
                      resultOverlay &&
                      _config.globalErrorOverlayEnabled) {
                    LoadingStuff.showError(parsed.error!);
                  }
                  return parsed;
                } else {
                  if (resultOverlay &&
                      _config.globalSuccessOverlayEnabled &&
                      responseJson is Map &&
                      responseJson['message'] != null) {
                    EasyLoading.showSuccess(responseJson['message'].toString());
                  }
                  return _failure<T>(
                    responseJson.toString(),
                    url: url,
                    statusCode: response.statusCode,
                    body: responseJson,
                  );
                }
              } catch (e) {
                final msg =
                    CustomExceptionHandlers(error: e).getExceptionString();
                RequestLogger.logError(
                  enabled: _config.errorLoggerEnabled,
                  error: msg,
                  url: url,
                  statusCode: response.statusCode,
                );
                if (resultOverlay && _config.globalErrorOverlayEnabled) {
                  LoadingStuff.showError(msg);
                }
                return _failure<T>(
                  msg,
                  url: url,
                  statusCode: response.statusCode,
                );
              }
            }

            final parsed = _transformData<T>(
              responseJson,
              unwrap: unwrap,
              parser: parser,
              url: url,
              statusCode: response.statusCode,
            );
            if (parsed.isFailure) {
              if (resultOverlay && _config.globalErrorOverlayEnabled) {
                LoadingStuff.showError(parsed.error!);
              }
              return parsed;
            }
            if (resultOverlay && _config.globalSuccessOverlayEnabled) {
              EasyLoading.showSuccess(
                response.statusMessage?.toString() ?? 'Success',
              );
            }
            if (writeToCache && cacheKey != null) {
              _cache.put(cacheKey, responseJson, ttl: effectiveCacheTtl);
            }
            return parsed;
          } else {
            String errorMsg;

            if (response.statusCode != null &&
                response.statusCode! >= 300 &&
                response.statusCode! < 400) {
              RequestLogger.logResponse(
                enabled: _config.responseLoggerEnabled,
                statusCode: response.statusCode,
                statusMessage: response.statusMessage,
                data: response.data,
                url: url,
                duration: duration,
              );

              final String? location = response.headers.value('location') ??
                  response.headers.value('Location');
              if (location != null) {
                RequestLogger.logInfo(
                  enabled: _config.responseLoggerEnabled,
                  message: 'Redirect detected: $url → $location',
                  url: url,
                );
                if (effectiveMaxRedirects > 0 &&
                    redirectsFollowed < effectiveMaxRedirects) {
                  RequestLogger.logInfo(
                    enabled: _config.responseLoggerEnabled,
                    message: 'Following redirect to: $location',
                    url: location,
                  );
                  url = Uri.parse(url).resolve(location).toString();
                  redirectsFollowed++;
                  continue;
                } else {
                  errorMsg =
                      'Redirect not followed. Please check URL: $url (Status: ${response.statusCode})';
                }
              } else {
                errorMsg =
                    'Redirect ${response.statusCode} but no location header found';
              }
            } else if (_config.customErrorHandler != null &&
                asStringKeyedMap(response.data) != null) {
              final customMsg = _config.customErrorHandler!(
                asStringKeyedMap(response.data)!,
                response.statusCode,
                url,
              );
              errorMsg = customMsg.trim().isNotEmpty
                  ? customMsg.trim()
                  : 'Request failed with status ${response.statusCode}';
            } else {
              final extractedMsg = _extractErrorMessage(response.data);
              if (extractedMsg != null && extractedMsg.trim().isNotEmpty) {
                errorMsg = extractedMsg.trim();
              } else if (response.statusMessage != null &&
                  response.statusMessage!.trim().isNotEmpty) {
                errorMsg = response.statusMessage!.trim();
              } else {
                if (response.statusCode == 401) {
                  errorMsg = 'Unauthorized. Please login again.';
                } else if (response.statusCode == 403) {
                  errorMsg = 'Access forbidden. You do not have permission.';
                } else if (response.statusCode == 404) {
                  errorMsg = 'Resource not found.';
                } else if (response.statusCode == 500) {
                  errorMsg = 'Server error. Please try again later.';
                } else {
                  errorMsg =
                      'Request failed with status ${response.statusCode}';
                }
              }
            }

            errorMsg =
                _finalizeError(errorMsg, statusCode: response.statusCode);

            RequestLogger.logError(
              enabled: _config.errorLoggerEnabled,
              error: errorMsg,
              url: url,
              statusCode: response.statusCode,
            );

            if (resultOverlay && _config.globalErrorOverlayEnabled) {
              LoadingStuff.showError(errorMsg);
            }
            return _failure<T>(
              errorMsg,
              url: url,
              statusCode: response.statusCode,
              body: response.data,
            );
          }
        } on dio.DioException catch (e) {
          if (shouldShowLoader) EasyLoading.dismiss();
          String msg;
          bool shouldRetry = false;
          bool isNetFailure = false;

          if (e.type == dio.DioExceptionType.connectionTimeout ||
              e.type == dio.DioExceptionType.sendTimeout ||
              e.type == dio.DioExceptionType.receiveTimeout) {
            if (!timeoutToken.isCancelled) {
              timeoutToken.cancel('Request timeout');
            }
            msg = CustomExceptionHandlers(
              error: ApiNotRespondingException('Request timeout', url),
            ).getExceptionString();
            shouldRetry = attempt < effectiveMaxRetries;
            msg = _finalizeError(msg);
            RequestLogger.logError(
              enabled: _config.errorLoggerEnabled,
              error: msg,
              url: url,
              statusCode: null,
            );
          } else if (e.type == dio.DioExceptionType.connectionError) {
            isNetFailure = true;
            msg = CustomExceptionHandlers(
              error: FetchDataException(e.message ?? 'Network error', url),
            ).getExceptionString();
            if (msg.isEmpty) {
              msg =
                  'Unable to connect to server. Please check your connection.';
            }
            shouldRetry = attempt < effectiveMaxRetries;
            msg = _finalizeError(msg);
            RequestLogger.logError(
              enabled: _config.errorLoggerEnabled,
              error: msg,
              url: url,
              statusCode: null,
            );
          } else if (e.type == dio.DioExceptionType.badResponse) {
            if (_config.customErrorHandler != null &&
                asStringKeyedMap(e.response?.data) != null) {
              final customMsg = _config.customErrorHandler!(
                asStringKeyedMap(e.response?.data)!,
                e.response?.statusCode,
                url,
              );
              msg = customMsg.trim().isNotEmpty
                  ? customMsg.trim()
                  : 'Request failed (Status: ${e.response?.statusCode ?? 'unknown'})';
            } else {
              final extractedMsg = _extractErrorMessage(e.response?.data);
              if (extractedMsg != null && extractedMsg.trim().isNotEmpty) {
                msg = extractedMsg.trim();
              } else {
                final defaultMsg = (e.message?.trim().isNotEmpty == true)
                    ? e.message!.trim()
                    : 'Bad request';
                msg = CustomExceptionHandlers(
                  error: BadRequestException(defaultMsg, url),
                ).getExceptionString();
              }
            }
            if (msg.trim().isEmpty) {
              msg =
                  'Request failed (Status: ${e.response?.statusCode ?? 'unknown'})';
            }
            msg = _finalizeError(msg, statusCode: e.response?.statusCode);
            RequestLogger.logError(
              enabled: _config.errorLoggerEnabled,
              error: msg,
              url: url,
              statusCode: e.response?.statusCode,
            );
          } else if (e.type == dio.DioExceptionType.cancel) {
            final userCancelled = requestCancelToken.isCancelled;
            final timeoutCancel = !userCancelled &&
                (timeoutToken.cancelError?.message == 'Request timeout' ||
                    (e.message?.toLowerCase().contains('timeout') ?? false));
            if (timeoutCancel) {
              msg = 'Request timeout';
              shouldRetry = attempt < effectiveMaxRetries;
            } else {
              msg = 'Request was cancelled.';
            }
            msg = _finalizeError(msg);
            RequestLogger.logError(
              enabled: _config.errorLoggerEnabled,
              error: msg,
              url: url,
              statusCode: null,
            );
          } else {
            msg = CustomExceptionHandlers(
              error: FetchDataException(e.message ?? 'Network error', url),
            ).getExceptionString();
            if (msg.isEmpty) {
              msg =
                  'Unable to connect to server. Please check your connection.';
            }
            msg = _finalizeError(msg);
            RequestLogger.logError(
              enabled: _config.errorLoggerEnabled,
              error: msg,
              url: url,
              statusCode: null,
            );
          }

          _config.customLogger?.call(e, e.stackTrace);

          if (shouldRetry && !requestCancelToken.isCancelled) {
            attempt++;
            RequestLogger.logWarning(
              enabled: _config.errorLoggerEnabled,
              message:
                  'Retrying request (attempt $attempt/$effectiveMaxRetries)...',
              url: url,
            );
            await Future.delayed(effectiveRetryDelay);
            continue;
          }
          if (resultOverlay && _config.globalErrorOverlayEnabled) {
            LoadingStuff.showError(msg);
          }
          return _failure<T>(
            msg,
            url: url,
            statusCode: e.response?.statusCode,
            body: e.response?.data,
            isNetworkFailure: isNetFailure,
          );
        } on SocketException catch (e) {
          if (shouldShowLoader) EasyLoading.dismiss();
          var msg = CustomExceptionHandlers(error: e).getExceptionString();
          if (msg.isEmpty) {
            msg =
                'Network error: Unable to connect to server. Please check your internet connection.';
          }
          msg = _finalizeError(msg);
          RequestLogger.logError(
            enabled: _config.errorLoggerEnabled,
            error: msg,
            url: url,
            statusCode: null,
          );
          _config.customLogger?.call(e, null);
          if (attempt < effectiveMaxRetries &&
              !requestCancelToken.isCancelled) {
            attempt++;
            RequestLogger.logWarning(
              enabled: _config.errorLoggerEnabled,
              message:
                  'Retrying request (attempt $attempt/$effectiveMaxRetries)...',
              url: url,
            );
            await Future.delayed(effectiveRetryDelay);
            continue;
          }
          if (resultOverlay && _config.globalErrorOverlayEnabled) {
            LoadingStuff.showError(msg);
          }
          return _failure<T>(msg, url: url, isNetworkFailure: true);
        } on AppException catch (e) {
          if (shouldShowLoader) EasyLoading.dismiss();
          var msg = CustomExceptionHandlers(error: e).getExceptionString();
          if (msg.isEmpty) {
            msg = 'An error occurred while processing your request.';
          }
          msg = _finalizeError(msg);
          RequestLogger.logError(
            enabled: _config.errorLoggerEnabled,
            error: msg,
            url: url,
            statusCode: null,
          );
          _config.customLogger?.call(e, null);
          final timedOut = e is ApiNotRespondingException;
          if (timedOut &&
              attempt < effectiveMaxRetries &&
              !requestCancelToken.isCancelled) {
            attempt++;
            RequestLogger.logWarning(
              enabled: _config.errorLoggerEnabled,
              message:
                  'Retrying request (attempt $attempt/$effectiveMaxRetries)...',
              url: url,
            );
            await Future.delayed(effectiveRetryDelay);
            continue;
          }
          if (resultOverlay && _config.globalErrorOverlayEnabled) {
            LoadingStuff.showError(msg);
          }
          return _failure<T>(msg, url: url);
        } catch (e, stack) {
          if (shouldShowLoader) EasyLoading.dismiss();
          var msg = CustomExceptionHandlers(error: e).getExceptionString();
          if (msg.isEmpty) {
            msg = 'An unexpected error occurred: ${e.toString()}';
          }
          msg = _finalizeError(msg);
          RequestLogger.logError(
            enabled: _config.errorLoggerEnabled,
            error: msg,
            url: url,
            statusCode: null,
          );
          _config.customLogger?.call(e, stack);
          if (resultOverlay && _config.globalErrorOverlayEnabled) {
            LoadingStuff.showError(msg);
          }
          return _failure<T>(msg, url: url);
        }
      }
    } finally {
      if (cancelKey != null) {
        _cancellation.unregister(cancelKey, requestCancelToken);
      }
    }
  }

  String? _extractErrorMessage(dynamic data) => RestErrorParser.fromData(data);

  dio.Dio _dioForCall(List<dio.Interceptor>? extra) {
    if (extra == null || extra.isEmpty) return _dio;
    final clone = dio.Dio(
      dio.BaseOptions(
        connectTimeout: _dio.options.connectTimeout,
        sendTimeout: _dio.options.sendTimeout,
        receiveTimeout: _dio.options.receiveTimeout,
      ),
    );
    clone.httpClientAdapter = _dio.httpClientAdapter;
    clone.interceptors.addAll(_dio.interceptors);
    clone.interceptors.addAll(extra);
    return clone;
  }

  _HttpOutcome<T> _failure<T>(
    String message, {
    String? url,
    int? statusCode,
    dynamic body,
    String? code,
    bool isNetworkFailure = false,
  }) {
    return _HttpOutcome.failure(
      error: message,
      url: url,
      statusCode: statusCode,
      isNetworkFailure: isNetworkFailure,
      exception: exceptionFromFailure(
        message,
        url: url,
        statusCode: statusCode,
        body: body,
        code: code,
      ),
    );
  }
}
