import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../../host/controller/host_controller.dart';
import '../../host/presentation/host_content_page.dart';

class ClipboardPage extends ConsumerStatefulWidget {
  const ClipboardPage({super.key});

  @override
  ConsumerState<ClipboardPage> createState() => _ClipboardPageState();
}

class _ClipboardPageState extends ConsumerState<ClipboardPage> {
  String? _selected;

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(hostProvider);
    final controller = ref.read(hostProvider.notifier);
    final phones =
        view.status?.phones
            .where((phone) => phone.connected && phone.clipboard)
            .toList() ??
        [];
    final current =
        phones.where((phone) => phone.id == _selected).firstOrNull ??
        phones.singleOrNull;
    return HostContentPage(
      title: 'Clipboard',
      description:
          'Send copied text or a link to a connected phone. Text sent from a paired phone goes to the Windows clipboard.',
      view: view,
      children: [
        if (view.status == null && view.busy)
          const LinearProgressIndicator()
        else if (phones.isEmpty)
          const EmptyPanel(
            icon: Icons.content_paste_outlined,
            title: 'No phones available',
            description:
                'Start hosting and connect a phone running an updated version of PC Power Control.',
          )
        else
          PcPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Destination phone'),
                DropdownButton<String>(
                  value: current?.id,
                  isExpanded: true,
                  hint: const Text('Choose a connected phone'),
                  items: [
                    for (final phone in phones)
                      DropdownMenuItem(
                        value: phone.id,
                        child: Text(phone.name),
                      ),
                  ],
                  onChanged: view.busy
                      ? null
                      : (id) => setState(() => _selected = id),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: current == null || view.busy
                      ? null
                      : () => controller.sendClipboard(current.id),
                  icon: const Icon(Icons.outbox_outlined),
                  label: const Text('Send clipboard to phone'),
                ),
              ],
            ),
          ),
        if (view.status?.clipboardDelivery case final delivery?) ...[
          const SizedBox(height: 12),
          Text(delivery.message),
        ],
      ],
    );
  }
}
