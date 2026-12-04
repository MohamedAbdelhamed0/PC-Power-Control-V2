import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../connection/controller/connection_controller.dart';
import '../../discovery/domain/discovery.dart';
import '../data/scan_database.dart';
import '../domain/scan.dart';

final scanHistoryProvider = Provider<ScanHistory>((ref) => ScanDatabase());

final scanEntriesProvider = FutureProvider<List<ScanEntry>>(
  (ref) => ref.watch(scanHistoryProvider).list(),
);

final scanControllerProvider = Provider<ScanController>((ref) {
  return ScanController(
    history: ref.watch(scanHistoryProvider),
    send: ref.read(connectionProvider.notifier).sendBarcode,
    historyChanged: () {
      if (ref.mounted) ref.invalidate(scanEntriesProvider);
    },
  );
});

class ScanController {
  const ScanController({
    required this.history,
    required this.send,
    required this.historyChanged,
  });

  final ScanHistory history;
  final Future<ScanDelivery> Function(String pcId, String id, String text) send;
  final void Function() historyChanged;

  Future<({ScanEntry entry, bool deliverySaved})> record({
    required String text,
    required String format,
    required NearbyPc? pc,
  }) async {
    final scan = ScanEntry(
      id: const Uuid().v4(),
      text: text,
      format: format,
      scannedAt: DateTime.now(),
      pcName: pc?.name,
      delivery: pc == null
          ? ScanDelivery.local
          : canTypeBarcode(text)
          ? ScanDelivery.sending
          : ScanDelivery.invalidText,
    );
    await history.add(scan);
    if (scan.delivery != ScanDelivery.sending) {
      historyChanged();
      return (entry: scan, deliverySaved: true);
    }

    ScanDelivery delivery;
    try {
      delivery = await send(pc!.id, scan.id, scan.text);
    } catch (_) {
      delivery = ScanDelivery.unconfirmed;
    }
    final completed = scan.withDelivery(delivery);
    try {
      await history.updateDelivery(scan.id, delivery);
      return (entry: completed, deliverySaved: true);
    } catch (_) {
      return (entry: completed, deliverySaved: false);
    } finally {
      historyChanged();
    }
  }
}
