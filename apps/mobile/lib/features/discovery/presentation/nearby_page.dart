import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../../../ui/mobile_widgets.dart';
import '../../clipboard/controller/clipboard_inbox.dart';
import '../../connection/controller/connection_controller.dart';
import '../../connection/domain/connection.dart';
import '../controller/discovery_controller.dart';

class NearbyPage extends ConsumerWidget {
  const NearbyPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final discovery = ref.watch(discoveryProvider);
    final connection = ref.watch(connectionProvider);
    final active = ref.read(connectionProvider.notifier).activePc;
    final refresh = ref.read(discoveryProvider.notifier).refresh;
    final connected = connection.phase == ConnectionPhase.connected;
    final showActive =
        active != null &&
        (connected || connection.phase == ConnectionPhase.reconnecting);
    final nearby = discovery.pcs
        .where((pc) => !showActive || pc.id != active.id)
        .toList();
    void openScanner() => context.push<void>('/scanner');

    return MobilePage(
      title: const PcPowerWordmark(),
      onRefresh: refresh,
      actions: [
        IconButton(
          tooltip: 'Refresh nearby PCs',
          onPressed: refresh,
          icon: const Icon(Icons.refresh_rounded),
        ),
        const SizedBox(width: 8),
      ],
      children: [
        SignalPanel(
          title: 'Nearby PCs',
          description: 'Find and connect to a Windows PC on your Wi-Fi.',
          active: discovery.pcs.isNotEmpty || showActive,
        ),
        if (showActive) ...[
          const SizedBox(height: 20),
          const SectionTitle('Current PC'),
          const SizedBox(height: 8),
          DeviceTile(
            icon: Icons.desktop_windows_outlined,
            title: active.name,
            detail: connected ? 'Connected' : 'Reconnecting',
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push<void>('/connection', extra: active),
          ),
        ],
        if (ref.watch(clipboardInboxProvider) case final pending?) ...[
          const SizedBox(height: 12),
          DeviceTile(
            icon: Icons.content_paste_outlined,
            title: 'Clipboard from ${pending.pcName}',
            detail: 'Tap to copy the received text',
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push<void>(
              '/clipboard',
              extra: (pcId: pending.pcId, pcName: pending.pcName),
            ),
          ),
        ],
        const SizedBox(height: 20),
        if (nearby.isNotEmpty) ...[
          SectionTitle(showActive ? 'Other computers' : 'Computers found'),
          const SizedBox(height: 8),
        ],
        if (discovery.error case final error?) ...[
          EmptyPanel(
            icon: Icons.wifi_off_rounded,
            title: 'Discovery unavailable',
            description: error,
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: refresh,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Try again'),
          ),
        ] else if (nearby.isEmpty && !showActive)
          const EmptyPanel(
            icon: Icons.radar_rounded,
            title: 'Looking for PCs',
            description:
                'Open the Windows app, select Start hosting, and keep both devices on the same network.',
          ),
        for (final pc in nearby) ...[
          DeviceTile(
            icon: Icons.desktop_windows_outlined,
            title: pc.name,
            detail: pc.version == 1
                ? 'Tap to connect · ${pc.shortId}'
                : 'App update required',
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () {
              ref.read(connectionProvider.notifier).connect(pc);
              context.push<void>('/connection', extra: pc);
            },
          ),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 18),
        FeatureTile(
          icon: Icons.qr_code_scanner_rounded,
          title: 'Barcode scanner',
          detail: 'Scan and save codes on this phone',
          onTap: openScanner,
        ),
      ],
    );
  }
}
