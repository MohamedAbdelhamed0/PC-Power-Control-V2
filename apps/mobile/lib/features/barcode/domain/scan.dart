import 'dart:convert';

const maxBarcodeTextBytes = 4000;
final _controlCharacters = RegExp(r'[\x00-\x1f\x7f-\x9f]');

bool canTypeBarcode(String text) =>
    text.isNotEmpty &&
    !_controlCharacters.hasMatch(text) &&
    utf8.encode(text).length <= maxBarcodeTextBytes;

enum ScanDelivery {
  local,
  sending,
  typed,
  disconnected,
  unsupported,
  receiverDisabled,
  invalidText,
  noFocus,
  inputBlocked,
  inputPartial,
  unconfirmed;

  static ScanDelivery fromReply(Map<String, dynamic> message) =>
      switch ((message['status'], message['code'])) {
        ('typed', null) => typed,
        ('rejected', 'receiver_disabled') => receiverDisabled,
        ('rejected', 'invalid_text') => invalidText,
        ('rejected', 'no_focus') => noFocus,
        ('rejected', 'input_blocked') => inputBlocked,
        ('rejected', 'input_partial') => inputPartial,
        _ => unconfirmed,
      };
}

class ScanEntry {
  const ScanEntry({
    required this.id,
    required this.text,
    required this.format,
    required this.scannedAt,
    required this.delivery,
    this.pcName,
  });

  final String id, text, format;
  final String? pcName;
  final DateTime scannedAt;
  final ScanDelivery delivery;

  ScanEntry withDelivery(ScanDelivery result) => ScanEntry(
    id: id,
    text: text,
    format: format,
    scannedAt: scannedAt,
    pcName: pcName,
    delivery: result,
  );
}

abstract interface class ScanHistory {
  Future<List<ScanEntry>> list();
  Future<void> add(ScanEntry scan);
  Future<void> updateDelivery(String id, ScanDelivery result);
}

abstract interface class BarcodeSession {
  Future<ScanDelivery> sendBarcode(String id, String text);
}
