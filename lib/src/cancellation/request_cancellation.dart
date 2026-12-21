import 'package:dio/dio.dart' as dio;

/// Tracks active request [dio.CancelToken]s by string key so callers can cancel
/// individual requests, supersede previous in-flight requests, or cancel all.
class RequestCancellationRegistry {
  final Map<String, Set<dio.CancelToken>> _tokens =
      <String, Set<dio.CancelToken>>{};

  /// Register [token] under [key]. When [cancelPrevious] is true, any
  /// currently active tokens for [key] are cancelled first.
  void register(
    String key,
    dio.CancelToken token, {
    bool cancelPrevious = false,
    Object? previousReason,
  }) {
    if (cancelPrevious) {
      cancel(key, previousReason ?? 'Superseded by a newer request');
    }
    final bucket = _tokens.putIfAbsent(key, () => <dio.CancelToken>{});
    bucket.add(token);
  }

  /// Remove [token] from [key] once a request finishes or errors.
  void unregister(String key, dio.CancelToken token) {
    final bucket = _tokens[key];
    if (bucket == null) return;
    bucket.remove(token);
    if (bucket.isEmpty) {
      _tokens.remove(key);
    }
  }

  /// Cancel all active requests registered under [key].
  void cancel(String key, [Object? reason]) {
    final bucket = _tokens.remove(key);
    if (bucket == null) return;
    for (final token in bucket.toList()) {
      if (!token.isCancelled) {
        token.cancel(reason ?? 'Request cancelled');
      }
    }
  }

  /// Cancel every active keyed request.
  void cancelAll([Object? reason]) {
    final allKeys = _tokens.keys.toList();
    for (final key in allKeys) {
      cancel(key, reason ?? 'All requests cancelled');
    }
  }

  /// Whether at least one request is currently active for [key].
  bool hasActive(String key) {
    final bucket = _tokens[key];
    return bucket != null && bucket.isNotEmpty;
  }

  /// Unmodifiable snapshot of all currently active request keys.
  Set<String> get activeKeys => Set<String>.unmodifiable(_tokens.keys);

  /// Drop all tracked tokens without cancelling them (used by resetConfig).
  void clear() => _tokens.clear();
}
