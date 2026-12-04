import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../../../ui/mobile_widgets.dart';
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
    return MobilePage(
      title: const Text('Files'),
      children: [
        MobileHeader(
          icon: Icons.folder_outlined,
          title: widget.pc.name,
          detail: 'Send files and manage incoming transfers.',
        ),
        const SizedBox(height: 16),
        if ((_pickerError ?? state.error) case final error?)
          MobileNotice(error, error: true),
        PcPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionTitle('Send to PC'),
              const SizedBox(height: 10),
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
                  leading: const Icon(Icons.insert_drive_file_outlined),
                  contentPadding: EdgeInsets.zero,
                  title: Text(file.value),
                  trailing: IconButton(
                    tooltip: 'Remove file',
                    onPressed: () => setState(() => _selected.remove(file.key)),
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
                  child: Text(
                    'Send ${_selected.length} ${_selected.length == 1 ? 'file' : 'files'}',
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        PcPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionTitle('Receive on phone'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Automatically receive files'),
                value: state.receiving,
                onChanged: controller.setReceiving,
              ),
              MobileNotice(state.destination, icon: Icons.folder_open_outlined),
              const SizedBox(height: 8),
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
        const SizedBox(height: 8),
        if (items.isEmpty)
          const EmptyPanel(
            icon: Icons.swap_vert_rounded,
            title: 'No transfers yet',
            description: 'Sent and incoming files will appear here.',
          ),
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
    );
  }
}
