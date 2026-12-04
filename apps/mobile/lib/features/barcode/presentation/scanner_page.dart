import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../../../ui/mobile_widgets.dart';
import '../../connection/controller/connection_controller.dart';
import '../../connection/domain/connection.dart';
import '../../discovery/domain/discovery.dart';
import '../controller/scan_controller.dart';
import '../domain/scan.dart';
import 'camera_scan_view.dart';
import 'scan_history_page.dart';

class ScannerPage extends ConsumerStatefulWidget {
  const ScannerPage({super.key, this.pc});

  final NearbyPc? pc;

  @override
  ConsumerState<ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends ConsumerState<ScannerPage> {
  bool _cameraOpen = false;
  bool _saving = false;
  bool _deliverySaved = true;
  CapturedCode? _unsaved;
  ScanEntry? _last;

  Future<void> _save(CapturedCode capture) async {
    setState(() {
      _cameraOpen = false;
      _saving = true;
      _unsaved = null;
      _last = null;
    });
    try {
      final result = await ref
          .read(scanControllerProvider)
          .record(text: capture.text, format: capture.format, pc: widget.pc);
      if (mounted) {
        setState(() {
          _last = result.entry;
          _deliverySaved = result.deliverySaved;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _unsaved = capture);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pc = widget.pc;
    final connection = ref.watch(connectionProvider);
    final connected =
        connection.phase == ConnectionPhase.connected &&
        ref.read(connectionProvider.notifier).activePc?.id == pc?.id;
    return MobilePage(
      title: const Text('Barcode scanner'),
      children: [
        MobileHeader(
          icon: Icons.qr_code_scanner_rounded,
          title: pc?.name ?? 'Scan on this phone',
          detail: pc == null
              ? 'Scans are saved to history on this phone.'
              : !connected
              ? 'Scans stay on this phone while the PC is offline.'
              : connection.barcodeAvailable
              ? 'Enable the receiver on Windows and focus the destination field.'
              : 'Update PC Power Control on Windows to receive scans.',
          status: pc == null
              ? null
              : connected
              ? 'Connected'
              : 'PC disconnected',
          active: connected,
        ),
        const SizedBox(height: 16),
        if (_cameraOpen) ...[
          const MobileNotice(
            'Center one barcode or QR code in the frame.',
            icon: Icons.center_focus_strong_rounded,
          ),
          const SizedBox(height: 12),
          CameraScanView(onCaptured: _save),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () => setState(() => _cameraOpen = false),
            child: const Text('Cancel scan'),
          ),
        ] else if (_saving) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 12),
          const Text('Saving scan and checking delivery…'),
        ] else if (_unsaved case final unsaved?) ...[
          const EmptyPanel(
            icon: Icons.error_outline_rounded,
            title: 'Couldn’t save the scan',
            description: 'Free up space if needed, then try saving again.',
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () => _save(unsaved),
            child: const Text('Save scan again'),
          ),
          OutlinedButton(
            onPressed: () => setState(() => _unsaved = null),
            child: const Text('Discard scan'),
          ),
        ] else ...[
          if (_last case final scan?) ...[
            const SectionTitle('Last scan'),
            const SizedBox(height: 8),
            ScanHistoryTile(scan: scan),
            if (!_deliverySaved) ...[
              const SizedBox(height: 8),
              const Text('The delivery result could not be saved in history.'),
            ],
            const SizedBox(height: 16),
          ],
          FilledButton.icon(
            onPressed: () => setState(() => _cameraOpen = true),
            icon: const Icon(Icons.qr_code_scanner_rounded),
            label: Text(_last == null ? 'Open camera' : 'Scan next code'),
          ),
        ],
        if (!_cameraOpen) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => context.push<void>('/scan-history'),
            icon: const Icon(Icons.history_rounded),
            label: const Text('Scan history'),
          ),
        ],
      ],
    );
  }
}
