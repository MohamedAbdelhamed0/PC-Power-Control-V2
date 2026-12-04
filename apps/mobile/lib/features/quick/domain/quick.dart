enum MediaAction {
  volumeDown('volume_down'),
  volumeUp('volume_up'),
  mute('mute'),
  previous('previous'),
  playPause('play_pause'),
  next('next');

  const MediaAction(this.key);
  final String key;
}

class FavoriteApp {
  const FavoriteApp(this.id, this.name, this.inRoutine);

  factory FavoriteApp.fromJson(Map<String, dynamic> json) => FavoriteApp(
    json['id'] as String,
    json['name'] as String,
    json['inRoutine'] == true,
  );

  final String id, name;
  final bool inRoutine;
}

class LaunchResult {
  const LaunchResult(this.name, this.opened);

  factory LaunchResult.fromJson(Map<String, dynamic> json) =>
      LaunchResult(json['name'] as String, json['opened'] == true);

  final String name;
  final bool opened;
}

class QuickFailure implements Exception {
  const QuickFailure(this.code);
  final String code;

  String get message => switch (code) {
    'connection_closed' => 'Connect to this PC to use quick controls.',
    'unconfirmed' =>
      'Windows did not confirm the action. Check the PC before trying again.',
    'busy' => 'The PC is already running an action. Try again shortly.',
    'favorite_missing' =>
      'This favorite was removed on Windows. Refresh the list.',
    'presentation_unavailable' =>
      'Focus the slide show on an unlocked PC and try again.',
    'media_unavailable' =>
      'Windows could not accept the media key. Unlock the PC and try again.',
    _ => 'Windows could not complete this action.',
  };
}

Map<String, dynamic> quickResponse(Map<String, dynamic> message) {
  if (message['data'] case final Map<String, dynamic> data) return data;
  throw QuickFailure(message['code'] as String? ?? 'unconfirmed');
}

abstract interface class QuickSession {
  Future<Map<String, dynamic>> quickRequest(
    String op, [
    Map<String, Object> fields = const {},
  ]);
}
