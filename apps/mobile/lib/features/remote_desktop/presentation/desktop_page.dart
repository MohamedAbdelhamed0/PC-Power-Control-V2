import 'dart:ui' show FlutterView;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../controller/desktop_controller.dart';
import '../domain/desktop.dart';
import 'desktop_viewport.dart';
import 'keyboard_relay.dart';

class DesktopRouteArgs {
  const DesktopRouteArgs(this.name, this.transport);
  final String name;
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
    final ready = state.hasFrame && !state.ended && !state.switching;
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
        if (state.notice != null && ready)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              _description(state.notice),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        Expanded(
          child: ready && display != null
              ? DesktopViewport(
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
                  child: EmptyPanel(
                    icon: state.ended
                        ? Icons.link_off_rounded
                        : Icons.desktop_windows_outlined,
                    title: state.ended
                        ? 'Control ended'
                        : state.switching
                        ? 'Switching display'
                        : state.notice == 'display_unavailable'
                        ? 'Choose a display'
                        : 'Opening live view',
                    description: _description(state.notice),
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
              toolbarHeight: 44,
              title: Text(
                widget.args.name,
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
    return SingleChildScrollView(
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
              if (value == 'right') {
                _keyboard.hide();
                _controller.click(MouseButton.right);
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
            icon: const Icon(Icons.keyboard_alt_outlined),
          ),
          IconButton(
            tooltip: 'Fit screen',
            onPressed: ready ? () => setState(() => _fit++) : null,
            icon: const Icon(Icons.fit_screen_outlined),
          ),
        ],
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
    'display_unavailable' => 'Select an available monitor from Screen.',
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
