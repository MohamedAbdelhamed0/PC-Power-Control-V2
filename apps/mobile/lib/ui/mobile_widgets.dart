import 'package:flutter/material.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

class MobilePage extends StatelessWidget {
  const MobilePage({
    super.key,
    required this.title,
    required this.children,
    this.actions,
    this.onRefresh,
    this.bottomBar,
  });

  final Widget title;
  final List<Widget> children;
  final List<Widget>? actions;
  final Future<void> Function()? onRefresh;
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: title, actions: actions),
    bottomNavigationBar: bottomBar,
    body: SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final inset = ((constraints.maxWidth - 600) / 2)
              .clamp(16.0, double.infinity)
              .toDouble();
          final body = ListView(
            physics: onRefresh == null
                ? null
                : const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(inset, 8, inset, 28),
            children: children,
          );
          final refresh = onRefresh;
          return refresh == null
              ? body
              : RefreshIndicator(onRefresh: refresh, child: body);
        },
      ),
    ),
  );
}

class MobileHeader extends StatelessWidget {
  const MobileHeader({
    super.key,
    required this.icon,
    required this.title,
    this.detail,
    this.status,
    this.active = false,
    this.child,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final String? status;
  final bool active;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.primaryContainer, colors.surfaceContainer],
        ),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                MobileIcon(icon),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.headlineSmall),
                      if (detail case final copy?)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            copy,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (status case final label?) ...[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: StatusLabel(
                  label: label,
                  icon: active
                      ? Icons.check_circle_outline_rounded
                      : Icons.info_outline_rounded,
                  active: active,
                ),
              ),
            ],
            if (child case final content?) ...[
              const SizedBox(height: 16),
              content,
            ],
          ],
        ),
      ),
    );
  }
}

class MobileIcon extends StatelessWidget {
  const MobileIcon(this.icon, {super.key});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: 22, color: colors.onPrimaryContainer),
    );
  }
}

class FeatureTile extends StatelessWidget {
  const FeatureTile({
    super.key,
    required this.icon,
    required this.title,
    required this.detail,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 112),
            child: Padding(
              padding: const EdgeInsets.all(13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      MobileIcon(icon),
                      const Spacer(),
                      Icon(
                        Icons.arrow_outward_rounded,
                        size: 16,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                  const SizedBox(height: 9),
                  Text(title, style: theme.textTheme.titleMedium),
                  Text(
                    detail,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class FeatureTiles extends StatelessWidget {
  const FeatureTiles({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 10.0;
      final twoColumns =
          constraints.maxWidth >= 310 &&
          MediaQuery.textScalerOf(context).scale(16) <= 22;
      final width = twoColumns
          ? (constraints.maxWidth - gap) / 2
          : constraints.maxWidth;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

class MobileNotice extends StatelessWidget {
  const MobileNotice(this.message, {super.key, this.error = false, this.icon});

  final String message;
  final bool error;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = error
        ? colors.onErrorContainer
        : colors.onSecondaryContainer;
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: error ? colors.errorContainer : colors.secondaryContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(
                icon ??
                    (error
                        ? Icons.error_outline_rounded
                        : Icons.info_outline_rounded),
                color: foreground,
                size: 19,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(message, style: TextStyle(color: foreground)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
