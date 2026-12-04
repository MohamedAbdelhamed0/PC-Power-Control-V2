import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/desktop.dart';

final desktopProvider = NotifierProvider.autoDispose
    .family<DesktopController, DesktopView, RemoteDesktopTransport>(
      DesktopController.new,
    );

class DesktopView {
  const DesktopView({
    this.displays = const [],
    this.selected,
    this.quality,
    this.extraTools = false,
    this.trackpadOnly = false,
    this.generation,
    this.notice,
    this.ended = false,
    this.switching = false,
    this.hasFrame = false,
    this.mode = MouseMode.direct,
    this.tool = MouseTool.pointer,
    this.keyboardRequest = 0,
  });

  final List<DesktopDisplay> displays;
  final String? selected;
  final StreamQuality? quality;
  final bool extraTools;
  final bool trackpadOnly;
  final int? generation;
  final String? notice;
  final bool ended;
  final bool switching;
  final bool hasFrame;
  final MouseMode mode;
  final MouseTool tool;
  final int keyboardRequest;

  bool get acceptsInput =>
      !ended &&
      !switching &&
      (hasFrame ||
          (trackpadOnly &&
              selected != null &&
              notice != 'display_unavailable'));

  DesktopDisplay? get display =>
      displays.where((item) => item.id == selected).firstOrNull;

  DesktopView copyWith({
    String? notice,
    bool clearNotice = false,
    bool? hasFrame,
    bool? switching,
    MouseMode? mode,
    MouseTool? tool,
    int? keyboardRequest,
  }) => DesktopView(
    displays: displays,
    selected: selected,
    quality: quality,
    extraTools: extraTools,
    trackpadOnly: trackpadOnly,
    generation: generation,
    notice: clearNotice ? null : (notice ?? this.notice),
    ended: ended,
    switching: switching ?? this.switching,
    hasFrame: hasFrame ?? this.hasFrame,
    mode: mode ?? this.mode,
    tool: tool ?? this.tool,
    keyboardRequest: keyboardRequest ?? this.keyboardRequest,
  );
}

class DesktopController extends Notifier<DesktopView> {
  DesktopController(this.transport);

  final RemoteDesktopTransport transport;
  final picture = ValueNotifier<ui.Image?>(null);
  DesktopFrame? _queued;
  bool _decoding = false;
  bool _disposed = false;
  int _click = 0;
  int? _keyboardClick;
  Timer? _motion;
  DesktopPoint? _absolute;
  DesktopPoint _relative = (x: 0, y: 0);

  @override
  DesktopView build() {
    final events = transport.updates.listen(_onEvent);
    ref.onDispose(() {
      _disposed = true;
      _motion?.cancel();
      unawaited(events.cancel());
      transport.close();
      _replacePicture(null);
      picture.dispose();
    });
    scheduleMicrotask(() {
      if (!_disposed) transport.start();
    });
    return const DesktopView();
  }

  int? get _ready => !_disposed && state.acceptsInput ? state.generation : null;

  void select(String id) {
    if (_disposed ||
        state.ended ||
        (id == state.selected && state.acceptsInput)) {
      return;
    }
    release();
    dismissKeyboard();
    state = state.copyWith(switching: true, hasFrame: false, clearNotice: true);
    _replacePicture(null);
    transport.select(id);
  }

  void setQuality(StreamQuality choice) {
    if (_disposed ||
        state.ended ||
        state.quality == null ||
        state.quality == choice) {
      return;
    }
    release();
    transport.setQuality(choice);
  }

  void setMode(MouseMode mode) {
    release();
    state = state.copyWith(mode: mode, tool: MouseTool.pointer);
  }

  void setTool(MouseTool tool) {
    release();
    state = state.copyWith(tool: tool);
  }

  void move(DesktopPoint? position, {double dx = 0, double dy = 0}) {
    if (_ready == null) return;
    if (state.mode == MouseMode.direct) {
      if (position == null) return;
      _absolute = position;
    } else {
      _relative = (
        x: (_relative.x + dx).clamp(-2048.0, 2048.0),
        y: (_relative.y + dy).clamp(-2048.0, 2048.0),
      );
    }
    _motion ??= Timer(const Duration(milliseconds: 16), _flushMove);
  }

  void _flushMove() {
    _motion?.cancel();
    _motion = null;
    final generation = _ready;
    final absolute = _absolute;
    final relative = _relative;
    _absolute = null;
    _relative = (x: 0, y: 0);
    if (generation == null) return;
    if (state.mode == MouseMode.direct && absolute != null) {
      transport.move(generation, absolute);
    } else if (state.mode == MouseMode.trackpad &&
        (relative.x != 0 || relative.y != 0)) {
      transport.relative(generation, relative.x, relative.y);
    }
  }

  void click(MouseButton button, {DesktopPoint? position}) {
    final generation = _ready;
    if (generation == null) return;
    _flushMove();
    final id = button == MouseButton.left ? ++_click : null;
    _keyboardClick = id;
    transport.click(generation, button, position: position, clickId: id);
  }

  void press(DesktopPoint? position) {
    if (_ready case final generation?) {
      _flushMove();
      transport.press(generation, position);
    }
  }

  void release() {
    _flushMove();
    if (_ready case final generation?) {
      transport.release(generation);
    }
  }

  void scroll(int steps) {
    if (_ready case final generation? when steps != 0) {
      _flushMove();
      transport.scroll(generation, steps.clamp(-12, 12));
    }
  }

  void write(String text) {
    final generation = _ready;
    if (generation == null || text.isEmpty) return;
    final characters = StringBuffer();
    var length = 0;
    for (final rune in text.runes) {
      if (rune == 10 || rune == 13 || rune == 9) {
        if (length > 0) transport.write(generation, characters.toString());
        characters.clear();
        length = 0;
        if (rune != 13) {
          transport.key(
            generation,
            rune == 9 ? RemoteKey.tab : RemoteKey.enter,
          );
        }
      } else if (rune >= 32 && !(rune >= 127 && rune <= 159)) {
        final next = String.fromCharCode(rune);
        final bytes = utf8.encode(next).length;
        if (length + bytes > 1024) {
          transport.write(generation, characters.toString());
          characters.clear();
          length = 0;
        }
        characters.write(next);
        length += bytes;
      }
    }
    if (length > 0) transport.write(generation, characters.toString());
  }

  void key(RemoteKey key) {
    if (_ready case final generation?) {
      transport.key(generation, key);
    }
  }

  void dismissKeyboard() => _keyboardClick = null;

  void end() => transport.close();

  void _onEvent(DesktopEvent event) {
    if (_disposed) return;
    switch (event) {
      case DesktopSelection(
        :final displays,
        :final selected,
        :final generation,
        :final issue,
        :final quality,
        :final extraTools,
        :final trackpadOnly,
      ):
        final changed = generation != state.generation;
        if (changed || issue != null) {
          _motion?.cancel();
          _motion = null;
          _absolute = null;
          _relative = (x: 0, y: 0);
          dismissKeyboard();
          _replacePicture(null);
        }
        state = DesktopView(
          displays: displays,
          selected: selected,
          quality: quality,
          extraTools: extraTools,
          trackpadOnly: trackpadOnly,
          generation: generation,
          hasFrame: !changed && issue == null && state.hasFrame,
          notice: issue,
          mode: trackpadOnly ? MouseMode.trackpad : state.mode,
          tool: state.tool,
          keyboardRequest: state.keyboardRequest,
        );
        unawaited(_drainFrames());
      case DesktopFrame():
        if (_queued case final queued?) transport.acknowledge(queued.sequence);
        _queued = event;
        unawaited(_drainFrames());
      case DesktopFocus(:final generation, :final clickId, :final editable):
        if (generation == _ready && clickId == _keyboardClick) {
          dismissKeyboard();
          if (editable) {
            state = state.copyWith(keyboardRequest: state.keyboardRequest + 1);
          }
        }
      case DesktopNotice(:final code):
        state = state.copyWith(notice: code, switching: false);
      case DesktopEnded(:final code):
        dismissKeyboard();
        _queued = null;
        _replacePicture(null);
        state = DesktopView(ended: true, notice: code);
    }
  }

  Future<void> _drainFrames() async {
    if (_disposed || _decoding) return;
    _decoding = true;
    try {
      while (!_disposed && !state.ended && _queued != null) {
        final frame = _queued!;
        final generation = state.generation;
        if (generation == null || frame.generation > generation) return;
        _queued = null;
        try {
          if (frame.generation != generation ||
              state.switching ||
              state.selected == null) {
            continue;
          }
          final image = await _decode(frame.jpeg);
          if (!_disposed &&
              frame.generation == state.generation &&
              !state.ended &&
              !state.switching) {
            _replacePicture(image);
            if (!state.hasFrame) {
              state = state.copyWith(hasFrame: true, clearNotice: true);
            }
          } else {
            image.dispose();
          }
        } catch (_) {
          if (!_disposed) state = state.copyWith(notice: 'bad_frame');
        } finally {
          transport.acknowledge(frame.sequence);
        }
      }
    } finally {
      _decoding = false;
    }
  }

  Future<ui.Image> _decode(Uint8List jpeg) async {
    final bytes = await ui.ImmutableBuffer.fromUint8List(jpeg);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(bytes);
      try {
        if (descriptor.width > 1920 ||
            descriptor.height > 1920 ||
            descriptor.width * descriptor.height > 1920 * 1080) {
          throw const FormatException('Unexpected video dimensions');
        }
        final codec = await descriptor.instantiateCodec();
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      bytes.dispose();
    }
  }

  void _replacePicture(ui.Image? next) {
    final previous = picture.value;
    picture.value = next;
    if (previous != null) {
      final scheduler = SchedulerBinding.instance;
      // Let RawImage replace its previous frame before releasing our handle.
      scheduler.addPostFrameCallback((_) => previous.dispose());
      scheduler.ensureVisualUpdate();
    }
  }
}
