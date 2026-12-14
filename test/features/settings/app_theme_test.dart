import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediagrab/core/theme/app_colors.dart';
import 'package:mediagrab/core/theme/app_theme.dart';
import 'package:mediagrab/core/theme/hero_wave_palette.dart';

void main() {
  group('AppTheme and getTheme', () {
    test('getTheme returns light theme for Brightness.light', () {
      final theme = getTheme(Brightness.light);
      expect(theme.brightness, Brightness.light);
      expect(theme.useMaterial3, isTrue);
    });

    test('getTheme returns Modern Blue dark theme for Brightness.dark', () {
      final theme = getTheme(Brightness.dark);
      expect(theme.brightness, Brightness.dark);
      expect(theme.useMaterial3, isTrue);
      expect(theme.scaffoldBackgroundColor, AppColors.darkBackground);
      expect(theme.colorScheme.primary, const Color(0xFF60A5FA));
      expect(theme.colorScheme.primaryContainer, const Color(0xFF1E3A8A));
      expect(theme.colorScheme.onPrimary, const Color(0xFF06183A));
      expect(theme.colorScheme.onPrimaryContainer, const Color(0xFFDBEAFE));
      expect(theme.colorScheme.secondaryContainer, const Color(0xFF172554));
      expect(theme.colorScheme.onSecondaryContainer, const Color(0xFFBFDBFE));

      final explicitBlue = AppTheme.dark(
        seedColor: AppThemePalette.blue.seedColor,
      );
      expect(explicitBlue.colorScheme.primary, const Color(0xFF60A5FA));
    });

    test('AMOLED mode sets pure black scaffold and surface in dark theme', () {
      final amoledTheme = AppTheme.getTheme(Brightness.dark, amoled: true);
      expect(amoledTheme.scaffoldBackgroundColor, const Color(0xFF000000));
      expect(amoledTheme.colorScheme.surface, const Color(0xFF000000));
      expect(
        amoledTheme.colorScheme.surfaceContainerLowest,
        const Color(0xFF000000),
      );
      expect(
        amoledTheme.navigationBarTheme.backgroundColor,
        const Color(0xFF000000),
      );
    });

    test('AMOLED mode does not affect light theme', () {
      final lightTheme = AppTheme.getTheme(Brightness.light, amoled: true);
      expect(lightTheme.brightness, Brightness.light);
      expect(
        lightTheme.scaffoldBackgroundColor,
        isNot(const Color(0xFF000000)),
      );
    });

    test('dynamic accent is applied to navigation and tabs', () {
      final scheme = ColorScheme.fromSeed(seedColor: Colors.green);
      final theme = AppTheme.light(dynamicScheme: scheme);
      expect(theme.tabBarTheme.indicatorColor, scheme.primary);
      expect(
        theme.navigationBarTheme.indicatorColor,
        scheme.secondaryContainer,
      );
      expect(theme.colorScheme.onPrimary, scheme.onPrimary);
      expect(
        theme.filledButtonTheme.style!.minimumSize!.resolve({}),
        const Size(0, 48),
      );
    });

    test('custom seedColor modifies colorScheme', () {
      const customSeed = Color(0xFF00FF00);
      final customTheme = AppTheme.getTheme(
        Brightness.light,
        seedColor: customSeed,
      );
      final defaultTheme = AppTheme.getTheme(Brightness.light);

      expect(
        customTheme.colorScheme.primary,
        isNot(equals(defaultTheme.colorScheme.primary)),
      );
    });

    test('all 8 AppThemePalette values build distinct themes and matching hero waves', () {
      expect(AppThemePalette.values.length, 8);
      final darkPrimaries = <Color>{};
      final lightPrimaries = <Color>{};

      for (final palette in AppThemePalette.values) {
        final lightTheme = AppTheme.light(seedColor: palette.seedColor);
        final darkTheme = AppTheme.dark(seedColor: palette.seedColor);

        lightPrimaries.add(lightTheme.colorScheme.primary);
        darkPrimaries.add(darkTheme.colorScheme.primary);

        final lightWave = lightTheme.extension<HeroWavePalette>();
        final darkWave = darkTheme.extension<HeroWavePalette>();
        expect(lightWave, isNotNull);
        expect(darkWave, isNotNull);
        expect(lightWave!.accent, lightTheme.colorScheme.primary);
        expect(darkWave!.accent, darkTheme.colorScheme.primary);
        expect(darkWave.accent, isNot(HeroWavePalette.reference.accent));
      }

      expect(lightPrimaries.length, AppThemePalette.values.length);
      expect(darkPrimaries.length, AppThemePalette.values.length);
    });

    test(
      'neutral surface, text, and outline colors stay identical across all 8 palettes in Light and Dark modes',
      () {
        final baseLight = AppTheme.light(
          seedColor: AppThemePalette.blue.seedColor,
        ).colorScheme;
        final baseDark = AppTheme.dark(
          seedColor: AppThemePalette.blue.seedColor,
        ).colorScheme;
        final baseAmoled = AppTheme.dark(
          seedColor: AppThemePalette.blue.seedColor,
          amoled: true,
        ).colorScheme;

        for (final palette in AppThemePalette.values) {
          final light = AppTheme.light(seedColor: palette.seedColor).colorScheme;
          expect(light.surface, AppColors.lightBackground);
          expect(light.surfaceContainerLowest, AppColors.lightSurface);
          expect(light.surfaceContainerLow, AppColors.lightSurface);
          expect(light.surfaceContainer, AppColors.lightSurfaceElevated);
          expect(light.surfaceContainerHigh, const Color(0xFFE9EDF5));
          expect(light.surfaceContainerHighest, const Color(0xFFE1E6F0));
          expect(light.onSurface, AppColors.textLightPrimary);
          expect(light.onSurfaceVariant, AppColors.textLightMuted);
          expect(light.outlineVariant, AppColors.lightSurfaceBorder);
          expect(light.outline, const Color(0xFFCBD5E1));
          expect(light.surface, baseLight.surface);
          expect(light.onSurface, baseLight.onSurface);

          final dark = AppTheme.dark(seedColor: palette.seedColor).colorScheme;
          expect(dark.surface, AppColors.darkBackground);
          expect(dark.surfaceContainerLowest, AppColors.darkBackground);
          expect(dark.surfaceContainerLow, AppColors.darkSurface);
          expect(dark.surfaceContainer, AppColors.darkSurface);
          expect(dark.surfaceContainerHigh, AppColors.darkSurfaceElevated);
          expect(dark.surfaceContainerHighest, const Color(0xFF243045));
          expect(dark.onSurface, const Color(0xFFF1F5F9));
          expect(dark.onSurfaceVariant, const Color(0xFF94A3B8));
          expect(dark.outline, const Color(0xFF475569));
          expect(dark.outlineVariant, AppColors.darkSurfaceBorder);
          expect(dark.surface, baseDark.surface);
          expect(dark.onSurface, baseDark.onSurface);

          final amoled =
              AppTheme.dark(
                seedColor: palette.seedColor,
                amoled: true,
              ).colorScheme;
          expect(amoled.surface, Colors.black);
          expect(amoled.surfaceContainerLowest, Colors.black);
          expect(amoled.onSurface, baseAmoled.onSurface);
          expect(amoled.onSurfaceVariant, baseAmoled.onSurfaceVariant);
          expect(amoled.outline, baseAmoled.outline);
        }
      },
    );

    test('uses compact dialog insetPadding and input contentPadding', () {
      final theme = AppTheme.dark();
      expect(
        theme.dialogTheme.insetPadding,
        const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      );
      expect(
        theme.inputDecorationTheme.contentPadding,
        const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      );
    });
  });
}
