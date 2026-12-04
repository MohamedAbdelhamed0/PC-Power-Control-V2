import 'package:flutter/material.dart';

abstract final class PcPowerTheme {
  static const ink = Color(0xFF102522);
  static const mint = Color(0xFF9BF2CC);
  static const mono = 'packages/pc_power_ui/IBM Plex Mono';
  static const _sans = 'packages/pc_power_ui/Space Grotesk';

  static final light = _build(Brightness.light);
  static final dark = _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final colors =
        ColorScheme.fromSeed(
          seedColor: const Color(0xFF008366),
          brightness: brightness,
        ).copyWith(
          primary: dark ? mint : const Color(0xFF00614E),
          onPrimary: dark ? const Color(0xFF103028) : Colors.white,
          primaryContainer: dark
              ? const Color(0xFF1D463B)
              : const Color(0xFFD6F3E7),
          onPrimaryContainer: dark ? mint : const Color(0xFF064E3E),
          surface: dark ? const Color(0xFF101B19) : const Color(0xFFF4F5EF),
          surfaceContainerLow: dark ? const Color(0xFF192824) : Colors.white,
          surfaceContainer: dark
              ? const Color(0xFF1C2D29)
              : const Color(0xFFE9EFE8),
          surfaceContainerHighest: dark
              ? const Color(0xFF2A3A35)
              : const Color(0xFFE0E9E1),
          onSurface: dark ? const Color(0xFFE8F2EB) : const Color(0xFF172B25),
          onSurfaceVariant: dark
              ? const Color(0xFFB9CCC3)
              : const Color(0xFF465F55),
          outline: dark ? const Color(0xFF77968A) : const Color(0xFF718B80),
          outlineVariant: dark
              ? const Color(0xFF344A42)
              : const Color(0xFFCDDAD1),
        );
    final card = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
    );
    final button = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    final theme = ThemeData(
      brightness: brightness,
      useMaterial3: true,
      colorScheme: colors,
      fontFamily: _sans,
      scaffoldBackgroundColor: colors.surface,
      appBarTheme: AppBarThemeData(
        backgroundColor: colors.surface,
        foregroundColor: colors.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      cardTheme: CardThemeData(
        margin: EdgeInsets.zero,
        color: colors.surfaceContainerLow,
        elevation: 0,
        shape: card.copyWith(side: BorderSide(color: colors.outlineVariant)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          shape: button,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          shape: button,
        ),
      ),
      dividerTheme: DividerThemeData(
        color: colors.outlineVariant,
        thickness: 1,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.surfaceContainerLow,
        shape: card,
      ),
    );

    TextStyle heading(double size, {double weight = 650}) => TextStyle(
      fontSize: size,
      height: 1.13,
      letterSpacing: -size * .027,
      fontVariations: [FontVariation('wght', weight)],
    );

    return theme.copyWith(
      textTheme: theme.textTheme.copyWith(
        displaySmall: theme.textTheme.displaySmall!.merge(heading(44)),
        headlineLarge: theme.textTheme.headlineLarge!.merge(heading(34)),
        headlineMedium: theme.textTheme.headlineMedium!.merge(heading(28)),
        headlineSmall: theme.textTheme.headlineSmall!.merge(heading(24)),
        titleLarge: theme.textTheme.titleLarge!.merge(heading(20)),
        titleMedium: theme.textTheme.titleMedium!.merge(heading(16)),
        bodyMedium: theme.textTheme.bodyMedium!.copyWith(
          fontSize: 15,
          height: 1.45,
        ),
        labelLarge: theme.textTheme.labelLarge!.copyWith(fontSize: 14),
      ),
    );
  }
}
