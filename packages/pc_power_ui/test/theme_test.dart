import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

void main() {
  for (final theme in [PcPowerTheme.light, PcPowerTheme.dark]) {
    test(
      'Text and action colors have contrast in ${theme.brightness.name}',
      () {
        final colors = theme.colorScheme;
        for (final (foreground, background) in [
          (colors.onSurface, colors.surface),
          (colors.onSurfaceVariant, colors.surfaceContainerLow),
          (colors.onPrimary, colors.primary),
          (colors.onPrimaryContainer, colors.primaryContainer),
        ]) {
          final first = foreground.computeLuminance() + .05;
          final second = background.computeLuminance() + .05;
          final ratio = first > second ? first / second : second / first;
          expect(ratio, greaterThanOrEqualTo(4.5));
        }
      },
    );
    testWidgets('Pairing code renders in ${theme.brightness.name}', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const Scaffold(body: PairingCode('08314277')),
        ),
      );
      final code = tester.widget<SelectableText>(find.byType(SelectableText));
      expect(code.data, '0831 4277');
      expect(code.style!.color, theme.colorScheme.onPrimaryContainer);
      expect(code.style!.fontFamily, PcPowerTheme.mono);
    });
  }
}
