import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../../../ui/mobile_widgets.dart';
import '../controller/scan_controller.dart';
import '../domain/scan.dart';

class ScanHistoryPage extends ConsumerStatefulWidget {
  const ScanHistoryPage({super.key});

  @override
  ConsumerState<ScanHistoryPage> createState() => _ScanHistoryPageState();
}

class _ScanHistoryPageState extends ConsumerState<ScanHistoryPage> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
          data: _history,
        ),
      ),
    );
  }

  Widget _history(List<ScanEntry> scans) {
    final filtered = _query.isEmpty
        ? scans
        : scans
              .where(
                (scan) =>
                    scan.text.toLowerCase().contains(_query) ||
                    scan.format.toLowerCase().contains(_query) ||
                    (scan.pcName?.toLowerCase().contains(_query) ?? false),
              )
              .toList();
    return LayoutBuilder(
      builder: (_, constraints) {
        final inset = ((constraints.maxWidth - 600) / 2)
            .clamp(16.0, double.infinity)
            .toDouble();
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, 8, inset, 12),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    MobileHeader(
                      icon: Icons.history_rounded,
                      title:
                          '${scans.length} saved ${scans.length == 1 ? 'scan' : 'scans'}',
                      detail:
                          'Codes and delivery results are stored on this phone.',
                    ),
                    if (scans.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: _search,
                        textInputAction: TextInputAction.search,
                        onChanged: (value) =>
                            setState(() => _query = value.trim().toLowerCase()),
                        decoration: InputDecoration(
                          labelText: 'Search scans',
                          prefixIcon: const Icon(Icons.search_rounded),
                          suffixIcon: _search.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Clear search',
                                  onPressed: () => setState(() {
                                    _search.clear();
                                    _query = '';
                                  }),
                                  icon: const Icon(Icons.close_rounded),
                                ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, 0, inset, 28),
              sliver: filtered.isEmpty
                  ? SliverToBoxAdapter(
                      child: scans.isEmpty
                          ? const EmptyPanel(
                              icon: Icons.qr_code_scanner_rounded,
                              title: 'No scans yet',
                              description: 'Scanned codes will appear here.',
                            )
                          : const EmptyPanel(
                              icon: Icons.search_off_rounded,
                              title: 'No matching scans',
                              description:
                                  'Try a different code, format, or PC name.',
                            ),
                    )
                  : SliverList.separated(
                      itemCount: filtered.length,
                      itemBuilder: (_, index) =>
                          ScanHistoryTile(scan: filtered[index]),
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                    ),
            ),
          ],
        );
      },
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
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SelectableText(
                  scan.text.isEmpty ? '(Empty code)' : scan.text,
                  style: const TextStyle(fontFamily: PcPowerTheme.mono),
                ),
              ),
              if (scan.text.isNotEmpty)
                IconButton(
                  tooltip: 'Copy code',
                  icon: const Icon(Icons.copy_outlined),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: scan.text));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Code copied')),
                      );
                    }
                  },
                ),
            ],
          ),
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
