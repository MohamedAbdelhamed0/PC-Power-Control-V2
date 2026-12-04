import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../controller/settings_controller.dart';
import '../domain/desktop_settings.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(settingsProvider);
    final preferences = view.value;
    final controller = ref.read(settingsProvider.notifier);
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: EdgeInsets.all(constraints.maxWidth >= 720 ? 32 : 20),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SectionTitle('Settings'),
                const SizedBox(height: 20),
                if (view.hasError || preferences?.saveFailed == true) ...[
                  EmptyPanel(
                    icon: Icons.error_outline_rounded,
                    title: preferences == null
                        ? 'Could not load Windows settings'
                        : 'Could not save the change',
                    description: 'Try again.',
                  ),
                  const SizedBox(height: 16),
                ],
                if (preferences != null)
                  PcPanel(
                    child: Column(
                      children: [
                        SwitchListTile(
                          secondary: const Icon(
                            Icons.power_settings_new_rounded,
                          ),
                          title: const Text('Launch at Windows sign-in'),
                          subtitle: const Text(
                            'Open the app when you sign in to this Windows account.',
                          ),
                          value: preferences.settings.launchAtSignIn,
                          onChanged: preferences.saving
                              ? null
                              : (enabled) => controller.set(
                                  DesktopPreference.launchAtSignIn,
                                  enabled,
                                ),
                        ),
                        const Divider(height: 16),
                        SwitchListTile(
                          secondary: const Icon(Icons.minimize_rounded),
                          title: const Text('Minimize to notification area'),
                          subtitle: const Text(
                            'Keep the app running when minimized. Click its tray icon to reopen it.',
                          ),
                          value: preferences.settings.minimizeToTray,
                          onChanged: preferences.saving
                              ? null
                              : (enabled) => controller.set(
                                  DesktopPreference.minimizeToTray,
                                  enabled,
                                ),
                        ),
                      ],
                    ),
                  )
                else if (view.isLoading)
                  const LinearProgressIndicator()
                else
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton(
                      onPressed: () => ref.invalidate(settingsProvider),
                      child: const Text('Reload settings'),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
