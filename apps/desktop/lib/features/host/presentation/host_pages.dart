import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../controller/elevation_controller.dart';
import '../controller/host_controller.dart';
import '../domain/host.dart';
import 'host_content_page.dart';

class DesktopShell extends ConsumerWidget {
  const DesktopShell({super.key, required this.location, required this.child});

  static const _locations = [
    '/',
    '/phones',
    '/files',
    '/clipboard',
    '/barcode',
    '/quick',
    '/settings',
  ];

  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref.watch(hostProvider).status?.pending;
    final expanded = MediaQuery.sizeOf(context).width >= 1040;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        toolbarHeight: 64,
        title: const PcPowerWordmark(),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1),
        ),
      ),
      body: Row(
        children: [
          NavigationRail(
            scrollable: true,
            backgroundColor: colors.surfaceContainerLow,
            indicatorColor: colors.primaryContainer,
            extended: expanded,
            minWidth: 100,
            minExtendedWidth: 192,
            labelType: expanded
                ? NavigationRailLabelType.none
                : NavigationRailLabelType.all,
            selectedIndex: _locations.indexOf(location),
            leading: const SizedBox(height: 8),
            onDestinationSelected: (index) => context.go(_locations[index]),
            destinations: [
              NavigationRailDestination(
                icon: Badge(
                  isLabelVisible: pending != null,
                  child: const Icon(Icons.desktop_windows_outlined),
                ),
                label: const Text('Host'),
              ),
              const NavigationRailDestination(
                icon: Icon(Icons.phone_android_rounded),
                label: Text('Paired phones'),
              ),
              const NavigationRailDestination(
                icon: Icon(Icons.folder_outlined),
                label: Text('Files'),
              ),
              const NavigationRailDestination(
                icon: Icon(Icons.content_paste_outlined),
                label: Text('Clipboard'),
              ),
              const NavigationRailDestination(
                icon: Icon(Icons.qr_code_scanner_rounded),
                label: Text('Barcode'),
              ),
              const NavigationRailDestination(
                icon: Icon(Icons.apps_outlined),
                label: Text('Apps & routine'),
              ),
              const NavigationRailDestination(
                icon: Icon(Icons.settings_outlined),
                label: Text('Settings'),
              ),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class HostPage extends ConsumerWidget {
  const HostPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(hostProvider);
    final controller = ref.read(hostProvider.notifier);
    final status = view.status;
    return HostContentPage(
      title: 'Host',
      view: view,
      children: [
        if (status == null)
          if (view.busy)
            const LinearProgressIndicator()
          else
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: controller.load,
                child: const Text('Retry host'),
              ),
            )
        else ...[
          if (status.pending case final request?) ...[
            _PairingRequest(
              request: request,
              controller: controller,
              busy: view.busy,
            ),
            const SizedBox(height: 16),
          ],
          if (status.control case final control?) ...[
            PcPanel(
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 16,
                runSpacing: 12,
                children: [
                  SectionTitle(
                    '${control.phoneName} is controlling this PC',
                    description: control.trackpad
                        ? 'Quick trackpad connected'
                        : control.display == null
                        ? 'Waiting for a display selection.'
                        : 'Sharing ${control.display}',
                  ),
                  OutlinedButton.icon(
                    onPressed: view.busy ? null : controller.endControl,
                    icon: const Icon(Icons.stop_rounded),
                    label: const Text('End control'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          SignalPanel(
            title: status.name,
            description: status.hosting
                ? 'Paired phones can view and control this PC.'
                : 'Start hosting to let paired phones view and control this PC on your local network.',
            active: status.hosting,
            status: StatusLabel(
              label: status.hosting ? 'Hosting' : 'Stopped',
              icon: status.hosting
                  ? Icons.wifi_rounded
                  : Icons.pause_circle_outline_rounded,
              active: status.hosting,
            ),
            action: status.hosting
                ? OutlinedButton.icon(
                    onPressed: view.busy ? null : controller.stop,
                    icon: const Icon(Icons.stop_rounded),
                    label: const Text('Stop hosting'),
                  )
                : FilledButton.icon(
                    onPressed: view.busy ? null : controller.start,
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Start hosting'),
                  ),
          ),
          const SizedBox(height: 16),
          _HostActivity(status: status),
        ],
        const SizedBox(height: 16),
        _AdministratorPanel(canRestart: !view.busy && status?.hosting != true),
      ],
    );
  }
}

class _AdministratorPanel extends ConsumerWidget {
  const _AdministratorPanel({required this.canRestart});

  final bool canRestart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final elevation = ref.watch(elevationProvider);
    final status = elevation.value;
    final administrator = status == ElevationStatus.administrator;
    final label = switch (status) {
      ElevationStatus.administrator => 'Running as administrator',
      null when elevation.hasError => 'Administrator status unavailable',
      null => 'Checking administrator access',
      _ => 'Standard privileges',
    };
    final detail = switch (status) {
      ElevationStatus.cancelled => 'Windows approval was cancelled.',
      ElevationStatus.restartFailed =>
        'Windows could not restart the app as administrator.',
      ElevationStatus.standard when !canRestart =>
        'Stop hosting before restarting the app.',
      _ => null,
    };
    return PcPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 8,
            children: [
              StatusLabel(
                label: label,
                icon: Icons.shield_outlined,
                active: administrator,
              ),
              if (status != null && !administrator)
                OutlinedButton.icon(
                  onPressed: canRestart
                      ? ref.read(elevationProvider.notifier).restartElevated
                      : null,
                  icon: const Icon(Icons.admin_panel_settings_outlined),
                  label: const Text('Run as administrator'),
                ),
            ],
          ),
          if (detail != null) ...[const SizedBox(height: 8), Text(detail)],
        ],
      ),
    );
  }
}

class _PairingRequest extends StatelessWidget {
  const _PairingRequest({
    required this.request,
    required this.controller,
    required this.busy,
  });

  final PairRequest request;
  final HostController controller;
  final bool busy;

  @override
  Widget build(BuildContext context) => PairingPanel(
    title: 'Pair with ${request.phoneName}',
    description: 'Approve when this code matches the phone.',
    code: request.code,
    actions: [
      FilledButton.icon(
        onPressed: busy ? null : () => controller.decide(request, true),
        icon: const Icon(Icons.check_rounded),
        label: const Text('Approve'),
      ),
      OutlinedButton(
        onPressed: busy ? null : () => controller.decide(request, false),
        child: const Text('Decline'),
      ),
    ],
  );
}

class _HostActivity extends StatelessWidget {
  const _HostActivity({required this.status});

  final HostStatus status;

  @override
  Widget build(BuildContext context) {
    final connected = status.phones.where((phone) => phone.connected).length;
    final paired = status.phones.length;
    final test = status.lastTestPhone;
    return PcPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionTitle('Connection activity'),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              StatusLabel(
                label: '$connected connected',
                icon: Icons.link_rounded,
                active: connected > 0,
              ),
              StatusLabel(
                label: '$paired paired',
                icon: Icons.phone_android_rounded,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            test == null
                ? 'No connection tests yet.'
                : 'Test received from $test',
          ),
        ],
      ),
    );
  }
}

class PairedPhonesPage extends ConsumerWidget {
  const PairedPhonesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(hostProvider);
    final status = view.status;
    return HostContentPage(
      title: 'Paired phones',
      description: 'Manage the phones that can reconnect to this PC.',
      view: view,
      children: [
        if (status != null && status.phones.isEmpty)
          const EmptyPanel(
            icon: Icons.phone_android_rounded,
            title: 'No paired phones',
            description:
                'Approve a pairing request on the Host page to add a phone.',
          ),
        for (final phone in status?.phones ?? <PairedPhone>[]) ...[
          DeviceTile(
            icon: Icons.phone_android_outlined,
            title: phone.name,
            detail: phone.connected ? 'Connected' : 'Paired',
            trailing: TextButton(
              onPressed: view.busy ? null : () => _revoke(context, ref, phone),
              child: const Text('Revoke'),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  Future<void> _revoke(
    BuildContext context,
    WidgetRef ref,
    PairedPhone phone,
  ) async {
    final controller = ref.read(hostProvider.notifier);
    final revoke = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Revoke ${phone.name}?'),
        content: const Text(
          'This ends the current session and removes the phone’s saved access.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Revoke access'),
          ),
        ],
      ),
    );
    if (revoke == true && context.mounted) await controller.revoke(phone);
  }
}
