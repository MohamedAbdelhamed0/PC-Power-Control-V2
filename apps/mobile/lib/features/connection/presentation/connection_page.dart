import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../../../ui/mobile_widgets.dart';
import '../../discovery/controller/discovery_controller.dart';
import '../../discovery/domain/discovery.dart';
import '../../remote_desktop/presentation/desktop_page.dart';
import '../controller/connection_controller.dart';
import '../domain/connection.dart';

class ConnectionPage extends ConsumerWidget {
  const ConnectionPage({super.key, required this.pc});

  final NearbyPc pc;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(connectionProvider.notifier);
    final state = ref.watch(connectionProvider);
    final currentPc = ref
        .watch(discoveryProvider)
        .pcs
        .where((host) => host.id == pc.id)
        .firstOrNull;
    final testing = state.testing;
    return PopScope<void>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) controller.leavePage();
      },
      child: MobilePage(
        title: const PcPowerWordmark(),
        children: [
          MobileHeader(
            icon: Icons.desktop_windows_outlined,
            title: pc.name,
            detail: 'PC ID ${pc.shortId}',
            status: state.phase == ConnectionPhase.connected
                ? 'Connected'
                : null,
            active: state.phase == ConnectionPhase.connected,
          ),
          const SizedBox(height: 16),
          switch (state.phase) {
            ConnectionPhase.connecting => const EmptyPanel(
              icon: Icons.sync_rounded,
              title: 'Connecting',
              description: 'Opening a secure connection to the selected PC.',
            ),
            ConnectionPhase.reconnecting => const EmptyPanel(
              icon: Icons.sync_rounded,
              title: 'Reconnecting',
              description:
                  'The app will try again when the PC is reachable on your Wi-Fi.',
            ),
            ConnectionPhase.compareCode ||
            ConnectionPhase.awaitingApproval => PairingPanel(
              title: state.phase == ConnectionPhase.compareCode
                  ? 'Compare codes'
                  : 'Waiting for Windows',
              description: state.phase == ConnectionPhase.compareCode
                  ? 'Check that this code matches the one on the PC.'
                  : 'Approve the request on the PC to finish pairing.',
              code: state.code ?? '',
              actions: [
                if (state.phase == ConnectionPhase.compareCode)
                  FilledButton.icon(
                    onPressed: controller.confirmCode,
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('Codes match'),
                  ),
              ],
            ),
            ConnectionPhase.connected => _connectedTools(
              context,
              controller,
              state,
              testing: testing,
            ),
            ConnectionPhase.disconnected => EmptyPanel(
              icon: Icons.link_off_rounded,
              title: 'Disconnected',
              description: _message(state.detail),
            ),
          },
          const SizedBox(height: 16),
          if (state.phase == ConnectionPhase.disconnected ||
              state.phase == ConnectionPhase.reconnecting) ...[
            _scannerButton(context),
            const SizedBox(height: 8),
          ],
          if (state.phase == ConnectionPhase.disconnected) ...[
            FilledButton(
              onPressed: currentPc == null
                  ? null
                  : () => controller.connect(currentPc),
              child: const Text('Reconnect'),
            ),
            if (currentPc == null) ...[
              const SizedBox(height: 8),
              const Text(
                'This PC is currently unavailable. Check that hosting is running.',
              ),
            ],
            TextButton(
              onPressed: () async {
                final forget = await _confirmForget(context);
                if (forget && context.mounted) await controller.forget(pc);
              },
              child: const Text('Forget PC'),
            ),
          ] else
            OutlinedButton(
              onPressed: controller.disconnect,
              child: Text(
                state.phase == ConnectionPhase.connected ||
                        state.phase == ConnectionPhase.reconnecting
                    ? 'Disconnect'
                    : 'Cancel',
              ),
            ),
        ],
      ),
    );
  }

  Widget _connectedTools(
    BuildContext context,
    ConnectionController controller,
    ConnectionUpdate state, {
    required bool testing,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (state.desktopAvailable) ...[
        MobileHeader(
          icon: Icons.desktop_windows_outlined,
          title: 'Remote desktop',
          detail: 'View the Windows screen and control its mouse and keyboard.',
          child: FilledButton.icon(
            onPressed: () {
              final desktop = controller.openDesktop();
              if (desktop == null) return;
              context.push<void>(
                '/desktop',
                extra: DesktopRouteArgs(pc.name, desktop),
              );
            },
            icon: const Icon(Icons.open_in_new_rounded),
            label: const Text('Control PC'),
          ),
        ),
        const SizedBox(height: 18),
      ],
      const SectionTitle('PC tools'),
      const SizedBox(height: 8),
      FeatureTiles(
        children: [
          if (state.trackpadAvailable)
            FeatureTile(
              icon: Icons.mouse_outlined,
              title: 'Quick trackpad',
              detail: 'Mouse and keyboard without video',
              onTap: () {
                final trackpad = controller.openQuickTrackpad(pc.id);
                if (trackpad == null) return;
                context.push<void>(
                  '/desktop',
                  extra: DesktopRouteArgs(
                    pc.name,
                    trackpad,
                    trackpadOnly: true,
                  ),
                );
              },
            ),
          if (state.filesAvailable)
            FeatureTile(
              icon: Icons.folder_outlined,
              title: 'Files',
              detail: 'Send and receive files',
              onTap: () => context.push<void>('/files', extra: pc),
            ),
          if (state.quickAvailable)
            FeatureTile(
              icon: Icons.play_circle_outline_rounded,
              title: 'Media & apps',
              detail: 'Playback and favorites',
              onTap: () => context.push<void>('/quick', extra: pc),
            ),
          if (state.presentationAvailable && state.quickAvailable)
            FeatureTile(
              icon: Icons.slideshow_outlined,
              title: 'Presentation',
              detail: 'Slides and elapsed time',
              onTap: () => context.push<void>('/presentation', extra: pc),
            ),
          if (state.gamepadAvailable)
            FeatureTile(
              icon: Icons.sports_esports_outlined,
              title: 'Game controller',
              detail: 'Play Windows games from this phone',
              onTap: () => context.push<void>('/gamepad', extra: pc),
            ),
          if (state.clipboardAvailable)
            FeatureTile(
              icon: Icons.content_paste_outlined,
              title: 'Clipboard',
              detail: 'Copy text between devices',
              onTap: () => context.push<void>(
                '/clipboard',
                extra: (pcId: pc.id, pcName: pc.name),
              ),
            ),
          FeatureTile(
            icon: Icons.qr_code_scanner_rounded,
            title: 'Barcode scanner',
            detail: 'Scan codes and view history',
            onTap: () => context.push<void>('/scanner', extra: pc),
          ),
        ],
      ),
      const SizedBox(height: 16),
      PcPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SectionTitle('Connection test'),
            if (state.roundTrip case final roundTrip?) ...[
              const SizedBox(height: 6),
              Text(
                'Round trip: ${(roundTrip.inMicroseconds / 1000).toStringAsFixed(1)} ms',
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(fontFamily: PcPowerTheme.mono),
              ),
            ],
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: testing ? null : controller.test,
              icon: const Icon(Icons.bolt_rounded),
              label: Text(testing ? 'Testing…' : 'Test connection'),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _scannerButton(BuildContext context) => OutlinedButton.icon(
    onPressed: () => context.push<void>('/scanner', extra: pc),
    icon: const Icon(Icons.qr_code_scanner_rounded),
    label: const Text('Barcode scanner'),
  );

  Future<bool> _confirmForget(BuildContext context) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Forget this PC?'),
            content: const Text(
              'You will need to confirm a new code next time you connect.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Forget PC'),
              ),
            ],
          ),
        ) ??
        false;
  }

  String _message(String? code) => switch (code) {
    'incompatible_version' =>
      'The phone and PC use different protocol versions. Update both apps.',
    'busy' =>
      'The PC is pairing with another phone. Try again when it finishes.',
    'pair_denied' => 'The request was declined on Windows.',
    'pair_timeout' =>
      'The pairing request expired. Reconnect to get a new code.',
    'code_mismatch' =>
      'The pairing codes could not be verified. Reconnect and compare the new codes.',
    'certificate_changed' =>
      'The PC identity changed. If you recognize this PC, forget it and pair again.',
    'credential_rejected' || 'access_revoked' =>
      'This phone is no longer trusted on Windows. Forget the PC and pair again.',
    'connection_timeout' => 'The connection stopped responding.',
    'storage_error' => 'Android could not access the saved pairing. Try again.',
    'forgotten' => 'This PC was removed from this phone.',
    'unreachable' =>
      'The PC was discovered, but the connection could not open. Check that hosting is running and Windows Firewall allows the PC Power Control host.',
    'wrong_host' =>
      'The PC at this address did not match the selected host. Refresh Nearby PCs and try again.',
    _ => 'Reconnect when the PC is available.',
  };
}
