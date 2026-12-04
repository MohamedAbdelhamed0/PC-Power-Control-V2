enum GamepadMode { keyboard, xbox }

enum GamepadButton {
  dUp(0x0001, 'D-pad up'),
  dDown(0x0002, 'D-pad down'),
  dLeft(0x0004, 'D-pad left'),
  dRight(0x0008, 'D-pad right'),
  menu(0x0010, 'Menu'),
  view(0x0020, 'View'),
  leftStick(0x0040, 'Left stick press'),
  rightStick(0x0080, 'Right stick press'),
  lb(0x0100, 'Left bumper'),
  rb(0x0200, 'Right bumper'),
  a(0x1000, 'A'),
  b(0x2000, 'B'),
  x(0x4000, 'X'),
  y(0x8000, 'Y'),
  lt(0, 'Left trigger'),
  rt(0, 'Right trigger');

  const GamepadButton(this.mask, this.label);
  final int mask;
  final String label;
}

class GamepadReport {
  const GamepadReport({
    this.buttons = 0,
    this.lx = 0,
    this.ly = 0,
    this.rx = 0,
    this.ry = 0,
    this.lt = 0,
    this.rt = 0,
  });

  final int buttons, lx, ly, rx, ry, lt, rt;

  GamepadReport button(GamepadButton button, bool down) => GamepadReport(
    buttons: down ? buttons | button.mask : buttons & ~button.mask,
    lx: lx,
    ly: ly,
    rx: rx,
    ry: ry,
    lt: button == GamepadButton.lt ? (down ? 255 : 0) : lt,
    rt: button == GamepadButton.rt ? (down ? 255 : 0) : rt,
  );

  GamepadReport stick({
    required bool right,
    required double x,
    required double y,
  }) {
    final horizontal = (x.clamp(-1.0, 1.0) * 32767).round();
    final vertical = (y.clamp(-1.0, 1.0) * 32767).round();
    return GamepadReport(
      buttons: buttons,
      lx: right ? lx : horizontal,
      ly: right ? ly : vertical,
      rx: right ? horizontal : rx,
      ry: right ? vertical : ry,
      lt: lt,
      rt: rt,
    );
  }

  Map<String, int> toMap() => {
    'buttons': buttons,
    'lx': lx,
    'ly': ly,
    'rx': rx,
    'ry': ry,
    'lt': lt,
    'rt': rt,
  };
}

class GamepadFailure implements Exception {
  const GamepadFailure(this.code);
  final String code;

  String get message => switch (code) {
    'gamepad_driver_missing' =>
      'Xbox mode needs ViGEmBus on Windows. You can use Keyboard mode now.',
    'gamepad_full' => 'Two Xbox controllers are already connected.',
    'gamepad_keyboard_busy' =>
      'Disconnect Keyboard mode first. For two players, choose Xbox controller on both phones.',
    'gamepad_busy' =>
      'A phone is already using the PC’s controller. Try again after it disconnects.',
    'gamepad_locked' => 'Unlock the Windows desktop and try again.',
    'gamepad_lost' =>
      'Windows stopped accepting input. Keep the game focused, then reconnect.',
    'connection_closed' =>
      'The PC disconnected. Reconnect before using the controller.',
    _ => 'The controller could not start. Try connecting again.',
  };
}

abstract interface class GamepadTransport {
  Future<int?> start(GamepadMode mode);
  Stream<GamepadFailure> get ended;
  void update(GamepadReport report);
  void close();
}

abstract interface class GamepadSource {
  GamepadTransport? openGamepad();
}
