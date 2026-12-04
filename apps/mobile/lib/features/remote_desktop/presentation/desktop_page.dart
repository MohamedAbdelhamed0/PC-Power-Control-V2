import 'dart:async';
import 'dart:ui' show FlutterView;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../../../ui/mobile_widgets.dart';
import '../controller/desktop_controller.dart';
import '../domain/desktop.dart';
import 'desktop_viewport.dart';
import 'keyboard_relay.dart';
import 'quick_trackpad.dart';

class DesktopRouteArgs {
  const DesktopRouteArgs(
    this.name,
    this.transport, {
    this.trackpadOnly = false,
  });
  final String name;
  final bool trackpadOnly;
  final RemoteDesktopTransport transport;
}

class DesktopPage extends ConsumerStatefulWidget {
  const DesktopPage({super.key, required this.args});
  final DesktopRouteArgs args;

  @override
  ConsumerState<DesktopPage> createState() => _DesktopPageState();
}

class _DesktopPageState extends ConsumerState<DesktopPage>
    with WidgetsBindingObserver {
  late final DesktopController _controller;
  late final KeyboardRelay _keyboard;
  FlutterView? _view;
  double _keyboardInset = 0;
  int _fit = 0;

  @override
  void initState() {
    super.initState();
    _controller = ref.read(desktopProvider(widget.args.transport).notifier);
    _keyboard = KeyboardRelay(
      write: _controller.write,
      key: _controller.key,
      dismissed: _controller.dismissKeyboard,
    );
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _view = View.of(context);
    _keyboardInset = _view!.viewInsets.bottom;
  }

  @override
  void didChangeMetrics() {
    final bottom = _view?.viewInsets.bottom ?? 0;
    if (bottom == 0 && _keyboardInset > 0 && _keyboard.open) {
      _keyboard.hide();
    }
    _keyboardInset = bottom;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _keyboard.hide();
      _controller.end();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _keyboard.hide();
    widget.args.transport.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = desktopProvider(widget.args.transport);
    final state = ref.watch(provider);
    final ready = state.acceptsInput;
    final trackpad = widget.args.trackpadOnly;
    final display = state.display;
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    ref.listen(provider, (previous, next) {
      if (next.ended || next.generation != previous?.generation) {
        if (_keyboard.open) _keyboard.hide();
      }
      if (next.keyboardRequest != previous?.keyboardRequest &&
          next.keyboardRequest > 0 &&
          next.hasFrame) {
        _keyboard.show();
      }
    });

    final wide = MediaQuery.orientationOf(context) == Orientation.landscape;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!wide) _tools(state, ready, wide: false),
        if (widget.args.transport case final DesktopAudioTransport audio
            when !trackpad)
          ValueListenableBuilder<DesktopAudioState>(
            valueListenable: audio.audioState,
            builder: (context, value, _) => value == DesktopAudioState.failed
                ? const Padding(
                    padding: EdgeInsets.fromLTRB(12, 4, 12, 8),
                    child: MobileNotice(
                      'PC audio stopped. Check the Windows sound output, then tap the speaker to retry.',
                      error: true,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        if (state.notice != null && ready)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: MobileNotice(_description(state.notice)),
          ),
        Expanded(
          child: ready && display != null
              ? trackpad
                    ? QuickTrackpad(
                        key: ValueKey(display.id),
                        tool: state.tool,
                        move: (delta) =>
                            _controller.move(null, dx: delta.dx, dy: delta.dy),
                        click: (button) {
                          if (_keyboard.open) _keyboard.hide();
                          _controller.click(button);
                        },
                        press: () => _controller.press(null),
                        release: _controller.release,
                        scroll: _controller.scroll,
                      )
                    : DesktopViewport(
                        key: ValueKey(display.id),
                        display: display,
                        picture: _controller.picture,
                        mode: state.mode,
                        tool: state.tool,
                        fit: _fit,
                        move: _controller.move,
                        click: (point) {
                          if (_keyboard.open) _keyboard.hide();
                          _controller.click(MouseButton.left, position: point);
                        },
                        rightClick: (point) {
                          _keyboard.hide();
                          _controller.click(MouseButton.right, position: point);
                        },
                        press: _controller.press,
                        release: _controller.release,
                        scroll: _controller.scroll,
                      )
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      EmptyPanel(
                        icon: state.ended
                            ? Icons.link_off_rounded
                            : Icons.desktop_windows_outlined,
                        title: state.ended
                            ? 'Control ended'
                            : state.switching
                            ? 'Switching display'
                            : state.notice == 'display_unavailable'
                            ? 'Choose a display'
                            : trackpad
                            ? 'Connecting trackpad'
                            : 'Opening live view',
                        description: trackpad && state.notice == null
                            ? 'Connecting to ${widget.args.name}.'
                            : _description(state.notice),
                      ),
                      if (state.ended) ...[
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: () => Navigator.maybePop(context),
                          child: const Text('Back to PC'),
                        ),
                      ],
                    ],
                  ),
                ),
        ),
        if (ready && keyboardVisible) _keyRow(),
      ],
    );
    return Scaffold(
      appBar: wide
          ? null
          : AppBar(
              toolbarHeight: 48,
              actions: [
                if (ready)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Center(
                      child: StatusLabel(
                        label: trackpad ? 'Connected' : 'Live',
                        icon: trackpad
                            ? Icons.link_rounded
                            : Icons.videocam_outlined,
                        active: true,
                      ),
                    ),
                  ),
              ],
              title: Text(
                trackpad ? 'Quick trackpad' : widget.args.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
      body: SafeArea(
        top: wide,
        child: wide
            ? Row(
                children: [
                  _tools(state, ready, wide: true),
                  const VerticalDivider(width: 1),
                  Expanded(child: content),
                ],
              )
            : content,
      ),
    );
  }

  Widget _tools(DesktopView state, bool ready, {required bool wide}) {
    final direction = wide ? Axis.vertical : Axis.horizontal;
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: SingleChildScrollView(
        padding: wide
            ? const EdgeInsets.symmetric(vertical: 4)
            : const EdgeInsets.symmetric(horizontal: 4),
        scrollDirection: direction,
        child: Flex(
          direction: direction,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (wide)
              IconButton(
                tooltip: 'End control',
                onPressed: () => Navigator.maybePop(context),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
            if (widget.args.transport case final DesktopAudioTransport audio
                when !widget.args.trackpadOnly)
              ValueListenableBuilder<DesktopAudioState>(
                valueListenable: audio.audioState,
                builder: (context, value, _) {
                  final playing = value == DesktopAudioState.playing;
                  final starting = value == DesktopAudioState.connecting;
                  return IconButton(
                    tooltip: switch (value) {
                      DesktopAudioState.unavailable => 'PC audio unavailable',
                      DesktopAudioState.off => 'Turn on PC audio',
                      DesktopAudioState.connecting => 'Cancel PC audio',
                      DesktopAudioState.playing => 'Mute PC audio',
                      DesktopAudioState.failed => 'Retry PC audio',
                    },
                    onPressed:
                        !state.ended && value != DesktopAudioState.unavailable
                        ? audio.toggleAudio
                        : null,
                    isSelected: playing,
                    selectedIcon: const Icon(Icons.volume_up_rounded),
                    icon: starting
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            value == DesktopAudioState.failed
                                ? Icons.volume_off_outlined
                                : Icons.volume_mute_outlined,
                          ),
                  );
                },
              ),
            PopupMenuButton<String>(
              tooltip: 'Choose screen',
              onSelected: _controller.select,
              enabled:
                  !state.ended && state.displays.isNotEmpty && !state.switching,
              itemBuilder: (context) => [
                for (final display in state.displays)
                  CheckedPopupMenuItem<String>(
                    value: display.id,
                    checked: state.selected == display.id,
                    child: Text(
                      '${display.label} · ${display.width} × ${display.height}'
                      '${display.primary ? ' · Primary' : ''}',
                    ),
                  ),
              ],
              icon: const Icon(Icons.desktop_windows_outlined),
              iconSize: 20,
            ),
            if (!widget.args.trackpadOnly)
              PopupMenuButton<MouseMode>(
                tooltip: 'Mouse mode',
                enabled: ready,
                onSelected: _controller.setMode,
                itemBuilder: (context) => [
                  for (final mode in MouseMode.values)
                    CheckedPopupMenuItem<MouseMode>(
                      value: mode,
                      checked: mode == state.mode,
                      child: Text(
                        mode == MouseMode.direct ? 'Direct touch' : 'Trackpad',
                      ),
                    ),
                ],
                icon: Icon(
                  state.mode == MouseMode.direct
                      ? Icons.touch_app_outlined
                      : Icons.mouse_outlined,
                ),
                iconSize: 20,
              ),
            PopupMenuButton<String>(
              tooltip: 'Mouse tools',
              enabled: ready,
              onSelected: (value) {
                final button = switch (value) {
                  'right' => MouseButton.right,
                  'middle' => MouseButton.middle,
                  'double' => MouseButton.doubleLeft,
                  _ => null,
                };
                if (button != null) {
                  _keyboard.hide();
                  _controller.click(button);
                } else {
                  _controller.setTool(MouseTool.values.byName(value));
                }
              },
              itemBuilder: (context) => [
                CheckedPopupMenuItem(
                  value: 'pointer',
                  checked: state.tool == MouseTool.pointer,
                  child: const Text('Pointer'),
                ),
                CheckedPopupMenuItem(
                  value: 'drag',
                  checked: state.tool == MouseTool.drag,
                  child: const Text('Left-button drag'),
                ),
                CheckedPopupMenuItem(
                  value: 'scroll',
                  checked: state.tool == MouseTool.scroll,
                  child: const Text('Scroll'),
                ),
                const PopupMenuItem(
                  value: 'right',
                  child: Text('Right-click now'),
                ),
                if (state.extraTools) ...[
                  const PopupMenuItem(
                    value: 'double',
                    child: Text('Double-click now'),
                  ),
                  const PopupMenuItem(
                    value: 'middle',
                    child: Text('Middle-click now'),
                  ),
                ],
              ],
              icon: Icon(switch (state.tool) {
                MouseTool.pointer => Icons.pan_tool_alt_outlined,
                MouseTool.drag => Icons.open_with_rounded,
                MouseTool.scroll => Icons.swap_vert_rounded,
              }),
              iconSize: 20,
            ),
            if (state.quality != null)
              PopupMenuButton<StreamQuality>(
                tooltip: 'Stream quality',
                icon: const Icon(Icons.high_quality_outlined),
                iconSize: 20,
                enabled: !state.ended,
                onSelected: _controller.setQuality,
                itemBuilder: (context) => [
                  for (final quality in StreamQuality.values)
                    CheckedPopupMenuItem(
                      value: quality,
                      checked: state.quality == quality,
                      child: Text(switch (quality) {
                        StreamQuality.fast => 'Fast (up to 540p)',
                        StreamQuality.balanced => 'Balanced (up to 720p)',
                        StreamQuality.sharp => 'Sharp (up to 1080p)',
                      }),
                    ),
                ],
              ),
            IconButton(
              tooltip: 'Keyboard',
              onPressed: ready
                  ? () {
                      _keyboard.open ? _keyboard.hide() : _keyboard.show();
                    }
                  : null,
              isSelected: _keyboard.open,
              selectedIcon: const Icon(Icons.keyboard_hide_outlined),
              icon: const Icon(Icons.keyboard_alt_outlined),
            ),
            IconButton(
              tooltip: 'Keyboard shortcuts',
              onPressed: ready ? () => _showControls(state.extraTools) : null,
              icon: const Icon(Icons.keyboard_command_key_rounded),
            ),
            if (!widget.args.trackpadOnly)
              IconButton(
                tooltip: 'Fit screen',
                onPressed: ready ? () => setState(() => _fit++) : null,
                icon: const Icon(Icons.fit_screen_outlined),
              ),
          ],
        ),
      ),
    );
  }

  void _showControls(bool extraTools) {
    if (_keyboard.open) _keyboard.hide();
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        showDragHandle: true,
        builder: (sheet) {
          Widget shortcuts(List<(RemoteKey, String)> keys) => Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (key, label) in keys)
                OutlinedButton(
                  onPressed: () {
                    Navigator.pop(sheet);
                    _controller.key(key);
                  },
                  child: Text(label),
                ),
            ],
          );

          return ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            children: [
              const SectionTitle('Keyboard shortcuts'),
              const SizedBox(height: 10),
              shortcuts([
                (RemoteKey.escape, 'Esc'),
                (RemoteKey.tab, 'Tab'),
                (RemoteKey.enter, 'Enter'),
                (RemoteKey.backspace, 'Backspace'),
                (RemoteKey.delete, 'Delete'),
                if (extraTools) ...[
                  (RemoteKey.home, 'Home'),
                  (RemoteKey.end, 'End'),
                  (RemoteKey.pageUp, 'Page Up'),
                  (RemoteKey.pageDown, 'Page Down'),
                  (RemoteKey.f2, 'F2'),
                  (RemoteKey.f5, 'F5'),
                ],
              ]),
              if (extraTools) ...[
                const SizedBox(height: 16),
                const SectionTitle('Edit and switch windows'),
                const SizedBox(height: 10),
                shortcuts(const [
                  (RemoteKey.copy, 'Copy'),
                  (RemoteKey.paste, 'Paste'),
                  (RemoteKey.undo, 'Undo'),
                  (RemoteKey.selectAll, 'Select all'),
                  (RemoteKey.switchApp, 'Switch app'),
                  (RemoteKey.showDesktop, 'Show desktop'),
                  (RemoteKey.taskManager, 'Task Manager'),
                ]),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _keyRow() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    child: Row(
      children: [
        for (final (key, label) in const [
          (RemoteKey.escape, 'Esc'),
          (RemoteKey.tab, 'Tab'),
          (RemoteKey.enter, 'Enter'),
          (RemoteKey.backspace, '⌫'),
          (RemoteKey.delete, 'Del'),
          (RemoteKey.left, '←'),
          (RemoteKey.right, '→'),
          (RemoteKey.up, '↑'),
          (RemoteKey.down, '↓'),
        ])
          TextButton(
            onPressed: () => _controller.key(key),
            child: Text(label, semanticsLabel: key.name),
          ),
      ],
    ),
  );

  String _description(String? code) => switch (code) {
    'desktop_busy' => 'Another phone is already controlling this PC.',
    'desktop_unavailable' =>
      'The Windows desktop is unavailable. Unlock the PC and try again.',
    'display_unavailable' => 'Select an available monitor with Choose screen.',
    'capture_unavailable' => 'Windows is restoring the video for this display.',
    'ended_by_host' => 'Control was ended on Windows.',
    'access_revoked' => 'This phone’s access was revoked on Windows.',
    'focus_display' => 'Click a window on the selected display before typing.',
    'input_blocked' => 'Windows did not accept input in this window.',
    'stream_closed' || 'stream_timeout' =>
      'The video connection closed. Return to the PC page and try again.',
    'bad_frame' || 'invalid_message' =>
      'The PC sent a video or control update that could not be read.',
    'ended' => 'The remote desktop session has ended.',
    'connection_closed' ||
    'hosting_stopped' => 'The Windows connection closed.',
    _ => 'Waiting for the PC’s next screen update.',
  };
}
