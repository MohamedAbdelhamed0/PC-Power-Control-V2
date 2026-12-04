import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../host/controller/host_controller.dart';
import '../../host/domain/host.dart';

final filesControllerProvider = Provider<FilesController>((ref) {
  final repository = ref.watch(hostRepositoryProvider);
  return FilesController(
    repository is HostFiles ? repository as HostFiles : null,
  );
});

class FilesController {
  const FilesController(this._files);
  final HostFiles? _files;

  Future<void> send(String phone, List<String> paths) async =>
      _files?.queueFiles(phone, paths);
  Future<void> cancel(String id) async => _files?.cancelFile(id);
  Future<void> receive(bool enabled) async =>
      _files?.setFilePreferences(receive: enabled);
  Future<void> chooseFolder(String directory) async =>
      _files?.setFilePreferences(directory: directory);
}
