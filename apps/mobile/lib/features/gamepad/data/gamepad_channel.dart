import 'dart:async';

import '../domain/gamepad.dart';

class GamepadChannel implements GamepadTransport {
  GamepadChannel({
    required this.id,
    required this.send,
    required this.onClosed,
  });

  final String id;
  final void Function(String, Map<String, Object?>) send;
  final void Function() onClosed;
  final _start = Completer<int?>();
  final _ended = StreamController<GamepadFailure>.broadcast();
  bool _starting = false;
  bool _started = false;
  bool _closed = false;

  @override
  Stream<GamepadFailure> get ended => _ended.stream;

  @override
  Future<int?> start(GamepadMode mode) async {
    if (_closed || _starting) throw const GamepadFailure('connection_closed');
    _starting = true;
    _start.future.ignore();
    try {
      send('gamepad_start', {'id': id, 'mode': mode.name});
      return await _start.future.timeout(
        const Duration(seconds: 7),
        onTimeout: () => throw const GamepadFailure('gamepad_unavailable'),
      );
    } catch (_) {
      close();
      rethrow;
    }
  }

  void receive(Map<String, dynamic> message) {
    if (_closed || message['id'] != id) return;
    switch (message['type']) {
      case 'gamepad_started':
        if (!_start.isCompleted) {
          _started = true;
          final player = message['player'];
          _start.complete(
            player is int && player >= 1 && player <= 4 ? player : null,
          );
        }
      case 'gamepad_ended':
        connectionEnded(message['code'] as String? ?? 'gamepad_lost');
    }
  }

  @override
  void update(GamepadReport report) {
    if (_closed || !_started) return;
    try {
      send('gamepad_state', {'id': id, 'state': report.toMap()});
    } catch (_) {
      connectionEnded('connection_closed');
    }
  }

  void connectionEnded(String code) {
    if (_closed) return;
    _closed = true;
    final failure = GamepadFailure(code);
    if (_starting && !_start.isCompleted) {
      _start.completeError(failure);
    } else if (_started) {
      _ended.add(failure);
    }
    unawaited(_ended.close());
    onClosed();
  }

  @override
  void close() {
    if (_closed) return;
    if (_starting) {
      try {
        send('gamepad_end', {'id': id});
      } catch (_) {
        // The connection may already have closed.
      }
    }
    connectionEnded('connection_closed');
  }
}
