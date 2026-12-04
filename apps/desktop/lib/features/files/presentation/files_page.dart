import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_selector/file_selector.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../../host/controller/elevation_controller.dart';
import '../../host/controller/host_controller.dart';
import '../controller/files_controller.dart';

class FilesPage extends ConsumerStatefulWidget {
  const FilesPage({super.key});

  @override
  ConsumerState<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends ConsumerState<FilesPage> {
  String? _phone;
  final _selected = <String, String>{};
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(hostProvider);
    final host = view.status;
    final elevated =
        ref.watch(elevationProvider).value == ElevationStatus.administrator;
    final controller = ref.read(filesControllerProvider);
    final phones = host?.phones ?? [];
    final selected = phones.any((phone) => phone.id == _phone)
        ? _phone
        : phones.firstOrNull?.id;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const SectionTitle('Files'),
        const SizedBox(height: 16),
        if (view.error case final error?)
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (phones.isEmpty) const Text('Pair a phone to send files.'),
        if (phones.isNotEmpty) ...[
          DropdownButton<String>(
            value: selected,
            isExpanded: true,
            items: [
              for (final phone in phones)
                DropdownMenuItem(value: phone.id, child: Text(phone.name)),
            ],
            onChanged: (id) => setState(() => _phone = id),
          ),
          DropTarget(
            onDragEntered: (_) => setState(() => _hover = true),
            onDragExited: (_) => setState(() => _hover = false),
            onDragDone: (event) => setState(() {
              _hover = false;
              _add(event.files);
            }),
            child: PcPanel(
              child: ColoredBox(
                color: _hover
                    ? Theme.of(context).colorScheme.primaryContainer
                    : Colors.transparent,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      elevated
                          ? 'Pick files while Windows is running as administrator.'
                          : 'Drop files here',
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final files = await openFiles();
                        if (mounted) setState(() => _add(files));
                      },
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Pick files'),
                    ),
                    for (final file in _selected.entries)
                      ListTile(
                        title: Text(file.value),
                        trailing: IconButton(
                          tooltip: 'Remove file',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () =>
                              setState(() => _selected.remove(file.key)),
                        ),
                      ),
                    if (_selected.isNotEmpty)
                      FilledButton(
                        onPressed: selected == null
                            ? null
                            : () async {
                                final paths = List<String>.of(_selected.keys);
                                await controller.send(selected, paths);
                                if (mounted) {
                                  setState(
                                    () => _selected.removeWhere(
                                      (path, _) => paths.contains(path),
                                    ),
                                  );
                                }
                              },
                        child: const Text('Send'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
        if (host != null) ...[
          const SizedBox(height: 16),
          PcPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  title: const Text('Automatically receive from paired phones'),
                  value: host.filesReceive,
                  onChanged: controller.receive,
                ),
                if (host.filesDirectory.isNotEmpty) Text(host.filesDirectory),
                OutlinedButton(
                  onPressed: () async {
                    final path = await getDirectoryPath();
                    if (path != null) await controller.chooseFolder(path);
                  },
                  child: const Text('Change receive folder'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const SectionTitle('Transfers'),
          for (final file in host.files)
            FileTransferTile(
              name: file.name,
              outgoing: file.outgoing,
              bytes: file.offset,
              total: file.size,
              detail:
                  '${phones.where((phone) => phone.id == file.clientId).firstOrNull?.name ?? 'Phone'} · ${file.status}',
              onCancel: file.status == 'queued' || file.status == 'transferring'
                  ? () => controller.cancel(file.id)
                  : null,
            ),
        ],
      ],
    );
  }

  void _add(List<XFile> files) {
    for (final file in files) {
      _selected[file.path] = file.name;
    }
  }
}
