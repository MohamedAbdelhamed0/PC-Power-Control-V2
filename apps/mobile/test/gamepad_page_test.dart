import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_power_mobile/features/discovery/domain/discovery.dart';
import 'package:pc_power_mobile/features/gamepad/controller/gamepad_controller.dart';
import 'package:pc_power_mobile/features/gamepad/domain/gamepad.dart';
import 'package:pc_power_mobile/features/gamepad/presentation/gamepad_page.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

const _pc = NearbyPc(
  id: 'game-pc',
  name: 'Game PC',
  version: 1,
  addresses: ['127.0.0.1'],
  port: 48731,
);

void main() {
  for (final size in const [Size(360, 780), Size(780, 360)]) {
    testWidgets(
      'Controller accepts two held buttons at ${size.width}×${size.height}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final controller = _TestController();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [gamepadProvider(_pc.id).overrideWith(() => controller)],
            child: MaterialApp(
              theme: PcPowerTheme.light,
              darkTheme: PcPowerTheme.dark,
              themeMode: size.width > size.height
                  ? ThemeMode.dark
                  : ThemeMode.light,
              home: const GamepadPage(pc: _pc),
            ),
          ),
        );
        await tester.ensureVisible(find.text('Connect controller'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Connect controller'));
        await tester.pumpAndSettle();
        final dpadRight = find.byKey(const ValueKey(GamepadButton.dRight));
        expect(dpadRight.hitTestable(), findsOneWidget);
        final jump = await tester.startGesture(
          tester.getCenter(find.byKey(const ValueKey(GamepadButton.a))),
        );
        final right = await tester.startGesture(tester.getCenter(dpadRight));
        await jump.up();
        await right.up();
        expect(controller.buttons, [
          (GamepadButton.a, true),
          (GamepadButton.dRight, true),
          (GamepadButton.a, false),
          (GamepadButton.dRight, false),
        ]);
        await tester.tap(find.byTooltip('Disconnect controller'));
        await tester.pumpAndSettle();
        expect(find.text('Input mode'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

class _TestController extends GamepadController {
  _TestController() : super(_pc.id);

  final buttons = <(GamepadButton, bool)>[];

  @override
  Future<void> start() async {
    state = (
      mode: state.mode,
      phase: GamepadPhase.active,
      error: null,
      player: null,
    );
  }

  @override
  void button(GamepadButton button, bool down) => buttons.add((button, down));
}
