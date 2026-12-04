import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

typedef CapturedCode = ({String text, String format});

class CameraScanView extends StatefulWidget {
  const CameraScanView({super.key, required this.onCaptured});

  final ValueChanged<CapturedCode> onCaptured;

  @override
  State<CameraScanView> createState() => _CameraScanViewState();
}

class _CameraScanViewState extends State<CameraScanView>
    with WidgetsBindingObserver {
  static const _formats = {
    BarcodeFormat.qrCode: 'QR code',
    BarcodeFormat.code128: 'Code 128',
    BarcodeFormat.code39: 'Code 39',
    BarcodeFormat.code93: 'Code 93',
    BarcodeFormat.codabar: 'Codabar',
    BarcodeFormat.ean13: 'EAN-13',
    BarcodeFormat.ean8: 'EAN-8',
    BarcodeFormat.itf14: 'ITF',
    BarcodeFormat.upcA: 'UPC-A',
    BarcodeFormat.upcE: 'UPC-E',
  };

  late final _camera = MobileScannerController(
    autoStart: false,
    formats: _formats.keys.toList(),
  );
  bool _captured = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_camera.start());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_captured || !_camera.value.hasCameraPermission) return;
    if (state == AppLifecycleState.resumed) {
      unawaited(_camera.start());
    } else if (state == AppLifecycleState.inactive) {
      unawaited(_camera.stop());
    }
  }

  void _detect(BarcodeCapture capture) {
    if (!mounted ||
        _captured ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    for (final barcode in capture.barcodes) {
      final text = barcode.rawValue;
      final format = _formats[barcode.format];
      if (text == null || format == null) continue;
      _captured = true;
      widget.onCaptured((text: text, format: format));
      return;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_camera.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(20),
    child: SizedBox(
      height: 280,
      child: MobileScanner(
        controller: _camera,
        onDetect: _detect,
        overlayBuilder: (context, constraints) => Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(child: CustomPaint(painter: const _ScanGuide())),
            Positioned(
              top: 10,
              right: 10,
              child: ValueListenableBuilder<MobileScannerState>(
                valueListenable: _camera,
                builder: (context, state, _) {
                  if (state.torchState == TorchState.unavailable) {
                    return const SizedBox.shrink();
                  }
                  final enabled = state.torchState == TorchState.on;
                  return IconButton.filled(
                    style: IconButton.styleFrom(
                      backgroundColor: PcPowerTheme.ink,
                      foregroundColor: PcPowerTheme.mint,
                    ),
                    tooltip: enabled
                        ? 'Turn flashlight off'
                        : 'Turn flashlight on',
                    onPressed: state.isRunning ? _camera.toggleTorch : null,
                    icon: Icon(
                      enabled
                          ? Icons.flashlight_off_rounded
                          : Icons.flashlight_on_rounded,
                    ),
                  );
                },
              ),
            ),
          ],
        ),

        onDetectError: (_, _) {},
        placeholderBuilder: (_) =>
            const Center(child: CircularProgressIndicator()),
        errorBuilder: (context, error) {
          final denied =
              error.errorCode == MobileScannerErrorCode.permissionDenied;
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                EmptyPanel(
                  icon: Icons.no_photography_outlined,
                  title: denied
                      ? 'Camera permission needed'
                      : 'Camera unavailable',
                  description: denied
                      ? 'Allow Camera for PC Power Control in Android Settings, then try again.'
                      : 'Check that this device has a camera and close other apps using it.',
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: _camera.start,
                  child: const Text('Try again'),
                ),
              ],
            ),
          );
        },
      ),
    ),
  );
}

class _ScanGuide extends CustomPainter {
  const _ScanGuide();

  @override
  void paint(Canvas canvas, Size size) {
    final guide = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: size.width * .72,
      height: size.height * .56,
    );
    final shade = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(RRect.fromRectAndRadius(guide, const Radius.circular(14)));
    canvas.drawPath(shade, Paint()..color = Colors.black38);
    canvas.drawRRect(
      RRect.fromRectAndRadius(guide, const Radius.circular(14)),
      Paint()
        ..color = PcPowerTheme.mint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(covariant _ScanGuide oldDelegate) => false;
}
