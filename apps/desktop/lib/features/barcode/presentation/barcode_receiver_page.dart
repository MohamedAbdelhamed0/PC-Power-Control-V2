import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../../host/controller/host_controller.dart';
import '../../host/presentation/host_content_page.dart';
import '../domain/barcode_receiver.dart';

class BarcodeReceiverPage extends ConsumerStatefulWidget {
  const BarcodeReceiverPage({super.key});

  @override
  ConsumerState<BarcodeReceiverPage> createState() =>
      _BarcodeReceiverPageState();
}

class _BarcodeReceiverPageState extends ConsumerState<BarcodeReceiverPage> {
  String? _phoneId;
  BarcodeSuffix _suffix = BarcodeSuffix.none;

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(hostProvider);
    final controller = ref.read(hostProvider.notifier);
    final status = view.status;
    final receiver = status?.barcodeReceiver;
    final phones = status?.phones ?? const [];
    final selected = phones.any((phone) => phone.id == _phoneId)
        ? _phoneId
        : null;
    final activePhone = phones
        .where((phone) => phone.id == receiver?.clientId)
        .firstOrNull;

    return HostContentPage(
      title: 'Barcode receiver',
      description:
          'Type scans from one paired phone into the focused Windows app.',
      view: view,
      children: [
        if (status == null && view.busy)
          const LinearProgressIndicator()
        else if (status == null)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: controller.load,
              child: const Text('Retry host'),
            ),
          )
        else if (!status.hosting)
          const EmptyPanel(
            icon: Icons.qr_code_scanner_rounded,
            title: 'Hosting is stopped',
            description: 'Start hosting on the Host page to receive scans.',
          )
        else if (phones.isEmpty)
          const EmptyPanel(
            icon: Icons.phone_android_rounded,
            title: 'No paired phones',
            description: 'Pair an Android phone on the Host page.',
          )
        else
          PcPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StatusLabel(
                  label: receiver == null ? 'Receiver off' : 'Receiver on',
                  icon: Icons.qr_code_scanner_rounded,
                  active: receiver != null,
                ),
                const SizedBox(height: 16),
                if (receiver != null) ...[
                  if (activePhone != null)
                    DeviceTile(
                      icon: Icons.phone_android_rounded,
                      title: activePhone.name,
                      detail: activePhone.connected
                          ? 'Connected'
                          : 'Waiting for connection',
                    ),
                  const SizedBox(height: 12),
                  Text('After each scan: ${receiver.suffix.label}'),
                  const SizedBox(height: 8),
                  const Text(
                    'Click the target field in Windows before scanning on the phone.',
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: view.busy
                        ? null
                        : () => controller.setBarcodeReceiver(
                            null,
                            receiver.suffix,
                          ),
                    child: const Text('Turn off receiver'),
                  ),
                ] else ...[
                  const Text('Paired phone'),
                  DropdownButton<String>(
                    value: selected,
                    isExpanded: true,
                    hint: const Text('Choose a phone'),
                    items: [
                      for (final phone in phones)
                        DropdownMenuItem(
                          value: phone.id,
                          child: Text(
                            phone.name,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: view.busy
                        ? null
                        : (id) => setState(() => _phoneId = id),
                  ),
                  const SizedBox(height: 12),
                  const Text('After each scan'),
                  DropdownButton<BarcodeSuffix>(
                    value: _suffix,
                    isExpanded: true,
                    items: [
                      for (final suffix in BarcodeSuffix.values)
                        DropdownMenuItem(
                          value: suffix,
                          child: Text(suffix.label),
                        ),
                    ],
                    onChanged: view.busy
                        ? null
                        : (suffix) => setState(() => _suffix = suffix!),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: view.busy || selected == null
                        ? null
                        : () =>
                              controller.setBarcodeReceiver(selected, _suffix),
                    child: const Text('Turn on receiver'),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}
