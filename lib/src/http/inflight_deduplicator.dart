import 'dart:async';

import '../model/request_exception.dart';

/// Shares one in-flight GET between identical concurrent callers.
///
/// Opt-in: off unless configure(defaultDeduplicateInFlight: true) or the
/// per-call deduplicateInFlight: true is set.
class InFlightDeduplicator {
  final Map<String, Future<SharedHttpResult>> _inFlight =
      <String, Future<SharedHttpResult>>{};

  /// Number of GET requests currently shared.
  int get length => _inFlight.length;

  /// Run [start] for [key], or join the identical request already running.
  ///
  /// The entry is removed as soon as the shared request completes or fails.
  Future<SharedJoin> join(
    String key,
    Future<SharedHttpResult> Function() start,
  ) {
    final existing = _inFlight[key];
    if (existing != null) {
      return existing.then((result) => SharedJoin(result, joined: true));
    }
    late final Future<SharedHttpResult> future;
    future = Future<SharedHttpResult>.sync(start).whenComplete(() {
      if (identical(_inFlight[key], future)) {
        _inFlight.remove(key);
      }
    });
    _inFlight[key] = future;
    return future.then((result) => SharedJoin(result, joined: false));
  }

  void clear() => _inFlight.clear();
}

class SharedJoin {
  const SharedJoin(this.result, {required this.joined});

  final SharedHttpResult result;

  /// True when this caller reused another caller's in-flight request.
  final bool joined;
}

/// Unparsed outcome of one network request, shared between deduplicated
/// callers. Each caller applies its own unwrap / parser afterwards.
class SharedHttpResult {
  const SharedHttpResult.success(this.data, {this.statusCode})
      : isFailure = false,
        error = null,
        exception = null,
        url = null,
        isNetworkFailure = false,
        queued = false;

  const SharedHttpResult.failure({
    required this.error,
    this.exception,
    this.statusCode,
    this.url,
    this.isNetworkFailure = false,
  })  : isFailure = true,
        data = null,
        queued = false;

  const SharedHttpResult.queuedOffline({
    required this.error,
    this.exception,
    this.url,
  })  : isFailure = true,
        data = null,
        statusCode = null,
        isNetworkFailure = true,
        queued = true;

  final bool isFailure;
  final dynamic data;
  final String? error;
  final RequestException? exception;
  final int? statusCode;
  final String? url;
  final bool isNetworkFailure;

  /// True when the leader returned early because the device was offline.
  final bool queued;
}
