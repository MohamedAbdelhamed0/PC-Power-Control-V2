import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../clipboard/domain/clipboard_transfer.dart';

const protocolVersion = 1;
const maxMessage = 8192;

class ProtocolFailure implements Exception {
  const ProtocolFailure(this.code);
  final String code;
}

Map<String, Object?> encodeMessage(
  String type, [
  Map<String, Object?> fields = const {},
]) {
  return {'v': protocolVersion, 'type': type, ...fields};
}

Map<String, dynamic> decodeMessage(
  dynamic frame, {
  bool authenticated = false,
}) {
  final limit = authenticated ? maxClipboardFrame : maxMessage;
  if (frame is! String || frame.length > limit) {
    throw const ProtocolFailure('invalid_message');
  }
  final dynamic value;
  try {
    value = jsonDecode(frame);
  } on FormatException {
    throw const ProtocolFailure('invalid_message');
  }
  if (value is! Map<String, dynamic> || value['type'] is! String) {
    throw const ProtocolFailure('invalid_message');
  }
  if (frame.length > maxMessage && value['type'] != 'clipboard_offer') {
    throw const ProtocolFailure('invalid_message');
  }
  if (value['v'] != protocolVersion) {
    throw const ProtocolFailure('incompatible_version');
  }
  if (value['type'] == 'error') {
    throw ProtocolFailure(
      value['code'] is String ? value['code'] as String : 'invalid_message',
    );
  }
  return value;
}

class PairingTranscript {
  const PairingTranscript(this.fingerprint, this.hostId, this.clientId);

  final String fingerprint;
  final String hostId;
  final String clientId;

  Digest _hash(String role, List<int> nonces) {
    final prefix = 'pc-power-v1/$role/$fingerprint/$hostId/$clientId/';
    return sha256.convert([...utf8.encode(prefix), ...nonces]);
  }

  String commitment(String role, List<int> nonce) =>
      _hash(role, nonce).toString();

  String comparisonCode(List<int> phoneNonce, List<int> hostNonce) {
    final bytes = Uint8List.fromList(
      _hash('code', [...phoneNonce, ...hostNonce]).bytes,
    );
    final number = ByteData.sublistView(bytes).getUint32(0);
    return (number % 100000000).toString().padLeft(8, '0');
  }
}
