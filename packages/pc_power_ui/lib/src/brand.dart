import 'package:flutter/material.dart';

import 'theme.dart';

class PcPowerMark extends StatelessWidget {
  const PcPowerMark({super.key, this.size = 36});

  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/pc_power_mark.png',
    package: 'pc_power_ui',
    width: size,
    height: size,
    excludeFromSemantics: true,
  );
}

class PcPowerWordmark extends StatelessWidget {
  const PcPowerWordmark({super.key});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const PcPowerMark(),
      const SizedBox(width: 10),
      Flexible(
        child: Text(
          'PC Power Control',
          style: Theme.of(context).textTheme.titleMedium,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ],
  );
}

class SignalPanel extends StatelessWidget {
  const SignalPanel({
    super.key,
    required this.title,
    required this.description,
    required this.active,
    this.status,
    this.action,
  });

  final String title;
  final String description;
  final bool active;
  final Widget? status;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: PcPowerTheme.dark,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: ColoredBox(
          color: PcPowerTheme.ink,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final desktop = constraints.maxWidth >= 580;
              final colors = Theme.of(context).colorScheme;
              final type = Theme.of(context).textTheme;
              final intro = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (status case final status?) ...[
                    status,
                    const SizedBox(height: 16),
                  ],
                  Text(
                    title,
                    style: (desktop ? type.displaySmall : type.headlineLarge)
                        ?.copyWith(color: colors.onSurface),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    description,
                    style: type.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  if (action case final action?) ...[
                    const SizedBox(height: 20),
                    action,
                  ],
                ],
              );
              final diagram = SizedBox(
                height: desktop ? 156 : 76,
                width: desktop ? 260 : 164,
                child: CustomPaint(painter: _SignalPainter(active)),
              );
              return Padding(
                padding: EdgeInsets.all(desktop ? 32 : 24),
                child: desktop
                    ? Row(
                        children: [
                          Expanded(child: intro),
                          const SizedBox(width: 32),
                          diagram,
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          intro,
                          const SizedBox(height: 16),
                          Align(
                            alignment: Alignment.centerRight,
                            child: diagram,
                          ),
                        ],
                      ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _SignalPainter extends CustomPainter {
  const _SignalPainter(this.active);

  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 240, size.height / 112);
    final grid = Paint()..color = const Color(0xFF34534F);
    for (var x = 0.0; x < 240; x += 12) {
      for (var y = 2.0; y < 112; y += 12) {
        canvas.drawCircle(Offset(x, y), .8, grid);
      }
    }
    final outline = Paint()
      ..color = const Color(0xFF82A9A0)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final link = Paint()
      ..color = active ? PcPowerTheme.mint : const Color(0xFF5B867D)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    final fill = Paint()..color = const Color(0xFF183A36);
    final monitor = RRect.fromRectAndRadius(
      const Rect.fromLTWH(8, 27, 74, 52),
      const Radius.circular(8),
    );
    final phone = RRect.fromRectAndRadius(
      const Rect.fromLTWH(194, 28, 34, 58),
      const Radius.circular(7),
    );
    canvas.drawRRect(monitor, fill);
    canvas.drawRRect(monitor, outline);
    canvas.drawRRect(phone, fill);
    canvas.drawRRect(phone, outline);
    canvas.drawLine(const Offset(45, 79), const Offset(45, 89), outline);
    canvas.drawLine(const Offset(33, 89), const Offset(57, 89), outline);
    canvas.drawLine(const Offset(207, 78), const Offset(215, 78), outline);
    canvas.drawPath(
      Path()
        ..moveTo(82, 53)
        ..lineTo(111, 53)
        ..lineTo(125, 39)
        ..lineTo(194, 39)
        ..moveTo(194, 68)
        ..lineTo(159, 68)
        ..lineTo(145, 82)
        ..lineTo(109, 82)
        ..lineTo(96, 69)
        ..lineTo(82, 69),
      link,
    );
    for (final point in const [
      Offset(111, 53),
      Offset(159, 68),
      Offset(138, 39),
      Offset(132, 82),
    ]) {
      canvas.drawCircle(point, 3, fill);
      canvas.drawCircle(point, 3, link);
    }
  }

  @override
  bool shouldRepaint(_SignalPainter oldDelegate) =>
      active != oldDelegate.active;
}
