import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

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
    return Scaffold(
      appBar: AppBar(
        title: const PcPowerWordmark(),
        actions: [
          IconButton(
            tooltip: 'Barcode scanner',
            onPressed: () => context.push<void>('/scanner'),
            icon: const Icon(Icons.qr_code_scanner_rounded),
          ),
          IconButton(
            tooltip: 'Refresh nearby PCs',
            onPressed: refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              SignalPanel(
                title: 'Nearby PCs',
                description:
                    'Select a computer to connect over your local network.',
                active: discovery.pcs.isNotEmpty && discovery.error == null,
              ),
              const SizedBox(height: 24),
              if (ref.watch(clipboardInboxProvider) case final pending?) ...[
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
                const SizedBox(height: 12),
              ],
              if (active != null &&
                  (connection.phase == ConnectionPhase.connected ||
                      connection.phase == ConnectionPhase.reconnecting)) ...[
                DeviceTile(
                  icon: Icons.link_rounded,
                  title: active.name,
                  detail: connection.phase == ConnectionPhase.connected
                      ? 'Connected'
                      : 'Reconnecting',
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push<void>('/connection', extra: active),
                ),
                const SizedBox(height: 12),
              ],
              if (discovery.error case final error?) ...[
                EmptyPanel(
                  icon: Icons.wifi_off_rounded,
                  title: 'Discovery unavailable',
                  description: error,
                ),
                const SizedBox(height: 12),
              ] else if (discovery.pcs.isEmpty)
                const EmptyPanel(
                  icon: Icons.radar_rounded,
                  title: 'Looking for PCs',
                  description:
                      'Open PC Power Control on Windows and select Start hosting. Keep both devices on the same network.',
                ),
              for (final pc in discovery.pcs.where(
                (pc) =>
                    pc.id != active?.id ||
                    (connection.phase != ConnectionPhase.connected &&
                        connection.phase != ConnectionPhase.reconnecting),
              )) ...[
                DeviceTile(
                  icon: Icons.desktop_windows_outlined,
                  title: pc.name,
                  detail: pc.version == 1
                      ? 'PC ID ${pc.shortId}'
                      : 'App update required',
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    final controller = ref.read(connectionProvider.notifier);
                    controller.connect(pc);
                    context.push<void>('/connection', extra: pc);
                  },
                ),
                const SizedBox(height: 12),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
