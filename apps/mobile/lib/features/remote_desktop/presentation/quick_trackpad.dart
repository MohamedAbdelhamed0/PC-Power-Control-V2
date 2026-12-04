import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../domain/desktop.dart';

class QuickTrackpad extends StatefulWidget {
  const QuickTrackpad({
    super.key,
    required this.tool,
    required this.move,
    required this.click,
    required this.press,
    required this.release,
    required this.scroll,
  });

  final MouseTool tool;
  final ValueChanged<Offset> move;
  final ValueChanged<MouseButton> click;
  final VoidCallback press;
  final VoidCallback release;
  final ValueChanged<int> scroll;

  @override
  State<QuickTrackpad> createState() => _QuickTrackpadState();
}

class _QuickTrackpadState extends State<QuickTrackpad> {
  final _origins = <int, Offset>{};
  int _maxFingers = 0;
  bool _moved = false;
  bool _dragging = false;
  double _wheel = 0;

  @override
  void didUpdateWidget(QuickTrackpad oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tool != widget.tool) _clear();
  }

  void _down(PointerDownEvent event) {
    _origins[event.pointer] = event.localPosition;
    _maxFingers = math.max(_maxFingers, _origins.length);
    if (_origins.length > 1) _releaseDrag();
  }

  void _move(PointerMoveEvent event) {
    final start = _origins[event.pointer];
    if (start == null) return;
    if ((event.localPosition - start).distance > 6) _moved = true;
    if (_maxFingers == 2 && _origins.length == 2) {
      _scroll(event.delta.dy / 2);
      return;
    }
    if (_maxFingers != 1 || !_moved) return;
    if (widget.tool == MouseTool.scroll) {
      _scroll(event.delta.dy);
      return;
    }
    if (widget.tool == MouseTool.drag && !_dragging) {
      _dragging = true;
      widget.press();
    }
    widget.move(event.delta);
  }

  void _scroll(double delta) {
    _wheel -= delta;
    final steps = (_wheel / 24).truncate().clamp(-12, 12);
    if (steps != 0) {
      _wheel -= steps * 24;
      _moved = true;
      widget.scroll(steps);
    }
  }

  void _up(PointerUpEvent event) {
    if (_origins.remove(event.pointer) == null || _origins.isNotEmpty) return;
    if (!_dragging && !_moved && widget.tool == MouseTool.pointer) {
      if (_maxFingers == 1) widget.click(MouseButton.left);
      if (_maxFingers == 2) widget.click(MouseButton.right);
    }
    _clear();
  }

  void _releaseDrag() {
    if (_dragging) widget.release();
    _dragging = false;
  }

  void _clear() {
    _releaseDrag();
    _origins.clear();
    _maxFingers = 0;
    _moved = false;
    _wheel = 0;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hint = switch (widget.tool) {
      MouseTool.pointer =>
        'Swipe to move, tap to click.\nUse two fingers to scroll or right-click.',
      MouseTool.drag => 'Swipe to hold and drag with the left button.',
      MouseTool.scroll => 'Swipe up or down to scroll.',
    };
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: (_) => _clear(),
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            border: Border.all(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(24),
          ),
          child: SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.touch_app_outlined, color: colors.primary, size: 32),
                const SizedBox(height: 8),
                Text(
                  hint,
                  style: theme.textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
