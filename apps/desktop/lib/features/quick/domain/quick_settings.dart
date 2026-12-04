enum RoutineTrigger {
  manual('Manually'),
  windows('When the Windows app opens'),
  android('When the Android app connects');

  const RoutineTrigger(this.label);
  final String label;
}

class WindowsFavorite {
  const WindowsFavorite(this.id, this.name, this.path, this.inRoutine);

  factory WindowsFavorite.fromJson(Map<String, dynamic> json) =>
      WindowsFavorite(
        json['id'] as String,
        json['name'] as String,
        json['path'] as String,
        json['inRoutine'] as bool,
      );

  final String id, name, path;
  final bool inRoutine;
}

class QuickSettings {
  const QuickSettings({
    required this.favorites,
    required this.trigger,
    this.phoneId,
    this.lastOpened,
    this.lastFailed = const [],
  });

  factory QuickSettings.fromJson(Map<String, dynamic> json) {
    final startup = json['startup'] as Map<String, dynamic>;
    final results =
        (json['lastRun'] as Map<String, dynamic>?)?['results'] as List?;
    return QuickSettings(
      favorites: [
        for (final favorite in json['favorites'] as List)
          WindowsFavorite.fromJson(favorite as Map<String, dynamic>),
      ],
      trigger: RoutineTrigger.values.byName(startup['mode'] as String),
      phoneId: startup['clientId'] as String?,
      lastOpened: results?.where((result) => result['opened'] == true).length,
      lastFailed: [
        for (final result in results ?? const [])
          if (result['opened'] != true) result['name'] as String,
      ],
    );
  }

  final List<WindowsFavorite> favorites;
  final RoutineTrigger trigger;
  final String? phoneId;
  final int? lastOpened;
  final List<String> lastFailed;
}

abstract interface class HostQuickActions {
  Future<void> quickCommand(
    String type, [
    Map<String, Object> fields = const {},
  ]);
}
