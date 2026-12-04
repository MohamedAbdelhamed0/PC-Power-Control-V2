import 'package:flutter/services.dart';

class WindowsElevation {
  static const _channel = MethodChannel('pc_power/windows_elevation');

  Future<bool> isElevated() => _call('isElevated');

  Future<bool> restartElevated() => _call('restartElevated');

  Future<bool> _call(String method) async {
    final result = await _channel.invokeMethod<bool>(method);
    if (result == null) throw StateError('No Windows elevation response.');
    return result;
  }
}
