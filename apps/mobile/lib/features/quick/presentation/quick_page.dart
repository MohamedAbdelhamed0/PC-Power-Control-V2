import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../../../ui/mobile_widgets.dart';
import '../../connection/controller/connection_controller.dart';
import '../../connection/domain/connection.dart';
import '../../discovery/domain/discovery.dart';
import '../controller/quick_controller.dart';
import '../domain/quick.dart';

class QuickPage extends ConsumerStatefulWidget {
  const QuickPage({super.key, required this.pc});
  final NearbyPc pc;

  @override
  ConsumerState<QuickPage> createState() => _QuickPageState();
}

class _QuickPageState extends ConsumerState<QuickPage> {
  bool _busy = false;
  List<LaunchResult>? _launches;
  String? _error;

  Future<void> _perform({MediaAction? media, String? appId}) async {
    setState(() {
      _busy = true;
      _error = null;
      if (media == null) _launches = null;
    });
    try {
      final controller = ref.read(quickControllerProvider(widget.pc.id));
      if (media != null) {
        await controller.media(media);
      } else {
        final results = await controller.launch(appId: appId);
        if (mounted) setState(() => _launches = results);
      }
    } on QuickFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Windows could not complete this action.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _mediaButton(MediaAction action, IconData icon, String label) =>
      OutlinedButton.icon(
        onPressed: _busy ? null : () => _perform(media: action),
        icon: Icon(icon),
        label: Text(label),
      );

  @override
  Widget build(BuildContext context) {
    final pcId = widget.pc.id;
    final connection = ref.watch(connectionProvider);
    final connected =
        connection.phase == ConnectionPhase.connected &&
        ref.read(connectionProvider.notifier).activePc?.id == pcId;
    final enabled = connected && connection.quickAvailable;
    final favorites = enabled ? ref.watch(quickFavoritesProvider(pcId)) : null;
    return MobilePage(
      title: const Text('Media & apps'),
      actions: [
        if (enabled)
          IconButton(
            onPressed: () => ref.invalidate(quickFavoritesProvider(pcId)),
            tooltip: 'Refresh favorites',
            icon: const Icon(Icons.refresh),
          ),
      ],
      children: [
        if (!enabled)
          EmptyPanel(
            icon: Icons.link_off_rounded,
            title: connected ? 'Update your PC' : 'PC disconnected',
            description: connected
                ? 'Update PC Power Control on Windows to use media and apps.'
                : 'Reconnect to ${widget.pc.name} to use its media and apps.',
          )
        else ...[
          MobileHeader(
            icon: Icons.play_circle_outline_rounded,
            title: widget.pc.name,
            status: 'Connected',
            active: true,
          ),
          const SizedBox(height: 14),
          PcPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SectionTitle('Playback'),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _perform(media: MediaAction.playPause),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Play / pause'),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _mediaButton(
                      MediaAction.previous,
                      Icons.skip_previous_rounded,
                      'Previous',
                    ),
                    _mediaButton(
                      MediaAction.next,
                      Icons.skip_next_rounded,
                      'Next',
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Divider(),
                const SizedBox(height: 8),
                const SectionTitle('Volume'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _mediaButton(
                      MediaAction.volumeDown,
                      Icons.volume_down_outlined,
                      'Volume −',
                    ),
                    _mediaButton(
                      MediaAction.volumeUp,
                      Icons.volume_up_outlined,
                      'Volume +',
                    ),
                    _mediaButton(
                      MediaAction.mute,
                      Icons.volume_off_outlined,
                      'Mute',
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (_error case final error?) ...[
            const SizedBox(height: 12),
            MobileNotice(error, error: true),
          ],
          if (_busy) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ],
          const SizedBox(height: 20),
          const SectionTitle('Favorite apps'),
          const SizedBox(height: 12),
          ...favorites!.when(
            loading: () => [const LinearProgressIndicator()],
            error: (error, _) => [
              EmptyPanel(
                icon: Icons.error_outline_rounded,
                title: 'Favorites unavailable',
                description: error is QuickFailure
                    ? error.message
                    : 'Refresh the list to try again.',
              ),
            ],
            data: (apps) => [
              if (apps.isEmpty)
                const EmptyPanel(
                  icon: Icons.apps_rounded,
                  title: 'No favorite apps',
                  description: 'Add apps in Apps & routine on Windows.',
                ),
              if (apps.any((app) => app.inRoutine)) ...[
                FilledButton.icon(
                  onPressed: _busy ? null : () => _perform(),
                  icon: const Icon(Icons.playlist_play_rounded),
                  label: const Text('Run work routine'),
                ),
                const SizedBox(height: 12),
              ],
              if (_launches case final results?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: PcPanel(
                    child: Text(
                      results.isEmpty
                          ? 'Add apps to the work routine on Windows.'
                          : results
                                .map(
                                  (result) => result.opened
                                      ? '${result.name} opened'
                                      : 'Couldn’t open ${result.name}',
                                )
                                .join('\n'),
                    ),
                  ),
                ),
              for (final app in apps) ...[
                DeviceTile(
                  icon: Icons.apps_rounded,
                  title: app.name,
                  detail: app.inRoutine ? 'In work routine' : 'Favorite app',
                  trailing: const Icon(Icons.open_in_new_rounded),
                  onTap: _busy ? null : () => _perform(appId: app.id),
                ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ],
      ],
    );
  }
}
