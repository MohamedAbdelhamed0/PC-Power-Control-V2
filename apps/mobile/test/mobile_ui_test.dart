import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_power_mobile/features/barcode/controller/scan_controller.dart';
import 'package:pc_power_mobile/features/barcode/domain/scan.dart';
import 'package:pc_power_mobile/features/barcode/presentation/scan_history_page.dart';
import 'package:pc_power_mobile/ui/mobile_widgets.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

void main() {
  for (final theme in [PcPowerTheme.light, PcPowerTheme.dark]) {
    testWidgets(
      'Scan history searches and copies in ${theme.brightness.name}',
      (tester) async {
        tester.view.physicalSize = const Size(340, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String? copied;
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              scanEntriesProvider.overrideWith(
                (ref) => [
                  ScanEntry(
                    id: 'one',
                    text: ' 00125 ',
                    format: 'EAN-13',
                    scannedAt: DateTime(2026, 12, 4),
                    pcName: 'Office PC',
                    delivery: ScanDelivery.typed,
                  ),
                  ScanEntry(
                    id: 'two',
                    text: 'example.test',
                    format: 'QR code',
                    scannedAt: DateTime(2026, 12, 3),
                    delivery: ScanDelivery.local,
                  ),
                ],
              ),
            ],
            child: MaterialApp(theme: theme, home: const ScanHistoryPage()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byTooltip('Copy code'), findsNWidgets(2));

        await tester.enterText(find.byType(TextField), ' OFFICE ');
        await tester.pumpAndSettle();
        expect(find.byTooltip('Copy code'), findsOneWidget);
        await tester.tap(find.byTooltip('Copy code'));
        await tester.pumpAndSettle();
        expect(copied, ' 00125 ');

        await tester.enterText(find.byType(TextField), 'missing');
        await tester.pumpAndSettle();
        expect(find.text('No matching scans'), findsOneWidget);
        await tester.tap(find.byTooltip('Clear search'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Copy code'), findsNWidgets(2));
      },
    );
  }

  testWidgets(
    'Feature tools remain readable with larger text on a narrow phone',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: PcPowerTheme.dark,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: const MobilePage(
            title: Text('Work PC'),
            children: [
              MobileHeader(
                icon: Icons.desktop_windows_outlined,
                title: 'Work PC',
                status: 'Connected',
                active: true,
              ),
              FeatureTiles(
                children: [
                  FeatureTile(
                    icon: Icons.folder_outlined,
                    title: 'Files',
                    detail: 'Send and receive files',
                  ),
                  FeatureTile(
                    icon: Icons.slideshow_outlined,
                    title: 'Presentation',
                    detail: 'Navigate slides and track elapsed time',
                  ),
                ],
              ),
            ],
          ),
        ),
      );
      final first = tester.getTopLeft(find.text('Files'));
      final second = tester.getTopLeft(find.text('Presentation'));
      expect(first.dx, second.dx);
      expect(second.dy, greaterThan(first.dy));
      expect(tester.takeException(), isNull);
    },
  );
}
