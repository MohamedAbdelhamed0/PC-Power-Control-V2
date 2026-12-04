import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../barcode/domain/scan.dart';
import '../../clipboard/controller/clipboard_inbox.dart';
import '../../clipboard/domain/clipboard_transfer.dart';
import '../../discovery/data/android_discovery.dart';
import '../../discovery/controller/discovery_controller.dart';
import '../../discovery/domain/discovery.dart';
import '../../files/controller/files_controller.dart';
import '../../files/domain/transfer.dart';
import '../../gamepad/domain/gamepad.dart';
import '../../quick/domain/quick.dart';
import '../../remote_desktop/domain/desktop.dart';
import '../data/lan_connection.dart';
import '../data/background_connection.dart';
import '../data/trust_store.dart';
import '../domain/connection.dart';

final trustStoreProvider = Provider<TrustStore>(
  (ref) => const SecureTrustStore(),
);

final connectionRepositoryProvider = Provider<ConnectionRepository>((ref) {
  return LanConnection(
    trust: ref.watch(trustStoreProvider),
    phoneName: AndroidDiscovery.phoneName,
  );
});

final connectionProvider =
    NotifierProvider<ConnectionController, ConnectionUpdate>(
      ConnectionController.new,
    );

class ConnectionController extends Notifier<ConnectionUpdate> {
  PcSession? _session;
  StreamSubscription<ConnectionUpdate>? _events;
  StreamSubscription<void>? _clipboardEvents;
  NearbyPc? _pc;
  bool _authenticated = false;
  bool _restoring = false;
  Timer? _retry;
  int _delay = 1;
  FilesController? _files;
  final _launchId = const Uuid().v4();
  final _startupAttempted = <String>{};
  bool _foreground = false;

  NearbyPc? get activePc => _pc;

  @override
  ConnectionUpdate build() {
    BackgroundConnection.actions(
      disconnect: disconnect,
      cancel: () => _files?.cancelActive(),
    );
    ref.onDispose(() {
      _retry?.cancel();
      _close();
      BackgroundConnection.clearActions();
    });
    unawaited(
      Future<void>.microtask(() async {
        final saved = await BackgroundConnection.restore();
        if (saved == null || !ref.mounted || _pc != null) return;
        try {
          final pairing = await ref.read(trustStoreProvider).read(saved.id);
          if (pairing == null || !ref.mounted || _pc != null) return;
          _pc = saved;
          _restoring = true;
          _authenticated = true;
          _notice('Reconnecting to ${saved.name}');
          _open(saved, reconnecting: true);
        } catch (_) {
          /* A previously saved connection is optional. */
        }
      }),
    );
    return const ConnectionUpdate(ConnectionPhase.disconnected);
  }

  void connect(NearbyPc pc) {
    if (_pc?.id == pc.id &&
        (state.phase == ConnectionPhase.connected ||
            state.phase == ConnectionPhase.reconnecting)) {
      return;
    }
    _retry?.cancel();
    if (_pc?.id != pc.id) _backgroundStop();
    _pc = pc;
    _authenticated = false;
    _restoring = false;
    _delay = 1;
    _open(pc);
  }

  void _open(NearbyPc pc, {bool reconnecting = false}) {
    _close();
    state = ConnectionUpdate(
      reconnecting ? ConnectionPhase.reconnecting : ConnectionPhase.connecting,
    );
    final session = ref.read(connectionRepositoryProvider).sessionFor(pc);
    _session = session;
    if (session is ClipboardSession) {
      final clipboard = session as ClipboardSession;
      _clipboardEvents = clipboard.clipboardOffers
          .asyncMap((offer) async {
            if (!ref.mounted || !identical(_session, session)) return;
            await ref
                .read(clipboardInboxProvider.notifier)
                .receive(
                  PendingClipboard(
                    pc.id,
                    pc.name,
                    offer,
                    clipboard.acknowledgeClipboard,
                  ),
                );
          })
          .listen((_) {});
    }
    _events = session.updates.listen((update) {
      if (!ref.mounted || !identical(_session, session)) return;
      if (update.phase == ConnectionPhase.connected) {
        final first = state.phase != ConnectionPhase.connected;
        state = update;
        _authenticated = true;
        _restoring = false;
        _delay = 1;
        if (first) _runStartup();
        if (first && session is FilesConnection) {
          final files = session as FilesConnection;
          unawaited(BackgroundConnection.save(pc).catchError((Object _) {}));
          _notice('Connected to ${pc.name}');
          if (files.filesAvailable) {
            _files = ref.read(filesProvider.notifier);
            _files?.attach(pc.id, pc.name, files);
          }
        }
        return;
      }
      if (_restoring &&
          (update.phase == ConnectionPhase.compareCode ||
              update.phase == ConnectionPhase.awaitingApproval)) {
        disconnect();
        return;
      }
      if (update.phase == ConnectionPhase.disconnected) {
        final reason = update.detail;
        _files?.detach();
        if (_authenticated &&
            const {
              'connection_closed',
              'connection_timeout',
              'unreachable',
            }.contains(reason)) {
          state = ConnectionUpdate(
            ConnectionPhase.reconnecting,
            detail: reason,
          );
          _notice('Reconnecting to ${pc.name}');
          _retry = Timer(Duration(seconds: _delay), () {
            if (!ref.mounted || !identical(_session, session)) return;
            final nearby =
                ref
                    .read(discoveryProvider)
                    .pcs
                    .where((found) => found.id == pc.id)
                    .firstOrNull ??
                pc;
            _open(nearby, reconnecting: true);
          });
          _delay = (_delay * 2).clamp(1, 30);
          return;
        }
        if (reason == 'access_revoked' || reason == 'credential_rejected') {
          ref.read(clipboardInboxProvider.notifier).forget(pc.id);
          unawaited(_files?.forget(pc.id));
        }
        _authenticated = false;
        _backgroundStop();
      }
      state = update;
    });
    session.start();
  }

  void confirmCode() => _session?.confirmCode();
  void test() => _session?.test();

  void setForeground(bool foreground) {
    _foreground = foreground;
    ref.read(clipboardInboxProvider.notifier).setForeground(foreground);
    if (foreground) _runStartup();
  }

  void _runStartup() {
    final pc = _pc;
    if (!_foreground ||
        pc == null ||
        state.phase != ConnectionPhase.connected ||
        !state.quickAvailable ||
        !_startupAttempted.add(pc.id)) {
      return;
    }
    quickRequest(pc.id, 'startup', {'launchId': _launchId}).ignore();
  }

  Future<Map<String, dynamic>> quickRequest(
    String pcId,
    String op, [
    Map<String, Object> fields = const {},
  ]) {
    final session = _session;
    if (_pc?.id != pcId ||
        state.phase != ConnectionPhase.connected ||
        !state.quickAvailable ||
        session is! QuickSession) {
      return Future.error(const QuickFailure('connection_closed'));
    }
    return (session as QuickSession).quickRequest(op, fields);
  }

  Future<void> sendClipboard(String pcId, String text) async {
    final session = _session;
    if (_pc?.id != pcId ||
        state.phase != ConnectionPhase.connected ||
        !state.clipboardAvailable ||
        session is! ClipboardSession) {
      throw const ClipboardFailure('unavailable');
    }
    await (session as ClipboardSession).sendClipboard(text);
  }

  Future<ScanDelivery> sendBarcode(String pcId, String id, String text) async {
    if (_pc?.id != pcId || state.phase != ConnectionPhase.connected) {
      return ScanDelivery.disconnected;
    }
    final session = _session;
    if (!state.barcodeAvailable || session is! BarcodeSession) {
      return ScanDelivery.unsupported;
    }
    return (session as BarcodeSession).sendBarcode(id, text);
  }

  GamepadTransport? openGamepad(String pcId) {
    final session = _session;
    if (_pc?.id != pcId ||
        state.phase != ConnectionPhase.connected ||
        !state.gamepadAvailable ||
        session is! GamepadSource) {
      return null;
    }
    return (session as GamepadSource).openGamepad();
  }

  RemoteDesktopTransport? openQuickTrackpad(String pcId) {
    final session = _session;
    if (_pc?.id != pcId ||
        state.phase != ConnectionPhase.connected ||
        !state.trackpadAvailable ||
        session is! QuickTrackpadSource) {
      return null;
    }
    return (session as QuickTrackpadSource).openQuickTrackpad();
  }

  RemoteDesktopTransport? openDesktop() {
    final session = _session;
    return session is RemoteDesktopSource
        ? (session as RemoteDesktopSource).openDesktop()
        : null;
  }

  Future<void> forget(NearbyPc pc) async {
    ref.read(clipboardInboxProvider.notifier).forget(pc.id);
    disconnect();
    await _files?.forget(pc.id);
    final repository = ref.read(connectionRepositoryProvider);
    try {
      await repository.forget(pc.id);
    } catch (_) {
      if (ref.mounted) {
        state = const ConnectionUpdate(
          ConnectionPhase.disconnected,
          detail: 'storage_error',
        );
      }
      return;
    }
    if (ref.mounted && _session == null) {
      state = const ConnectionUpdate(
        ConnectionPhase.disconnected,
        detail: 'forgotten',
      );
    }
  }

  void disconnect() {
    _retry?.cancel();
    _close();
    _pc = null;
    _authenticated = false;
    _restoring = false;
    _backgroundStop();
    state = const ConnectionUpdate(ConnectionPhase.disconnected);
  }

  void leavePage() {
    if (!_authenticated && state.phase != ConnectionPhase.disconnected) {
      disconnect();
    }
  }

  void _notice(String text) =>
      unawaited(BackgroundConnection.show(text).catchError((Object _) {}));

  void _backgroundStop() {
    unawaited(BackgroundConnection.save(null).catchError((Object _) {}));
    unawaited(BackgroundConnection.stop().catchError((Object _) {}));
  }

  void _close() {
    _files?.detach();
    final session = _session;
    final events = _events;
    _session = null;
    _events = null;
    unawaited(_clipboardEvents?.cancel());
    _clipboardEvents = null;
    if (events != null) unawaited(events.cancel());
    if (session != null) unawaited(session.close());
  }
}
