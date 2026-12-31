import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'api.dart';

/// One message from the server's event stream.
class LiveEvent {
  final String name;

  /// Decoded JSON, or the text itself when it isn't JSON (a deleted post's id).
  final dynamic data;
  const LiveEvent(this.name, this.data);

  Map<String, dynamic> get map => data is Map ? (data as Map).cast<String, dynamic>() : const {};
}

/// Splits a text/event-stream into events. Lines starting with ":" are the
/// server's heartbeats and carry nothing.
Stream<LiveEvent> parseEvents(Stream<List<int>> bytes) async* {
  var name = '';
  final data = <String>[];
  await for (final line in bytes.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter())) {
    if (line.isEmpty) {
      if (data.isNotEmpty) {
        final text = data.join('\n');
        dynamic value = text;
        try {
          value = jsonDecode(text);
        } catch (_) {}
        yield LiveEvent(name.isEmpty ? 'message' : name, value);
      }
      name = '';
      data.clear();
    } else if (line.startsWith('event:')) {
      name = line.substring(6).trim();
    } else if (line.startsWith('data:')) {
      final v = line.substring(5);
      data.add(v.startsWith(' ') ? v.substring(1) : v);
    }
  }
}

/// Keeps one event stream open, dialling again after a drop: 1 s, 2 s, 4 s …
/// up to 30 s, as the website does.
class LiveStream {
  final Api Function() api;
  final String path;
  final void Function(LiveEvent e) onEvent;

  /// Called each time the stream opens; what came while it was down is lost,
  /// so this is where to look for it.
  final VoidCallback? onOpen;
  LiveStream({required this.api, required this.path, required this.onEvent, this.onOpen});

  /// The server sends a heartbeat every 30 s: silence for longer than this
  /// means a dead connection that nobody closed.
  static const _silence = Duration(seconds: 75);

  Api? _client;
  StreamSubscription<LiveEvent>? _sub;
  Timer? _retry, _watchdog;
  int _failures = 0, _run = 0;
  bool _on = false;
  bool connected = false;

  void start() {
    if (_on) return;
    _on = true;
    _failures = 0;
    _dial();
  }

  void stop() {
    _on = false;
    _drop();
  }

  void _drop() {
    _run++;
    connected = false;
    _retry?.cancel();
    _watchdog?.cancel();
    // Closing the client below ends the stream with an error, given to this future.
    _sub?.cancel().ignore();
    _sub = null;
    _client?.close();
    _client = null;
  }

  Future<void> _dial() async {
    _drop();
    final run = _run;
    final client = _client = api();
    try {
      final bytes = await client.openStream(path);
      if (run != _run) return;
      connected = true;
      _listenFor(run);
      onOpen?.call();
      _sub = parseEvents(bytes.map((b) {
        if (run == _run) {
          _failures = 0;
          _listenFor(run);
        }
        return b;
      })).listen(
        (e) {
          if (run == _run) onEvent(e);
        },
        onError: (_) => _again(run),
        onDone: () => _again(run),
        cancelOnError: true,
      );
    } on ApiException catch (e) {
      // An old server has no such stream, and a refused token won't get better.
      if (e.status == 404 || e.status == 401 || e.status == 403) {
        if (run == _run) _drop();
        return;
      }
      _again(run);
    } catch (_) {
      _again(run);
    }
  }

  void _listenFor(int run) {
    _watchdog?.cancel();
    _watchdog = Timer(_silence, () => _again(run));
  }

  void _again(int run) {
    if (!_on || run != _run) return;
    _drop();
    final wait = Duration(seconds: (1 << _failures.clamp(0, 5)).clamp(1, 30));
    _failures++;
    _retry = Timer(wait, _dial);
  }
}

/// The signed-in account's own stream: home posts, notifications and
/// messages. Open while the app is on screen.
class LiveHub {
  final Api Function() api;
  LiveHub(this.api);

  final _events = StreamController<LiveEvent>.broadcast();
  final _opened = StreamController<void>.broadcast();
  LiveStream? _stream;

  Stream<LiveEvent> get events => _events.stream;

  /// After each (re)connection, the first included.
  Stream<void> get opened => _opened.stream;
  bool get connected => _stream?.connected ?? false;

  void start() {
    stop();
    _stream = LiveStream(api: api, path: '/api/v1/streaming/user', onEvent: _events.add, onOpen: () => _opened.add(null))..start();
  }

  void stop() {
    _stream?.stop();
    _stream = null;
  }

  @visibleForTesting
  void emit(LiveEvent e) => _events.add(e);

  void dispose() {
    stop();
    _events.close();
    _opened.close();
  }
}
