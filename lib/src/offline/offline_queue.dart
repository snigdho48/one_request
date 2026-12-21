import 'dart:async';

import '../connectivity/connectivity_watch.dart';
import 'offline_queue_types.dart';

/// Optional FIFO queue that stores failed/offline requests and replays them
/// automatically when connectivity returns (or manually via [flush]).
///
/// Off by default. Enable via [OneRequest.configure] with
/// enableOfflineQueue: true or [OneRequest.setOfflineQueue].
class OfflineQueue {
  OfflineQueue._();

  static final OfflineQueue instance = OfflineQueue._();

  static const int defaultMaxQueueSize = 50;

  bool _enabled = false;
  int _maxQueueSize = defaultMaxQueueSize;
  bool _autoReplay = true;

  OfflineQueueSaver? _saver;
  OfflineQueueLoader? _loader;
  OfflineQueueReplayCallback? _onReplayed;
  OfflineRequestExecutor? _executor;

  final List<QueuedRequest> _queue = <QueuedRequest>[];
  final StreamController<OfflineQueueResult> _results =
      StreamController<OfflineQueueResult>.broadcast();

  StreamSubscription<ConnectivityStatus>? _connectivitySub;
  bool _flushing = false;
  int _idCounter = 0;

  bool get isEnabled => _enabled;
  int get maxQueueSize => _maxQueueSize;
  bool get autoReplay => _autoReplay;
  int get length => _queue.length;
  List<QueuedRequest> get pending => List<QueuedRequest>.unmodifiable(_queue);
  Stream<OfflineQueueResult> get results => _results.stream;

  /// Attach the HTTP executor (wired by [OneRequest]).
  void attachExecutor(OfflineRequestExecutor executor) {
    _executor = executor;
  }

  /// Configure offline queue settings. Omitted fields remain unchanged.
  void configure({
    bool? enabled,
    int? maxQueueSize,
    bool? autoReplay,
    OfflineQueueSaver? saver,
    OfflineQueueLoader? loader,
    OfflineQueueReplayCallback? onReplayed,
    bool clearSaver = false,
    bool clearLoader = false,
    bool clearOnReplayed = false,
  }) {
    if (maxQueueSize != null && maxQueueSize > 0) {
      _maxQueueSize = maxQueueSize;
      _trimOverflow();
    }
    if (autoReplay != null) {
      _autoReplay = autoReplay;
    }
    if (clearSaver) {
      _saver = null;
    } else if (saver != null) {
      _saver = saver;
    }
    if (clearLoader) {
      _loader = null;
    } else if (loader != null) {
      _loader = loader;
    }
    if (clearOnReplayed) {
      _onReplayed = null;
    } else if (onReplayed != null) {
      _onReplayed = onReplayed;
    }
    if (enabled != null) {
      _enabled = enabled;
    }

    if (_enabled) {
      _ensureConnectivitySubscription();
    } else {
      _connectivitySub?.cancel();
      _connectivitySub = null;
    }
  }

  /// Load any persisted requests via the configured [OfflineQueueLoader].
  Future<void> loadFromStorage() async {
    final loader = _loader;
    if (loader == null) return;
    final rawItems = await loader();
    final existingIds = _queue.map((e) => e.id).toSet();
    for (final raw in rawItems) {
      final item = QueuedRequest.fromJson(raw);
      if (item.id.isNotEmpty && existingIds.contains(item.id)) continue;
      _queue.add(item);
      existingIds.add(item.id);
    }
    _trimOverflow();
  }

  /// Add a request to the end of the FIFO queue and persist if a saver is set.
  Future<QueuedRequest> enqueue(QueuedRequest request) async {
    final item = request.id.isEmpty
        ? QueuedRequest(
            id: nextId(),
            url: request.url,
            method: request.method,
            body: request.body,
            queryParameters: request.queryParameters,
            header: request.header,
            contentType: request.contentType,
            responseType: request.responseType,
            innerData: request.innerData,
            createdAt: request.createdAt,
            attempts: request.attempts,
          )
        : request;
    _queue.add(item);
    _trimOverflow();
    await _persist();
    return item;
  }

  String nextId() {
    _idCounter++;
    return 'oq_${DateTime.now().microsecondsSinceEpoch}_$_idCounter';
  }

  /// Replay all queued requests in FIFO order.
  ///
  /// Stops early if a network failure occurs so remaining requests stay queued
  /// for the next reconnect.
  Future<List<OfflineQueueResult>> flush() async {
    if (_flushing || _queue.isEmpty) return const <OfflineQueueResult>[];
    final executor = _executor;
    if (executor == null) return const <OfflineQueueResult>[];

    _flushing = true;
    final executed = <OfflineQueueResult>[];
    try {
      while (_queue.isNotEmpty) {
        final current = _queue.first;
        final attemptItem = current.copyWith(attempts: current.attempts + 1);
        final outcome = await executor(attemptItem);

        if (!_enabled || _queue.isEmpty || _queue.first.id != current.id) {
          break;
        }

        if (outcome.isNetworkFailure) {
          // Keep item at the front of the queue and stop flushing until back online.
          _queue[0] = attemptItem;
          await _persist();
          break;
        }

        _queue.removeAt(0);
        await _persist();

        final result = OfflineQueueResult(
          request: attemptItem,
          succeeded: outcome.succeeded,
          data: outcome.data,
          error: outcome.error,
        );
        executed.add(result);
        if (!_results.isClosed) {
          _results.add(result);
        }
        _onReplayed?.call(result);
      }
    } finally {
      _flushing = false;
    }
    return executed;
  }

  /// Clear all queued requests and persist the empty list if a saver is set.
  Future<void> clear() async {
    _queue.clear();
    await _persist();
  }

  /// Turn off the offline queue and stop listening to connectivity.
  void disable() {
    _enabled = false;
    _connectivitySub?.cancel();
    _connectivitySub = null;
  }

  /// Reset all configuration and clear pending items (used by resetConfig).
  void resetConfig() {
    disable();
    _maxQueueSize = defaultMaxQueueSize;
    _autoReplay = true;
    _saver = null;
    _loader = null;
    _onReplayed = null;
    _queue.clear();
    _flushing = false;
  }

  void _ensureConnectivitySubscription() {
    _connectivitySub ??= ConnectivityWatch.instance.statuses.listen((status) {
      if (_enabled && _autoReplay && status.online && _queue.isNotEmpty) {
        unawaited(flush());
      }
    });
  }

  void _trimOverflow() {
    while (_queue.length > _maxQueueSize) {
      _queue.removeAt(0);
    }
  }

  Future<void> _persist() async {
    final saver = _saver;
    if (saver == null) return;
    await saver(_queue.map((e) => e.toJson()).toList());
  }
}
