import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../domain/desktop.dart';

class ViewportGeometry {
  const ViewportGeometry({
    required this.viewport,
    required this.source,
    this.zoom = 1,
    this.pan = Offset.zero,
  });

  final Size viewport;
  final Size source;
  final double zoom;
  final Offset pan;

  Rect get image {
    if (viewport.isEmpty || source.isEmpty) return Rect.zero;
    final fit = math.min(
      viewport.width / source.width,
      viewport.height / source.height,
    );
    final size = source * (fit * zoom);
    final edge = Offset(
      math.max(0, (size.width - viewport.width) / 2),
      math.max(0, (size.height - viewport.height) / 2),
    );
    return Rect.fromCenter(
      center:
          viewport.center(Offset.zero) +
          Offset(
            pan.dx.clamp(-edge.dx, edge.dx),
            pan.dy.clamp(-edge.dy, edge.dy),
          ),
      width: size.width,
      height: size.height,
    );
  }

  DesktopPoint? point(Offset position, {bool clamp = false}) {
    final rect = image;
    if (rect.isEmpty || (!clamp && !rect.contains(position))) return null;
    return (
      x: ((position.dx - rect.left) / rect.width).clamp(0.0, 1.0),
      y: ((position.dy - rect.top) / rect.height).clamp(0.0, 1.0),
    );
  }

  ViewportGeometry pinch(Offset initialCenter, Offset center, double newZoom) {
    final pivot = point(initialCenter, clamp: true);
    final next = ViewportGeometry(
      viewport: viewport,
      source: source,
      zoom: newZoom.clamp(1.0, 5.0),
    );
    if (pivot == null) return next;
    final anchor = Offset(
      next.image.left + next.image.width * pivot.x,
      next.image.top + next.image.height * pivot.y,
    );
    return ViewportGeometry(
      viewport: viewport,
      source: source,
      zoom: next.zoom,
      pan: center - anchor,
    );
  }
}

class DesktopViewport extends StatefulWidget {
  const DesktopViewport({
    super.key,
    required this.display,
    required this.picture,
    required this.mode,
    required this.tool,
    required this.fit,
    required this.move,
    required this.click,
    required this.rightClick,
    required this.press,
    required this.release,
    required this.scroll,
  });

  final DesktopDisplay display;
  final ValueNotifier<ui.Image?> picture;
  final MouseMode mode;
  final MouseTool tool;
  final int fit;
  final void Function(DesktopPoint?, {double dx, double dy}) move;
  final ValueChanged<DesktopPoint?> click;
  final ValueChanged<DesktopPoint?> rightClick;
  final ValueChanged<DesktopPoint?> press;
  final VoidCallback release;
  final ValueChanged<int> scroll;

  @override
  State<DesktopViewport> createState() => _DesktopViewportState();
}

class _DesktopViewportState extends State<DesktopViewport> {
  final _fingers = <int, Offset>{};
  bool _multi = false;
  bool _drag = false;
  bool _moved = false;
  Offset? _initial;
  Duration? _downTime;
  Offset _pinchCenter = Offset.zero;
  double _span = 0;
  double _scroll = 0;
  ViewportGeometry? _pinching;
  double _zoom = 1;
  Offset _pan = Offset.zero;

  @override
  void didUpdateWidget(covariant DesktopViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fit != widget.fit) {
      _zoom = 1;
      _pan = Offset.zero;
    }
    if (oldWidget.mode != widget.mode ||
        oldWidget.tool != widget.tool ||
        oldWidget.display.id != widget.display.id) {
      _clear();
    }
  }

  void _down(PointerDownEvent event, ViewportGeometry geometry) {
    final position = event.localPosition;
    _fingers[event.pointer] = position;
    if (_fingers.length == 2) {
      _multi = true;
      if (_drag) widget.release();
      _drag = false;
      final points = _fingers.values.toList();
      _pinchCenter = (points.first + points.last) / 2;
      _span = (points.first - points.last).distance;
      _pinching = geometry;
    }
    if (_fingers.length != 1 || _multi) return;
    final point = geometry.point(position);
    if (point == null && widget.mode == MouseMode.direct) {
      _fingers.remove(event.pointer);
      return;
    }
    _initial = position;
    _downTime = event.timeStamp;
    _moved = false;
    _scroll = 0;
  }

  void _move(PointerMoveEvent event, ViewportGeometry geometry) {
    if (!_fingers.containsKey(event.pointer)) return;
    final position = event.localPosition;
    _fingers[event.pointer] = position;
    if (_multi) {
      if (_fingers.length == 2 && _span > 0 && _pinching != null) {
        final points = _fingers.values.toList();
        final next = _pinching!.pinch(
          _pinchCenter,
          (points.first + points.last) / 2,
          _pinching!.zoom * (points.first - points.last).distance / _span,
        );
        setState(() {
          _zoom = next.zoom;
          _pan = next.image.center - next.viewport.center(Offset.zero);
        });
      }
      return;
    }
    if (_initial == null) return;
    if ((position - _initial!).distance > 6) _moved = true;
    if (widget.tool == MouseTool.drag && !_drag) {
      if (!_moved) return;
      _drag = true;
      widget.press(
        widget.mode == MouseMode.direct ? geometry.point(_initial!) : null,
      );
    }
    if (widget.tool == MouseTool.scroll) {
      if (_scroll == 0 && widget.mode == MouseMode.direct) {
        widget.move(geometry.point(_initial!));
      }
      _scroll += event.delta.dy;
      final steps = (_scroll / 24).truncate();
      if (steps != 0) {
        widget.scroll(steps);
        _scroll -= steps * 24;
      }
    } else if (widget.mode == MouseMode.direct) {
      widget.move(geometry.point(position, clamp: _drag));
    } else {
      widget.move(null, dx: event.delta.dx, dy: event.delta.dy);
    }
  }

  void _up(PointerUpEvent event, ViewportGeometry geometry) {
    if (_fingers.remove(event.pointer) == null) return;
    if (_drag) {
      _drag = false;
      widget.release();
    } else if (!_multi &&
        !_moved &&
        _downTime != null &&
        widget.tool == MouseTool.pointer) {
      final point = geometry.point(event.localPosition);
      if (point != null || widget.mode == MouseMode.trackpad) {
        final clicked = widget.mode == MouseMode.direct ? point : null;
        if (event.timeStamp - _downTime! >= const Duration(milliseconds: 500)) {
          widget.rightClick(clicked);
        } else {
          widget.click(clicked);
        }
      }
    }
    if (_fingers.isEmpty) _clear();
  }

  void _clear() {
    if (_drag) widget.release();
    _fingers.clear();
    _drag = false;
    _multi = false;
    _pinching = null;
    _initial = null;
    _downTime = null;
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final geometry = ViewportGeometry(
          viewport: constraints.biggest,
          source: Size(
            widget.display.width.toDouble(),
            widget.display.height.toDouble(),
          ),
          zoom: _zoom,
          pan: _pan,
        );
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (event) => _down(event, geometry),
          onPointerMove: (event) => _move(event, geometry),
          onPointerUp: (event) => _up(event, geometry),
          onPointerCancel: (_) => _clear(),
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned.fromRect(
                rect: geometry.image,
                child: ValueListenableBuilder<ui.Image?>(
                  valueListenable: widget.picture,
                  builder: (context, image, _) => RawImage(
                    image: image,
                    fit: BoxFit.fill,
                    filterQuality: FilterQuality.medium,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}
