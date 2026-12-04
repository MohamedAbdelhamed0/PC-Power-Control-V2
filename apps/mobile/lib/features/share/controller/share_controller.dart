import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../clipboard/domain/clipboard_transfer.dart';
import '../../connection/controller/connection_controller.dart';
import '../../connection/domain/connection.dart';
import '../../discovery/controller/discovery_controller.dart';
import '../../discovery/domain/discovery.dart';
import '../../files/controller/files_controller.dart';
import '../data/android_shares.dart';
import '../domain/shared_items.dart';

final androidSharesProvider = Provider((ref) => AndroidShares().items);
final sharedItemsProvider = StreamProvider<SharedItems>(
  (ref) => ref.watch(androidSharesProvider),
);

final shareTargetsProvider = FutureProvider.autoDispose<List<NearbyPc>>((
  ref,
) async {
  final discovered = ref.watch(discoveryProvider.select((state) => state.pcs));
  final available = ref.watch(
    connectionProvider.select((state) => state.phase),
  );
  final active = ref.read(connectionProvider.notifier).activePc;
  final trust = ref.watch(trustStoreProvider);
  final paired = await Future.wait([
    for (final pc in discovered)
      trust
          .read(pc.id)
          .then(
            (saved) => saved == null ? null : pc,
            onError: (Object _) => null,
          ),
  ]);
  return {
    for (final pc in paired.nonNulls) pc.id: pc,
    if (active != null && available == ConnectionPhase.connected)
      active.id: active,
  }.values.toList(growable: false);
});

final shareSenderProvider = Provider.autoDispose((ref) => ShareSender(ref));

class ShareSender {
  const ShareSender(this._ref);
  final Ref _ref;

  Future<ConnectionUpdate> connect(NearbyPc pc) async {
    final controller = _ref.read(connectionProvider.notifier);
    var update = _ref.read(connectionProvider);
    if (controller.activePc?.id == pc.id &&
        update.phase == ConnectionPhase.connected) {
      return update;
    }
    final done = Completer<ConnectionUpdate>();
    final subscription = _ref.listen(connectionProvider, (previous, next) {
      if (done.isCompleted) return;
      if (controller.activePc?.id != pc.id) {
        done.completeError(StateError('The selected PC changed.'));
        return;
      }
      if (next.phase == ConnectionPhase.connected ||
          next.phase == ConnectionPhase.disconnected ||
          next.phase == ConnectionPhase.compareCode ||
          next.phase == ConnectionPhase.awaitingApproval) {
        done.complete(next);
      }
    });
    try {
      controller.connect(pc);
      update = await done.future.timeout(const Duration(seconds: 12));
      if (update.phase == ConnectionPhase.compareCode ||
          update.phase == ConnectionPhase.awaitingApproval) {
        controller.disconnect();
      }
      if (update.phase != ConnectionPhase.connected) {
        throw StateError(
          'Could not reconnect to ${pc.name}. Open its connection screen and try again.',
        );
      }
      return update;
    } on TimeoutException {
      throw StateError(
        'Could not reach ${pc.name}. Check that it is hosting on this network.',
      );
    } finally {
      subscription.close();
    }
  }

  Future<void> file(NearbyPc pc, SharedFile file) => _ref
      .read(filesProvider.notifier)
      .queueSharedFile(pc.id, file.id, file.uri, file.name);

  Future<void> text(NearbyPc pc, String text) async {
    if (!validClipboardText(text)) throw const ClipboardFailure('invalid_text');
    await _ref.read(connectionProvider.notifier).sendClipboard(pc.id, text);
  }
}
