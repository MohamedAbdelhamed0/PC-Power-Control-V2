import 'package:flutter/services.dart';

import '../domain/desktop_settings.dart';

class WindowsSettings {
  static const _channel = MethodChannel('pc_power/windows_settings');

  Future<DesktopSettings> read() async {
    final settings = await _channel.invokeMapMethod<String, bool>(
      'getSettings',
    );
    return DesktopSettings(
      launchAtSignIn: settings!['launchAtSignIn']!,
      minimizeToTray: settings['minimizeToTray']!,
    );
  }

  Future<void> set(DesktopPreference preference, bool enabled) =>
      _channel.invokeMethod<void>(switch (preference) {
        DesktopPreference.launchAtSignIn => 'setLaunchAtSignIn',
        DesktopPreference.minimizeToTray => 'setMinimizeToTray',
      }, enabled);
}
