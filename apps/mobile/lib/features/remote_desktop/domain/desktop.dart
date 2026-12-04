import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;

class DesktopDisplay {
  const DesktopDisplay({
    required this.id,
    required this.label,
    required this.width,
    required this.height,
    required this.primary,
  });

  final String id;
  final String label;
  final int width;
  final int height;
  final bool primary;
}

sealed class DesktopEvent {
  const DesktopEvent();
}

class DesktopSelection extends DesktopEvent {
  const DesktopSelection(
    this.displays,
    this.selected,
    this.generation,
    this.issue, {
    this.quality,
    this.extraTools = false,
    this.trackpadOnly = false,
  });
  final List<DesktopDisplay> displays;
  final String? selected;
  final int generation;
  final String? issue;
  final StreamQuality? quality;
  final bool extraTools;
  final bool trackpadOnly;
}

class DesktopFrame extends DesktopEvent {
  const DesktopFrame(this.generation, this.sequence, this.jpeg);
  final int generation;
  final int sequence;
  final Uint8List jpeg;
}

class DesktopFocus extends DesktopEvent {
  const DesktopFocus(this.generation, this.clickId, this.editable);
  final int generation;
  final int clickId;
  final bool editable;
}

class DesktopNotice extends DesktopEvent {
  const DesktopNotice(this.code);
  final String code;
}

class DesktopEnded extends DesktopEvent {
  const DesktopEnded(this.code);
  final String code;
}

enum StreamQuality { fast, balanced, sharp }

enum MouseMode { direct, trackpad }

enum MouseTool { pointer, drag, scroll }

enum RemoteKey {
  escape,
  tab,
  enter,
  backspace,
  delete,
  left,
  right,
  up,
  down,
  home,
  end,
  pageUp,
  pageDown,
  f2,
  f5,
  copy,
  paste,
  undo,
  selectAll,
  switchApp,
  showDesktop,
  taskManager,
}

enum MouseButton { left, right, middle, doubleLeft }

typedef DesktopPoint = ({double x, double y});

abstract interface class RemoteDesktopTransport {
  Stream<DesktopEvent> get updates;
  void start();
  void select(String id);
  void setQuality(StreamQuality quality);
  void move(int generation, DesktopPoint position);
  void relative(int generation, double dx, double dy);
  void click(
    int generation,
    MouseButton button, {
    DesktopPoint? position,
    int? clickId,
  });
  void press(int generation, DesktopPoint? position);
  void release(int generation);
  void scroll(int generation, int steps);
  void write(int generation, String text);
  void key(int generation, RemoteKey key);
  void acknowledge(int sequence);
  void close();
}

enum DesktopAudioState { unavailable, off, connecting, playing, failed }

abstract interface class DesktopAudioTransport {
  ValueListenable<DesktopAudioState> get audioState;
  void toggleAudio();
}

abstract interface class QuickTrackpadSource {
  RemoteDesktopTransport? openQuickTrackpad();
}

abstract interface class RemoteDesktopSource {
  RemoteDesktopTransport? openDesktop();
}
