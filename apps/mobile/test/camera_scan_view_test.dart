import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:pc_power_mobile/features/barcode/presentation/camera_scan_view.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'Camera permission and one capture per opening in ${brightness.name}',
      (tester) async {
        final original = MobileScannerPlatform.instance;
        final platform = _Camera();
        MobileScannerPlatform.instance = platform;
        addTearDown(() async {
          MobileScannerPlatform.instance = original;
          await platform.captures.close();
        });
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        final scans = <CapturedCode>[];
        Widget scanner(Key key) => MaterialApp(
          theme: brightness == Brightness.light
              ? PcPowerTheme.light
              : PcPowerTheme.dark,
          home: Scaffold(
            body: CameraScanView(key: key, onCaptured: scans.add),
          ),
        );
        await tester.pumpWidget(scanner(const ValueKey(1)));
        await tester.pumpAndSettle();
        expect(find.text('Camera permission needed'), findsOneWidget);
        platform.denied = false;
        await tester.tap(find.widgetWithText(OutlinedButton, 'Try again'));
        await tester.pumpAndSettle();

        const capture = BarcodeCapture(
          barcodes: [
            Barcode(format: BarcodeFormat.qrCode, rawValue: '  00123 / café  '),
            Barcode(format: BarcodeFormat.code128, rawValue: '001234'),
          ],
        );
        platform.captures
          ..add(capture)
          ..add(capture);
        await tester.pump();
        expect(scans, [(text: '  00123 / café  ', format: 'QR code')]);

        await tester.pumpWidget(scanner(const ValueKey(2)));
        await tester.pumpAndSettle();
        platform.captures.add(
          const BarcodeCapture(
            barcodes: [
              Barcode(format: BarcodeFormat.code128, rawValue: '001234'),
            ],
          ),
        );
        await tester.pump();
        expect(scans.last, (text: '001234', format: 'Code 128'));
        expect(scans, hasLength(2));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }
}

class _Camera extends MobileScannerPlatform {
  final captures = StreamController<BarcodeCapture>.broadcast();
  bool denied = true;

  @override
  Stream<BarcodeCapture?> get barcodesStream => captures.stream;

  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();

  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions options) async {
    if (denied) {
      throw const MobileScannerException(
        errorCode: MobileScannerErrorCode.permissionDenied,
      );
    }
    return const MobileScannerViewAttributes(
      cameraDirection: CameraFacing.back,
      currentTorchMode: TorchState.off,
      size: Size(640, 480),
    );
  }

  @override
  Widget buildCameraView() => const SizedBox(width: 640, height: 480);

  @override
  Future<void> dispose() async {}
}
