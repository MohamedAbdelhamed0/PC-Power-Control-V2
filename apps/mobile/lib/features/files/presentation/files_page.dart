import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../../discovery/domain/discovery.dart';
import '../controller/files_controller.dart';

class FilesPage extends ConsumerStatefulWidget {
  const FilesPage({super.key, required this.pc});
  final NearbyPc pc;

  @override
  ConsumerState<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends ConsumerState<FilesPage> {
  final _selected = <String, String>{};
  String? _pickerError;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(filesProvider);
    final controller = ref.read(filesProvider.notifier);
    final items = state.items.where((item) => item.host == widget.pc.id);
    return Scaffold(
      appBar: AppBar(title: const Text('Files')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SectionTitle(widget.pc.name),
            const SizedBox(height: 16),
            if ((_pickerError ?? state.error) case final error?)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            PcPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      try {
                        final files = await controller.pick();
                        if (mounted) {
                          setState(() {
                            _pickerError = null;
                            for (final file in files) {
                              _selected[file.uri] = file.name;
                            }
                          });
                        }
                      } catch (error) {
                        if (mounted) setState(() => _pickerError = '$error');
                      }
                    },
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Pick files'),
                  ),
                  for (final file in _selected.entries)
                    ListTile(
                      title: Text(file.value),
                      trailing: IconButton(
                        tooltip: 'Remove file',
                        onPressed: () =>
                            setState(() => _selected.remove(file.key)),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ),
                  if (_selected.isNotEmpty)
                    FilledButton(
                      onPressed: () async {
                        final files = [
                          for (final selection in _selected.entries)
                            (uri: selection.key, name: selection.value),
                        ];
                        await controller.send(widget.pc.id, files);
                        if (mounted) {
                          setState(
                            () => _selected.removeWhere(
                              (uri, _) => files.any((file) => file.uri == uri),
                            ),
                          );
                        }
                      },
                      child: const Text('Send'),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            PcPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Automatically receive files'),
                    value: state.receiving,
                    onChanged: controller.setReceiving,
                  ),
                  Text(state.destination),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: controller.chooseDestination,
                        child: const Text('Change folder'),
                      ),
                      TextButton(
                        onPressed: controller.resetDestination,
                        child: const Text('Use Downloads'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            const SectionTitle('Transfers'),
            if (items.isEmpty) const Text('No transfers yet.'),
            for (final item in items)
              FileTransferTile(
                name: item.name,
                detail: item.error ?? item.status,
                outgoing: item.outgoing,
                bytes: item.offset,
                total: item.size,
                onCancel:
                    const {
                      'queued',
                      'preparing',
                      'transferring',
                      'failed',
                    }.contains(item.status)
                    ? () => controller.cancel(item.id)
                    : null,
              ),
          ],
        ),
      ),
    );
  }
}
