enum DesktopPreference { launchAtSignIn, minimizeToTray }

class DesktopSettings {
  const DesktopSettings({
    required this.launchAtSignIn,
    required this.minimizeToTray,
  });

  final bool launchAtSignIn;
  final bool minimizeToTray;

  DesktopSettings withPreference(DesktopPreference preference, bool enabled) =>
      DesktopSettings(
        launchAtSignIn: preference == DesktopPreference.launchAtSignIn
            ? enabled
            : launchAtSignIn,
        minimizeToTray: preference == DesktopPreference.minimizeToTray
            ? enabled
            : minimizeToTray,
      );
}
