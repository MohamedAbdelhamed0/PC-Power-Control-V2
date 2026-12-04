import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../controller/scan_controller.dart';
import '../domain/scan.dart';

class ScanHistoryPage extends ConsumerWidget {
  const ScanHistoryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(scanEntriesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Scan history')),
      body: SafeArea(
        top: false,
        child: history.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const EmptyPanel(
                icon: Icons.error_outline_rounded,
                title: 'Scan history unavailable',
                description: 'The phone could not open its scan history.',
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () => ref.invalidate(scanEntriesProvider),
                child: const Text('Try again'),
              ),
            ],
          ),
          data: (scans) => scans.isEmpty
              ? ListView(
                  padding: const EdgeInsets.all(16),
                  children: const [
                    EmptyPanel(
                      icon: Icons.history_rounded,
                      title: 'No scans yet',
                      description: 'Scanned codes will appear here.',
                    ),
                  ],
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: scans.length,
                  itemBuilder: (_, index) =>
                      ScanHistoryTile(scan: scans[index]),
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                ),
        ),
      ),
    );
  }
}

class ScanHistoryTile extends StatelessWidget {
  const ScanHistoryTile({super.key, required this.scan});

  final ScanEntry scan;

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final day = localizations.formatShortDate(scan.scannedAt);
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(scan.scannedAt),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final (label, detail) = switch (scan.delivery) {
      ScanDelivery.local => ('Saved on phone', null),
      ScanDelivery.sending => ('Awaiting confirmation', null),
      ScanDelivery.typed => ('Typed on PC', null),
      ScanDelivery.disconnected => ('PC disconnected', 'Saved on this phone.'),
      ScanDelivery.unsupported => (
        'Receiver unavailable',
        'Update PC Power Control on Windows.',
      ),
      ScanDelivery.receiverDisabled => (
        'Receiver off for this phone',
        'Select this phone and enable the receiver on Windows.',
      ),
      ScanDelivery.invalidText => (
        'Text could not be sent',
        'Windows accepts up to 4,000 UTF-8 bytes without control characters.',
      ),
      ScanDelivery.noFocus => (
        'No Windows input focus',
        'Unlock Windows and click the field you want to type into.',
      ),
      ScanDelivery.inputBlocked => (
        'Windows blocked typing',
        'Release modifier keys and check that the target app accepts input.',
      ),
      ScanDelivery.inputPartial => (
        'Windows may have typed part of the scan',
        'Check the target field before scanning again.',
      ),
      ScanDelivery.unconfirmed => (
        'Delivery unconfirmed',
        'Check the target field before scanning again.',
      ),
    };
    return PcPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatusLabel(
            label: label,
            icon: scan.delivery == ScanDelivery.typed
                ? Icons.check_rounded
                : Icons.qr_code_rounded,
            active: scan.delivery == ScanDelivery.typed,
          ),
          const SizedBox(height: 8),
          SelectableText(scan.text.isEmpty ? '(Empty code)' : scan.text),
          const SizedBox(height: 8),
          Text(
            [scan.format, ?scan.pcName, '$day $time'].join(' · '),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (detail != null) ...[const SizedBox(height: 8), Text(detail)],
        ],
      ),
    );
  }
}
