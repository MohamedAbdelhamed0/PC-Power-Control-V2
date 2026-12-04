import 'dart:convert';

import 'package:flutter/services.dart';

import '../../discovery/domain/discovery.dart';

class BackgroundConnection {
  static const _android = MethodChannel('pc_power/android');
  static const _background = MethodChannel('pc_power/background');

  static void actions({
    required VoidCallback disconnect,
    required VoidCallback cancel,
  }) {
    _background.setMethodCallHandler((call) async {
      if (call.method == 'disconnect') disconnect();
      if (call.method == 'cancelTransfer') cancel();
    });
  }

  static void clearActions() => _background.setMethodCallHandler(null);

  static Future<void> show(String text, {int? progress}) async {
    try {
      await _background.invokeMethod<void>('show', {
        'text': text,
        'progress': ?progress,
      });
    } on MissingPluginException {
      return;
    }
  }

  static Future<void> stop() async {
    try {
      await _background.invokeMethod<void>('stop');
    } on MissingPluginException {
      return;
    }
  }

  static Future<void> save(NearbyPc? pc) async {
    try {
      await _android.invokeMethod<void>(
        'saveActiveHost',
        pc == null
            ? null
            : jsonEncode({
                'id': pc.id,
                'name': pc.name,
                'version': pc.version,
                'addresses': pc.addresses,
                'port': pc.port,
              }),
      );
    } on MissingPluginException {
      return;
    }
  }

  static Future<NearbyPc?> restore() async {
    try {
      final saved = await _android.invokeMethod<String>('activeHost');
      if (saved == null) return null;
      final map = jsonDecode(saved) as Map;
      return NearbyPc(
        id: map['id'] as String,
        name: map['name'] as String,
        version: map['version'] as int,
        addresses: (map['addresses'] as List).cast<String>(),
        port: map['port'] as int,
      );
    } catch (_) {
      return null;
    }
  }
}
