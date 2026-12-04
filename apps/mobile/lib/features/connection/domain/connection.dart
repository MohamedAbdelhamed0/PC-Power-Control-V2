import '../../discovery/domain/discovery.dart';

enum ConnectionPhase {
  connecting,
  reconnecting,
  compareCode,
  awaitingApproval,
  connected,
  disconnected,
}

class ConnectionUpdate {
  const ConnectionUpdate(
    this.phase, {
    this.code,
    this.detail,
    this.roundTrip,
    this.testing = false,
    this.desktopAvailable = false,
    this.gamepadAvailable = false,
    this.gamepadCoopAvailable = false,
    this.trackpadAvailable = false,
    this.filesAvailable = false,
    this.barcodeAvailable = false,
    this.quickAvailable = false,
    this.clipboardAvailable = false,
    this.presentationAvailable = false,
  });

  final ConnectionPhase phase;
  final String? code;
  final String? detail;
  final Duration? roundTrip;
  final bool testing;
  final bool desktopAvailable;
  final bool gamepadAvailable;
  final bool gamepadCoopAvailable;
  final bool trackpadAvailable;
  final bool filesAvailable;
  final bool barcodeAvailable;
  final bool quickAvailable;
  final bool clipboardAvailable;
  final bool presentationAvailable;
}

abstract interface class PcSession {
  Stream<ConnectionUpdate> get updates;
  void start();
  void confirmCode();
  void test();
  Future<void> close();
}

abstract interface class ConnectionRepository {
  PcSession sessionFor(NearbyPc pc);
  Future<void> forget(String hostId);
}
