import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../barcode/domain/barcode_receiver.dart';
import '../../clipboard/data/windows_clipboard.dart';
import '../../clipboard/domain/clipboard_delivery.dart';
import '../../quick/domain/quick_settings.dart';
import '../data/process_host.dart';
import '../domain/host.dart';

final hostRepositoryProvider = Provider<HostRepository>((ref) {
  final repository = ProcessHost();
  ref.onDispose(() => unawaited(repository.close()));
  return repository;
});

final hostProvider = NotifierProvider<HostController, HostView>(
  HostController.new,
);

class HostView {
  const HostView({this.status, this.busy = false, this.error});
  final HostStatus? status;
  final bool busy;
  final String? error;
}

class HostController extends Notifier<HostView> {
  @override
  HostView build() {
    final repository = ref.watch(hostRepositoryProvider);
    final subscription = repository.events.listen((event) {
      if (!ref.mounted) return;
      state = switch (event) {
        HostChanged(:final status) => HostView(status: status),
        HostFailed(:final message, :final exited) => HostView(
          status: exited ? null : state.status,
          error: message,
        ),
      };
    });
    ref.onDispose(() => unawaited(subscription.cancel()));
    unawaited(
      Future.microtask(() async {
        if (ref.mounted) await load();
      }),
    );
    return const HostView(busy: true);
  }

  Future<void> load() =>
      _perform(() => ref.read(hostRepositoryProvider).open());
  Future<void> start() =>
      _perform(() => ref.read(hostRepositoryProvider).start());
  Future<void> stop() =>
      _perform(() => ref.read(hostRepositoryProvider).stop());
  Future<void> endControl() =>
      _perform(() => ref.read(hostRepositoryProvider).endControl());
  Future<void> sendClipboard(String phoneId) => _perform(() async {
    final repository = ref.read(hostRepositoryProvider);
    if (repository is! HostClipboard) {
      throw StateError('Update the Windows host to send clipboard text.');
    }
    final text = await readClipboardText();
    if (text == null || text.isEmpty) {
      throw StateError('Copy some text or a link first.');
    }
    if (!validClipboardText(text)) {
      throw StateError('Choose up to 32 KiB of plain text or a link.');
    }
    await (repository as HostClipboard).sendClipboard(phoneId, text);
  });

  Future<void> quick(String type, [Map<String, Object> fields = const {}]) =>
      _perform(() {
        final repository = ref.read(hostRepositoryProvider);
        if (repository is! HostQuickActions) {
          throw StateError('The Windows host does not support quick actions.');
        }
        return (repository as HostQuickActions).quickCommand(type, fields);
      });

  Future<void> setBarcodeReceiver(String? clientId, BarcodeSuffix suffix) =>
      _perform(
        () => ref
            .read(hostRepositoryProvider)
            .setBarcodeReceiver(clientId, suffix),
      );
  Future<void> decide(PairRequest request, bool approve) => _perform(
    () => ref.read(hostRepositoryProvider).decide(request.id, approve),
  );
  Future<void> revoke(PairedPhone phone) =>
      _perform(() => ref.read(hostRepositoryProvider).revoke(phone.id));

  Future<void> _perform(Future<void> Function() action) async {
    state = HostView(status: state.status, busy: true);
    try {
      await action();
    } catch (error) {
      if (ref.mounted) {
        state = HostView(status: state.status, error: error.toString());
      }
    }
  }
}
