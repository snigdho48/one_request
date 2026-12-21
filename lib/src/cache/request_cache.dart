import 'dart:convert';

import '../http/error_formatter.dart';
import '../resolve_url.dart';

/// Cache behavior for GET requests.
enum CacheStrategy {
  /// Always hit the network; do not read or write the cache.
  networkOnly,

  /// Return a fresh cached response when available; otherwise fetch from the
  /// network and cache the result.
  cacheFirst,

  /// Fetch from the network and update the cache; on failure, fall back to a
  /// cached response when one exists.
  networkFirst,

  /// Return a cached response immediately (even if stale) while refreshing
  /// from the network in the background. Falls back to the network on a cold
  /// cache miss.
  staleWhileRevalidate,

  /// Read only from the cache and never hit the network. Fails if no fresh
  /// cached entry exists.
  cacheOnly,
}

/// Snapshot returned from [RequestCache.get].
class CacheLookupResult {
  const CacheLookupResult({
    required this.value,
    required this.isStale,
  });

  final dynamic value;
  final bool isStale;
}

class _CacheEntry {
  _CacheEntry({
    required this.value,
    required this.createdAt,
    required this.ttl,
  });

  final dynamic value;
  final DateTime createdAt;
  final Duration? ttl;

  bool get isExpired {
    if (ttl == null) return false;
    return DateTime.now().difference(createdAt) > ttl!;
  }
}

/// Bounded in-memory LRU cache for GET responses, with optional TTL and
/// auth/cookie header isolation.
class RequestCache {
  static const int defaultMaxEntries = 100;

  int _maxEntries = defaultMaxEntries;
  final Map<String, _CacheEntry> _entries = <String, _CacheEntry>{};

  int get maxEntries => _maxEntries;
  int get length => _entries.length;

  set maxEntries(int value) {
    if (value <= 0) return;
    _maxEntries = value;
    _evictOverflow();
  }

  /// Build an isolated cache key from [url], sorted [query], and auth/cookie
  /// headers.
  String buildKey(
    String url,
    Map<String, dynamic>? query,
    Map<String, String> headers, {
    required String authHeaderName,
  }) {
    final prefix = _urlWithQuery(url, query);
    final auth = headerValue(headers, 'authorization') ??
        headerValue(headers, authHeaderName) ??
        '';
    final cookie = headerValue(headers, 'cookie') ?? '';
    return '$prefix|auth=$auth|cookie=$cookie';
  }

  String _urlWithQuery(String url, Map<String, dynamic>? query) {
    if (query == null || query.isEmpty) return url;
    final sorted = Map.fromEntries(
      query.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
    );
    final queryStr = sorted.entries.map((e) => '${e.key}=${e.value}').join('&');
    return '$url?$queryStr';
  }

  /// Look up [key]. Promotes hit to most-recently-used and returns a safe copy.
  ///
  /// When [allowStale] is false, expired entries are evicted and null is
  /// returned.
  ///
  /// Pass [clone] = false to get the stored value without a deep copy. Only do
  /// this when the caller immediately converts it into a new object (for
  /// example a parser) and never mutates or returns the raw value.
  CacheLookupResult? get(
    String key, {
    bool allowStale = false,
    bool clone = true,
  }) {
    final entry = _entries.remove(key);
    if (entry == null) return null;

    final stale = entry.isExpired;
    if (stale && !allowStale) {
      return null;
    }

    _entries[key] = entry;
    return CacheLookupResult(
      value: clone ? cloneValue(entry.value) : entry.value,
      isStale: stale,
    );
  }

  /// Store a safe copy of [value] under [key] with an optional [ttl].
  void put(String key, dynamic value, {Duration? ttl}) {
    _entries.remove(key);
    _entries[key] = _CacheEntry(
      value: cloneValue(value),
      createdAt: DateTime.now(),
      ttl: ttl,
    );
    _evictOverflow();
  }

  /// Remove cached entries for [url] (and optional [queryParameters]).
  ///
  /// If [headers] are provided, only the entry matching those auth/cookie
  /// headers is removed. Otherwise all variants for that URL + query are
  /// invalidated.
  void invalidate(
    String url, {
    String? baseUrl,
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    required String authHeaderName,
  }) {
    final resolved = resolveRequestUrl(url, baseUrl: baseUrl);
    if (headers != null) {
      final key = buildKey(
        resolved,
        queryParameters,
        headers,
        authHeaderName: authHeaderName,
      );
      _entries.remove(key);
      return;
    }
    final targetPrefix = '${_urlWithQuery(resolved, queryParameters)}|auth=';
    _entries.removeWhere((k, _) => k.startsWith(targetPrefix));
  }

  /// Remove all cached entries whose URL starts with [prefix].
  void invalidatePrefix(String prefix, {String? baseUrl}) {
    final resolved = resolveRequestUrl(prefix, baseUrl: baseUrl);
    _entries.removeWhere(
      (k, _) => k.startsWith(resolved) || k.startsWith(prefix),
    );
  }

  /// Clear all cached entries.
  void clear() => _entries.clear();

  void reset() {
    _entries.clear();
    _maxEntries = defaultMaxEntries;
  }

  void _evictOverflow() {
    while (_entries.length > _maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  static dynamic cloneValue(dynamic value) {
    if (value is Map || value is List) {
      try {
        return jsonDecode(jsonEncode(value));
      } catch (_) {
        if (value is Map) return Map<dynamic, dynamic>.from(value);
        if (value is List) return List<dynamic>.from(value);
      }
    }
    if (value is List<int>) return List<int>.from(value);
    return value;
  }
}
