import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/windows_settings.dart';
import '../domain/desktop_settings.dart';

final settingsProvider =
    AsyncNotifierProvider<SettingsController, SettingsView>(
      SettingsController.new,
      retry: (_, _) => null,
    );

class SettingsView {
  const SettingsView(
    this.settings, {
    this.saving = false,
    this.saveFailed = false,
  });

  final DesktopSettings settings;
  final bool saving;
  final bool saveFailed;
}

class SettingsController extends AsyncNotifier<SettingsView> {
  final _windows = WindowsSettings();

  @override
  Future<SettingsView> build() async => SettingsView(await _windows.read());

  Future<void> set(DesktopPreference preference, bool enabled) async {
    final view = state.value;
    if (view == null || view.saving) return;
    final settings = view.settings;
    state = AsyncData(SettingsView(settings, saving: true));
    try {
      await _windows.set(preference, enabled);
      if (ref.mounted) {
        state = AsyncData(
          SettingsView(settings.withPreference(preference, enabled)),
        );
      }
    } catch (_) {
      if (ref.mounted) {
        state = AsyncData(SettingsView(settings, saveFailed: true));
      }
    }
  }
}
