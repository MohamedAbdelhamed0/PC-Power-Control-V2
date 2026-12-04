import 'dart:io';

import 'package:flutter/services.dart';

import '../domain/discovery.dart';

class AndroidDiscovery implements DiscoveryRepository {
  static const _events = EventChannel('pc_power/discovery');
  static const _methods = MethodChannel('pc_power/android');

  static final _id = RegExp(r'^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$');

  @override
  Stream<DiscoveryEvent> get events => _events
      .receiveBroadcastStream()
      .map(_decode)
      .where((event) => event != null)
      .cast<DiscoveryEvent>();

  @override
  Future<void> refresh() => _methods.invokeMethod<void>('refresh');

  static Future<String> phoneName() async {
    final model = await _methods.invokeMethod<String>('phoneName');
    final name = (model ?? 'Android phone').trim();
    return name.isEmpty
        ? 'Android phone'
        : String.fromCharCodes(name.runes.take(48));
  }

  DiscoveryEvent? _decode(dynamic raw) {
    if (raw is! Map) return null;
    final key = raw['key'];
    switch (raw['type']) {
      case 'reset':
        return const DiscoveryReset();
      case 'error':
        return const DiscoveryFailed(
          'Could not search the local network. Try refreshing.',
        );
      case 'lost':
        return key is String ? PcLost(key) : null;
      case 'found':
        final id = raw['id'];
        final name = raw['name'];
        final port = raw['port'];
        final version = int.tryParse(raw['version']?.toString() ?? '');
        final addresses = (raw['addresses'] as List? ?? const [])
            .whereType<String>()
            .where(
              (address) =>
                  InternetAddress.tryParse(address)?.type ==
                  InternetAddressType.IPv4,
            )
            .toList(growable: false);
        if (key is! String ||
            id is! String ||
            !_id.hasMatch(id) ||
            name is! String ||
            name.trim().isEmpty ||
            port is! int ||
            port < 1 ||
            port > 65535 ||
            addresses.isEmpty ||
            version == null) {
          return null;
        }
        return PcFound(
          key,
          NearbyPc(
            id: id,
            name: name,
            version: version,
            addresses: addresses,
            port: port,
          ),
        );
      default:
        return null;
    }
  }
}
