import 'package:uuid/uuid.dart';

class SharedFile {
  SharedFile(this.uri, this.name) : id = const Uuid().v4();
  final String id, uri, name;
}

class SharedItems {
  const SharedItems({this.text, this.files = const [], this.issue});

  factory SharedItems.fromMessage(Map<Object?, Object?> message) => SharedItems(
    text: message['text'] as String?,
    files: [
      for (final record in message['files'] as List? ?? [])
        SharedFile((record as Map)['uri'] as String, record['name'] as String),
    ],
    issue: message['error'] as String?,
  );

  final String? text, issue;
  final List<SharedFile> files;
}
