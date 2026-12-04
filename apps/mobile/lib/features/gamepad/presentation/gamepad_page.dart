import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../../../ui/mobile_widgets.dart';
import '../../connection/controller/connection_controller.dart';
import '../../discovery/domain/discovery.dart';
import '../controller/gamepad_controller.dart';
import '../domain/gamepad.dart';

class GamepadPage extends ConsumerStatefulWidget {
  const GamepadPage({super.key, required this.pc});
  final NearbyPc pc;

  @override
  ConsumerState<GamepadPage> createState() => _GamepadPageState();
}

class _GamepadPageState extends ConsumerState<GamepadPage> {
  late final AppLifecycleListener _lifecycle;
  Orientation? _orientation;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onPause: _stop, onHide: _stop);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final orientation = MediaQuery.orientationOf(context);
    if (_orientation != null && orientation != _orientation) {
      ref.read(gamepadProvider(widget.pc.id).notifier).neutral();
    }
    _orientation = orientation;
  }

  void _stop() {
    final provider = gamepadProvider(widget.pc.id);
    if (mounted && ref.read(provider).phase != GamepadPhase.idle) {
      ref.read(provider.notifier).stop();
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = gamepadProvider(widget.pc.id);
    final view = ref.watch(provider);
    final controller = ref.read(provider.notifier);
    final coOp = ref.watch(
      connectionProvider.select((state) => state.gamepadCoopAvailable),
    );
    if (view.phase != GamepadPhase.active) {
      return MobilePage(
        title: const Text('Game controller'),
        bottomBar: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (view.phase == GamepadPhase.connecting)
                  TextButton(
                    onPressed: controller.stop,
                    child: const Text('Cancel'),
                  ),
                Flexible(
                  child: FilledButton.icon(
                    onPressed: view.phase == GamepadPhase.connecting
                        ? null
                        : controller.start,
                    icon: const Icon(Icons.sports_esports_outlined),
                    label: Text(
                      view.phase == GamepadPhase.connecting
                          ? 'Connecting…'
                          : 'Connect controller',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        children: [
          MobileHeader(
            icon: Icons.sports_esports_outlined,
            title: widget.pc.name,
            detail: 'Use your phone’s buttons and sticks to play on Windows.',
          ),
          const SizedBox(height: 16),
          PcPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SectionTitle('Input mode'),
                if (coOp)
                  const Text(
                    'For local co-op, connect both phones in Xbox controller mode.',
                  ),
                const SizedBox(height: 8),
                RadioGroup<GamepadMode>(
                  groupValue: view.mode,
                  onChanged: (mode) {
                    if (mode != null) controller.select(mode);
                  },
                  child: Column(
                    children: [
                      RadioListTile(
                        enabled: view.phase == GamepadPhase.idle,
                        value: GamepadMode.keyboard,
                        title: const Text('Keyboard'),
                        subtitle: const Text(
                          'For games that accept Windows keyboard input.',
                        ),
                      ),
                      RadioListTile(
                        enabled: view.phase == GamepadPhase.idle,
                        value: GamepadMode.xbox,
                        title: const Text('Xbox controller'),
                        subtitle: const Text(
                          'Analog sticks and Xbox buttons. Requires ViGEmBus on the PC.',
                        ),
                      ),
                    ],
                  ),
                ),
                if (view.error case final message?) ...[
                  const SizedBox(height: 8),
                  MobileNotice(message, error: true),
                ],
              ],
            ),
          ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 48,
        title: const Text('Game controller'),
        actions: [
          if (view.mode == GamepadMode.keyboard)
            IconButton(
              tooltip: 'Keyboard mapping',
              onPressed: () => _showKeys(context),
              icon: const Icon(Icons.keyboard_outlined),
            ),
          IconButton(
            tooltip: 'Disconnect controller',
            onPressed: controller.stop,
            icon: const Icon(Icons.link_off_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 590;
            const insets = EdgeInsets.fromLTRB(14, 4, 14, 16);
            final layout = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.pc.name,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    const SizedBox(width: 8),
                    StatusLabel(
                      label: view.mode == GamepadMode.xbox
                          ? view.player == null
                                ? 'Xbox input'
                                : 'Player ${view.player}'
                          : 'Keyboard',
                      icon: Icons.link_rounded,
                      active: true,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _ControllerLayout(controller: controller, wide: wide),
              ],
            );
            if (wide && constraints.maxHeight >= 282) {
              return Padding(padding: insets, child: layout);
            }
            return SingleChildScrollView(padding: insets, child: layout);
          },
        ),
      ),
    );
  }

  void _showKeys(BuildContext context) => unawaited(
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          const SectionTitle('Keyboard mapping'),
          const SizedBox(height: 12),
          const Text(
            'Left stick · W A S D\nRight stick · I J K L\nD-pad · Arrow keys\nA / B / X / Y · Space / F / R / E\nLB / RB · Q / G\nLT / RT · Z / C\nStick presses · Shift / V\nView / Menu · Tab / Esc',
          ),
          const SizedBox(height: 12),
          const Text(
            'Focus the game window. You can bind these keys in the game’s settings.',
          ),
        ],
      ),
    ),
  );
}

class _ControllerLayout extends StatelessWidget {
  const _ControllerLayout({required this.controller, required this.wide});
  final GamepadController controller;
  final bool wide;

  Widget _button(
    String label,
    GamepadButton button, {
    bool accent = false,
    IconData? icon,
  }) => _HoldButton(
    label: label,
    button: button,
    icon: icon,
    accent: accent,
    onChange: controller.button,
  );

  Widget _dpad() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      _button('↑', GamepadButton.dUp, icon: Icons.keyboard_arrow_up_rounded),
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _button(
            '←',
            GamepadButton.dLeft,
            icon: Icons.keyboard_arrow_left_rounded,
          ),
          const SizedBox(width: 48, height: 48),
          _button(
            '→',
            GamepadButton.dRight,
            icon: Icons.keyboard_arrow_right_rounded,
          ),
        ],
      ),
      _button(
        '↓',
        GamepadButton.dDown,
        icon: Icons.keyboard_arrow_down_rounded,
      ),
    ],
  );

  Widget _face() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      _button('Y', GamepadButton.y, accent: true),
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _button('X', GamepadButton.x, accent: true),
          const SizedBox(width: 48, height: 48),
          _button('B', GamepadButton.b, accent: true),
        ],
      ),
      _button('A', GamepadButton.a, accent: true),
    ],
  );

  Widget _stick(bool right) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      _AnalogStick(
        label: right ? 'Right stick' : 'Left stick',
        onChange: (value) =>
            controller.stick(right: right, x: value.dx, y: -value.dy),
      ),
      const SizedBox(height: 3),
      _button(
        right ? 'RS' : 'LS',
        right ? GamepadButton.rightStick : GamepadButton.leftStick,
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final buttons = <Widget>[_dpad(), _face()];
    final menu = Wrap(
      spacing: 8,
      children: [
        _button('View', GamepadButton.view),
        _button('Menu', GamepadButton.menu),
      ],
    );
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Wrap(
              spacing: 8,
              children: [
                _button('LT', GamepadButton.lt),
                _button('LB', GamepadButton.lb),
              ],
            ),
            if (wide) menu,
            Wrap(
              spacing: 8,
              children: [
                _button('RB', GamepadButton.rb),
                _button('RT', GamepadButton.rt),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (wide)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [buttons[0], _stick(false), _stick(true), buttons[1]],
          )
        else ...[
          Wrap(
            alignment: WrapAlignment.spaceEvenly,
            runSpacing: 10,
            children: buttons,
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [_stick(false), _stick(true)],
          ),
          const SizedBox(height: 8),
          menu,
        ],
      ],
    );
  }
}

class _HoldButton extends StatefulWidget {
  const _HoldButton({
    required this.label,
    required this.button,
    required this.onChange,
    this.accent = false,
    this.icon,
  });
  final String label;
  final GamepadButton button;
  final void Function(GamepadButton, bool) onChange;
  final bool accent;
  final IconData? icon;

  @override
  State<_HoldButton> createState() => _HoldButtonState();
}

class _HoldButtonState extends State<_HoldButton> {
  int? _pointer;

  void _release(int pointer) {
    if (_pointer != pointer) return;
    setState(() => _pointer = null);
    widget.onChange(widget.button, false);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final pressed = _pointer != null;
    final background = pressed
        ? colors.primary
        : widget.accent
        ? colors.primaryContainer
        : colors.surfaceContainer;
    final foreground = pressed
        ? colors.onPrimary
        : widget.accent
        ? colors.onPrimaryContainer
        : colors.onSurface;
    return Semantics(
      button: true,
      label: widget.button.label,
      toggled: pressed,
      child: Listener(
        key: ValueKey(widget.button),
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          if (_pointer != null) return;
          setState(() => _pointer = event.pointer);
          widget.onChange(widget.button, true);
        },
        onPointerUp: (event) => _release(event.pointer),
        onPointerCancel: (event) => _release(event.pointer),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 70),
          width: widget.label.length > 3 ? 70 : 48,
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: background,
            border: Border.all(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(widget.accent ? 24 : 14),
          ),
          child: ExcludeSemantics(
            child: widget.icon == null
                ? FittedBox(
                    child: Text(
                      widget.label,
                      style: TextStyle(
                        color: foreground,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  )
                : Icon(widget.icon, color: foreground),
          ),
        ),
      ),
    );
  }
}

class _AnalogStick extends StatefulWidget {
  const _AnalogStick({required this.label, required this.onChange});
  final String label;
  final ValueChanged<Offset> onChange;

  @override
  State<_AnalogStick> createState() => _AnalogStickState();
}

class _AnalogStickState extends State<_AnalogStick> {
  static const _size = 98.0;
  static const _range = 30.0;
  Offset _position = Offset.zero;
  int? _pointer;

  void _move(Offset point) {
    final offset = point - const Offset(_size / 2, _size / 2);
    final clamped = offset.distance > _range
        ? offset / offset.distance * _range
        : offset;
    setState(() => _position = clamped);
    widget.onChange(clamped / _range);
  }

  void _release(int pointer) {
    if (_pointer != pointer) return;
    _pointer = null;
    setState(() => _position = Offset.zero);
    widget.onChange(Offset.zero);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: widget.label,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          if (_pointer != null) return;
          _pointer = event.pointer;
          _move(event.localPosition);
        },
        onPointerMove: (event) {
          if (_pointer == event.pointer) _move(event.localPosition);
        },
        onPointerUp: (event) => _release(event.pointer),
        onPointerCancel: (event) => _release(event.pointer),
        child: Container(
          width: _size,
          height: _size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: colors.surfaceContainer,
            border: Border.all(color: colors.outlineVariant),
          ),
          child: Transform.translate(
            offset: _position,
            child: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _pointer == null
                    ? colors.primaryContainer
                    : colors.primary,
                border: Border.all(color: colors.outlineVariant),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
