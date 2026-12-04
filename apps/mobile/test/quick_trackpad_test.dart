import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_power_mobile/features/remote_desktop/domain/desktop.dart';
import 'package:pc_power_mobile/features/remote_desktop/presentation/quick_trackpad.dart';

void main() {
  testWidgets(
    'Quick trackpad distinguishes click, right-click, scroll, and drag',
    (tester) async {
      final clicks = <MouseButton>[];
      final moves = <Offset>[];
      final scroll = <int>[];
      final drag = <bool>[];
      Future<void> show(MouseTool tool) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: 300,
                child: QuickTrackpad(
                  tool: tool,
                  move: moves.add,
                  click: clicks.add,
                  press: () => drag.add(true),
                  release: () => drag.add(false),
                  scroll: scroll.add,
                ),
              ),
            ),
          ),
        ),
      );
      await show(MouseTool.pointer);
      final center = tester.getCenter(find.byType(QuickTrackpad));
      await tester.tapAt(center);
      final one = await tester.startGesture(center - const Offset(12, 0));
      final two = await tester.startGesture(center + const Offset(12, 0));
      await one.up();
      await two.up();
      expect(clicks, [MouseButton.left, MouseButton.right]);

      final left = await tester.startGesture(center - const Offset(12, 0));
      final right = await tester.startGesture(center + const Offset(12, 0));
      await left.moveBy(const Offset(0, 30));
      await right.moveBy(const Offset(0, 30));
      await left.up();
      await right.up();
      expect(scroll, [-1]);
      expect(moves, isEmpty);
      expect(clicks, hasLength(2));

      await show(MouseTool.drag);
      final held = await tester.startGesture(center);
      await held.moveBy(const Offset(24, 12));
      await held.cancel();
      expect(drag, [true, false]);
      expect(moves, [const Offset(24, 12)]);
    },
  );
}
