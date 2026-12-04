import 'dart:io';

class StartMenuApp {
  const StartMenuApp(this.name, this.path);
  final String name, path;
}

Future<List<StartMenuApp>> startMenuApps() async {
  final apps = <String, StartMenuApp>{};
  for (final location in [
    Platform.environment['APPDATA'],
    Platform.environment['ProgramData'],
  ].nonNulls) {
    final directory = Directory.fromUri(
      Directory(
        location,
      ).uri.resolve('Microsoft/Windows/Start%20Menu/Programs/'),
    );
    try {
      await for (final entry in directory.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entry is! File || !entry.path.toLowerCase().endsWith('.lnk')) {
          continue;
        }
        final filename = entry.uri.pathSegments.last;
        final name = filename.substring(0, filename.length - 4);
        if (name.isNotEmpty) {
          apps.putIfAbsent(
            name.toLowerCase(),
            () => StartMenuApp(name, entry.path),
          );
        }
      }
    } on FileSystemException {
      // Start menu shortcuts are optional. The file picker can add other apps.
    }
  }
  return apps.values.toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}
