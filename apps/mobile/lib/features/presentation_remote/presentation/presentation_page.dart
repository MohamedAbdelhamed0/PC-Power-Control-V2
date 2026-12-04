import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../../connection/controller/connection_controller.dart';
import '../../connection/domain/connection.dart';
import '../../discovery/domain/discovery.dart';
import '../../quick/domain/quick.dart';
import '../controller/presentation_controller.dart';

class PresentationPage extends ConsumerStatefulWidget {
  const PresentationPage({super.key, required this.pc});

  final NearbyPc pc;

  @override
  ConsumerState<PresentationPage> createState() => _PresentationPageState();
}

class _PresentationPageState extends ConsumerState<PresentationPage> {
  final _elapsed = Stopwatch();
  Timer? _ticker;
  int _seconds = 0;
  bool _sending = false;
  String? _error;

  void _toggleTimer() {
    setState(() {
      if (_elapsed.isRunning) {
        _elapsed.stop();
        _ticker?.cancel();
        _ticker = null;
      } else {
        _elapsed.start();
        _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
          final seconds = _elapsed.elapsed.inSeconds;
          if (seconds != _seconds) setState(() => _seconds = seconds);
        });
      }
      _seconds = _elapsed.elapsed.inSeconds;
    });
  }

  void _resetTimer() {
    setState(() {
      _ticker?.cancel();
      _ticker = null;
      _elapsed.stop();
      _elapsed.reset();
      _seconds = 0;
    });
  }

  Future<void> _send(PresentationAction action) async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    String? error;
    try {
      await ref.read(presentationControllerProvider(widget.pc.id)).send(action);
    } on QuickFailure catch (failure) {
      error = failure.message;
    } catch (_) {
      error = 'Could not send the presentation control.';
    } finally {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = error;
        });
      }
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _elapsed.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final update = ref.watch(connectionProvider);
    final controller = ref.watch(presentationControllerProvider(widget.pc.id));
    final available = controller.available(update);
    final online =
        update.phase == ConnectionPhase.connected &&
        ref.read(connectionProvider.notifier).activePc?.id == widget.pc.id;
    final enabled = available && !_sending;
    final time = formatElapsedTime(Duration(seconds: _seconds));
    return Scaffold(
      appBar: AppBar(title: const Text('Presentation')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            DeviceTile(
              icon: Icons.desktop_windows_outlined,
              title: widget.pc.name,
              detail: available
                  ? 'Connected'
                  : online
                  ? 'Windows app update required'
                  : 'PC disconnected',
            ),
            const SizedBox(height: 16),
            PcPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SectionTitle('Slide controls'),
                  const SizedBox(height: 8),
                  Text(
                    available
                        ? 'Start the slide show on Windows and leave it focused.'
                        : online
                        ? 'Update PC Power Control on Windows to use slide controls.'
                        : 'Reconnect to this PC to send slide commands.',
                  ),
                  const SizedBox(height: 16),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final previous = OutlinedButton.icon(
                        onPressed: enabled
                            ? () => _send(PresentationAction.previous)
                            : null,
                        icon: const Icon(Icons.chevron_left_rounded),
                        label: const Text('Previous'),
                      );
                      final next = FilledButton.icon(
                        onPressed: enabled
                            ? () => _send(PresentationAction.next)
                            : null,
                        icon: const Icon(Icons.chevron_right_rounded),
                        label: const Text('Next slide'),
                      );
                      if (constraints.maxWidth < 260 ||
                          MediaQuery.textScalerOf(context).scale(14) > 21) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [next, const SizedBox(height: 8), previous],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: previous),
                          const SizedBox(width: 8),
                          Expanded(child: next),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: enabled
                        ? () => _send(PresentationAction.toggleBlank)
                        : null,
                    icon: const Icon(Icons.monitor_rounded),
                    label: const Text('Blank / show slide'),
                  ),
                  if (_error case final error?) ...[
                    const SizedBox(height: 8),
                    Text(
                      error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            PcPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionTitle('Elapsed time'),
                  const SizedBox(height: 8),
                  Text(
                    time,
                    semanticsLabel: 'Elapsed time $time',
                    style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                      fontFamily: PcPowerTheme.mono,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _toggleTimer,
                        icon: Icon(
                          _elapsed.isRunning
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                        ),
                        label: Text(
                          _elapsed.isRunning
                              ? 'Pause timer'
                              : _elapsed.elapsed == Duration.zero
                              ? 'Start timer'
                              : 'Resume timer',
                        ),
                      ),
                      TextButton(
                        onPressed:
                            _elapsed.isRunning ||
                                _elapsed.elapsed > Duration.zero
                            ? _resetTimer
                            : null,
                        child: const Text('Reset timer'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
