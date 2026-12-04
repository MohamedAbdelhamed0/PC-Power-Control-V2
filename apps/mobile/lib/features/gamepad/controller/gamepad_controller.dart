import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../connection/controller/connection_controller.dart';
import '../domain/gamepad.dart';

enum GamepadPhase { idle, connecting, active }

typedef GamepadView = ({
  GamepadMode mode,
  GamepadPhase phase,
  String? error,
  int? player,
});

final gamepadProvider = NotifierProvider.autoDispose
    .family<GamepadController, GamepadView, String>(GamepadController.new);

class GamepadController extends Notifier<GamepadView> {
  GamepadController(this.pcId);
  final String pcId;
  GamepadTransport? _transport;
  StreamSubscription<GamepadFailure>? _events;
  Timer? _updates;
  GamepadReport _report = const GamepadReport();

  @override
  GamepadView build() {
    ref.onDispose(_release);
    return (
      mode: GamepadMode.keyboard,
      phase: GamepadPhase.idle,
      error: null,
      player: null,
    );
  }

  void select(GamepadMode mode) {
    if (state.phase == GamepadPhase.idle) {
      state = (mode: mode, phase: state.phase, error: null, player: null);
    }
  }

  Future<void> start() async {
    if (state.phase != GamepadPhase.idle) return;
    final mode = state.mode;
    final transport = ref.read(connectionProvider.notifier).openGamepad(pcId);
    if (transport == null) {
      _ended(const GamepadFailure('connection_closed'));
      return;
    }
    _transport = transport;
    _events = transport.ended.listen(_ended);
    state = (
      mode: mode,
      phase: GamepadPhase.connecting,
      error: null,
      player: null,
    );
    try {
      final player = await transport.start(mode);
      if (!identical(_transport, transport)) return;
      state = (
        mode: mode,
        phase: GamepadPhase.active,
        error: null,
        player: player,
      );
      transport.update(_report);
      _updates = Timer.periodic(const Duration(milliseconds: 33), (_) {
        transport.update(_report);
      });
    } on GamepadFailure catch (error) {
      if (identical(_transport, transport)) _ended(error);
    } catch (_) {
      if (identical(_transport, transport)) {
        _ended(const GamepadFailure('gamepad_unavailable'));
      }
    }
  }

  void button(GamepadButton button, bool down) {
    if (state.phase != GamepadPhase.active) return;
    _report = _report.button(button, down);
    _transport?.update(_report);
  }

  void stick({required bool right, required double x, required double y}) {
    if (state.phase != GamepadPhase.active) return;
    _report = _report.stick(right: right, x: x, y: y);
  }

  void neutral() {
    _report = const GamepadReport();
    _transport?.update(_report);
  }

  void stop() {
    _release();
    state = (
      mode: state.mode,
      phase: GamepadPhase.idle,
      error: null,
      player: null,
    );
  }

  void _ended(GamepadFailure error) {
    _release();
    state = (
      mode: state.mode,
      phase: GamepadPhase.idle,
      error: error.message,
      player: null,
    );
  }

  void _release() {
    final events = _events;
    _events = null;
    if (events != null) unawaited(events.cancel());
    _updates?.cancel();
    _updates = null;
    _report = const GamepadReport();
    final transport = _transport;
    _transport = null;
    transport?.update(_report);
    transport?.close();
  }
}
