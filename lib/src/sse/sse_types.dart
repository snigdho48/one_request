import 'dart:convert';

/// Lifecycle states of a [OneSse] stream.
enum SseState {
  disconnected,
  connecting,
  connected,
  reconnecting,
  closing,
}

/// A single Server-Sent Event parsed from a text/event-stream response.
class SseEvent {
  const SseEvent({
    this.id,
    this.event = 'message',
    required this.data,
    this.json,
    this.retry,
  });

  /// Optional event identifier (used as Last-Event-ID on reconnect).
  final String? id;

  /// Event type name. Defaults to 'message' per the EventSource spec.
  final String event;

  /// Raw UTF-8 payload (multiple data: lines joined with newline).
  final String data;

  /// Decoded JSON value when decodeJson is enabled and [data] is valid JSON;
  /// otherwise null.
  final dynamic json;

  /// Optional server-requested reconnection delay from a retry: field.
  final Duration? retry;

  @override
  String toString() =>
      'SseEvent(id: $id, event: $event, data: $data, retry: $retry)';
}

/// Incremental W3C Server-Sent Events parser.
///
/// Handles LF, CRLF, and CR line endings, leading UTF-8 BOM, comment lines
/// starting with ':', multi-line data: fields, event:, id:, and retry: fields.
class SseParser {
  SseParser({this.decodeJson = true});

  final bool decodeJson;

  String _buffer = '';
  bool _bomChecked = false;
  bool _pendingCr = false;

  String _eventType = '';
  final List<String> _dataLines = <String>[];
  String? _eventId;
  bool _hasEventIdField = false;
  Duration? _retry;

  /// Feed a decoded text chunk and invoke [onEvent] for each complete event.
  void addChunk(String chunk, void Function(SseEvent event) onEvent) {
    if (chunk.isEmpty) return;

    var text = chunk;
    if (!_bomChecked) {
      _bomChecked = true;
      if (text.startsWith('\uFEFF')) {
        text = text.substring(1);
      }
    }

    if (_pendingCr) {
      _pendingCr = false;
      if (text.startsWith('\n')) {
        text = text.substring(1);
      }
    }

    final combined = _buffer + text;
    var start = 0;
    for (var i = 0; i < combined.length; i++) {
      final code = combined.codeUnitAt(i);
      if (code == 0x0A /* \n */) {
        _processLine(combined.substring(start, i), onEvent);
        start = i + 1;
      } else if (code == 0x0D /* \r */) {
        _processLine(combined.substring(start, i), onEvent);
        if (i + 1 < combined.length && combined.codeUnitAt(i + 1) == 0x0A) {
          i++;
        } else if (i + 1 == combined.length) {
          _pendingCr = true;
        }
        start = i + 1;
      }
    }
    _buffer = combined.substring(start);
  }

  /// Flush any remaining buffered line/event when the stream ends.
  void flush(void Function(SseEvent event) onEvent) {
    if (_buffer.isNotEmpty) {
      _processLine(_buffer, onEvent);
      _buffer = '';
    }
    _dispatch(onEvent);
  }

  /// Reset parser buffers (for example on a reconnect).
  void reset() {
    _buffer = '';
    _bomChecked = false;
    _pendingCr = false;
    _eventType = '';
    _dataLines.clear();
    _eventId = null;
    _hasEventIdField = false;
    _retry = null;
  }

  void _processLine(String line, void Function(SseEvent event) onEvent) {
    if (line.isEmpty) {
      _dispatch(onEvent);
      return;
    }
    // Comment line
    if (line.startsWith(':')) {
      return;
    }

    final colonIndex = line.indexOf(':');
    final String field;
    String value;
    if (colonIndex == -1) {
      field = line;
      value = '';
    } else {
      field = line.substring(0, colonIndex);
      value = line.substring(colonIndex + 1);
      if (value.startsWith(' ')) {
        value = value.substring(1);
      }
    }

    switch (field) {
      case 'event':
        _eventType = value;
      case 'data':
        _dataLines.add(value);
      case 'id':
        if (!value.contains('\u0000')) {
          _eventId = value;
          _hasEventIdField = true;
        }
      case 'retry':
        if (RegExp(r'^\d+$').hasMatch(value)) {
          final ms = int.tryParse(value);
          if (ms != null) {
            _retry = Duration(milliseconds: ms);
          }
        }
    }
  }

  void _dispatch(void Function(SseEvent event) onEvent) {
    if (_dataLines.isEmpty && _retry == null && !_hasEventIdField) {
      _eventType = '';
      return;
    }

    final data = _dataLines.join('\n');
    dynamic decoded;
    if (decodeJson && data.isNotEmpty) {
      try {
        decoded = jsonDecode(data);
      } catch (_) {
        decoded = null;
      }
    }

    final event = SseEvent(
      id: _hasEventIdField ? _eventId : null,
      event: _eventType.isEmpty ? 'message' : _eventType,
      data: data,
      json: decoded,
      retry: _retry,
    );

    _eventType = '';
    _dataLines.clear();
    _hasEventIdField = false;
    _eventId = null;
    _retry = null;

    if (event.data.isNotEmpty || event.id != null || event.retry != null) {
      onEvent(event);
    }
  }
}
