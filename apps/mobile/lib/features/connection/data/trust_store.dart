import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class PairedPc {
  const PairedPc(this.clientId, this.fingerprint, this.token);
  final String clientId;
  final String fingerprint;
  final String token;
}

abstract interface class TrustStore {
  Future<PairedPc?> read(String hostId);
  Future<void> save(String hostId, PairedPc pc);
  Future<void> forget(String hostId);
}

class SecureTrustStore implements TrustStore {
  const SecureTrustStore();

  static const _storage = FlutterSecureStorage();

  String _key(String hostId) => 'pc-power-v1/$hostId';

  @override
  Future<PairedPc?> read(String hostId) async {
    final value = await _storage.read(key: _key(hostId));
    if (value == null) return null;
    final data = jsonDecode(value) as Map<String, dynamic>;
    return PairedPc(
      data['clientId'] as String,
      data['fingerprint'] as String,
      data['token'] as String,
    );
  }

  @override
  Future<void> save(String hostId, PairedPc pc) => _storage.write(
    key: _key(hostId),
    value: jsonEncode({
      'clientId': pc.clientId,
      'fingerprint': pc.fingerprint,
      'token': pc.token,
    }),
  );

  @override
  Future<void> forget(String hostId) => _storage.delete(key: _key(hostId));
}
