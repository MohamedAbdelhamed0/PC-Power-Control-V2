import '../../barcode/domain/barcode_receiver.dart';
import '../../clipboard/domain/clipboard_delivery.dart';
import '../../quick/domain/quick_settings.dart';

class PairRequest {
  const PairRequest({
    required this.id,
    required this.phoneName,
    required this.code,
  });
  final String id;
  final String phoneName;
  final String code;
}

class PairedPhone {
  const PairedPhone({
    required this.id,
    required this.name,
    required this.connected,
    this.clipboard = false,
  });
  final String id;
  final String name;
  final bool connected;
  final bool clipboard;
}

class ActiveControl {
  const ActiveControl({
    required this.phoneName,
    this.display,
    this.trackpad = false,
  });

  final String phoneName;
  final String? display;
  final bool trackpad;
}

class HostStatus {
  const HostStatus({
    required this.name,
    required this.hosting,
    required this.phones,
    this.pending,
    this.lastTestPhone,
    this.control,
    this.files = const [],
    this.filesReceive = true,
    this.filesDirectory = '',
    this.barcodeReceiver,
    this.quickSettings,
    this.clipboardDelivery,
  });

  final String name;
  final bool hosting;
  final List<PairedPhone> phones;
  final PairRequest? pending;
  final String? lastTestPhone;
  final ActiveControl? control;
  final List<HostFile> files;
  final bool filesReceive;
  final String filesDirectory;
  final BarcodeReceiver? barcodeReceiver;
  final QuickSettings? quickSettings;
  final ClipboardDelivery? clipboardDelivery;
}

class HostFile {
  const HostFile(
    this.id,
    this.clientId,
    this.name,
    this.size,
    this.offset,
    this.outgoing,
    this.status,
  );

  factory HostFile.fromJson(Map<String, Object?> json) => HostFile(
    json['id'] as String,
    json['clientId'] as String,
    json['name'] as String,
    json['size'] as int,
    json['offset'] as int,
    json['outgoing'] as bool,
    json['status'] as String,
  );

  final String id, clientId, name, status;
  final int size, offset;
  final bool outgoing;
}

abstract interface class HostFiles {
  Future<void> queueFiles(String clientId, List<String> paths);
  Future<void> cancelFile(String id);
  Future<void> setFilePreferences({bool? receive, String? directory});
}

sealed class HostEvent {
  const HostEvent();
}

class HostChanged extends HostEvent {
  const HostChanged(this.status);
  final HostStatus status;
}

class HostFailed extends HostEvent {
  const HostFailed(this.message, {this.exited = false});
  final String message;
  final bool exited;
}

abstract interface class HostRepository {
  Stream<HostEvent> get events;
  Future<void> open();
  Future<void> start();
  Future<void> stop();
  Future<void> endControl();
  Future<void> setBarcodeReceiver(String? clientId, BarcodeSuffix suffix);
  Future<void> decide(String requestId, bool approve);
  Future<void> revoke(String clientId);
  Future<void> close();
}
