import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediagrab/core/theme/app_theme.dart';

void main() {
  group('AppTheme dynamic dark surfaces and system overlay styles', () {
    test(
      'dark mode with dynamicScheme preserves dynamic surfaceContainer roles',
      () {
        final dynamicDark = ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: Brightness.dark,
        );
        final theme = AppTheme.dark(dynamicScheme: dynamicDark);

        expect(theme.colorScheme.surface, dynamicDark.surface);
        expect(
          theme.colorScheme.surfaceContainerLowest,
          dynamicDark.surfaceContainerLowest,
        );
        expect(
          theme.colorScheme.surfaceContainerLow,
          dynamicDark.surfaceContainerLow,
        );
        expect(
          theme.colorScheme.surfaceContainer,
          dynamicDark.surfaceContainer,
        );
        expect(
          theme.colorScheme.surfaceContainerHigh,
          dynamicDark.surfaceContainerHigh,
        );
        expect(
          theme.colorScheme.surfaceContainerHighest,
          dynamicDark.surfaceContainerHighest,
        );
      },
    );

    test(
      'AMOLED dark mode with dynamicScheme overrides only surface and surfaceContainerLowest to black',
      () {
        final dynamicDark = ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: Brightness.dark,
        );
        final theme = AppTheme.dark(dynamicScheme: dynamicDark, amoled: true);

        expect(theme.colorScheme.surface, Colors.black);
        expect(theme.colorScheme.surfaceContainerLowest, Colors.black);
        expect(
          theme.colorScheme.surfaceContainerLow,
          dynamicDark.surfaceContainerLow,
        );
        expect(
          theme.colorScheme.surfaceContainer,
          dynamicDark.surfaceContainer,
        );
        expect(
          theme.colorScheme.surfaceContainerHigh,
          dynamicDark.surfaceContainerHigh,
        );
        expect(
          theme.colorScheme.surfaceContainerHighest,
          dynamicDark.surfaceContainerHighest,
        );
      },
    );

    test(
      'AppBar systemOverlayStyle uses transparent status bar and high-contrast icons in Light, Dark, and AMOLED',
      () {
        final lightStyle = AppTheme.light().appBarTheme.systemOverlayStyle;
        final darkStyle = AppTheme.dark().appBarTheme.systemOverlayStyle;
        final amoledStyle =
            AppTheme.dark(amoled: true).appBarTheme.systemOverlayStyle;

        expect(lightStyle, isNotNull);
        expect(lightStyle!.statusBarColor, Colors.transparent);
        expect(lightStyle.statusBarIconBrightness, Brightness.dark);
        expect(lightStyle.systemStatusBarContrastEnforced, isFalse);

        expect(darkStyle, isNotNull);
        expect(darkStyle!.statusBarColor, Colors.transparent);
        expect(darkStyle.statusBarIconBrightness, Brightness.light);
        expect(darkStyle.systemStatusBarContrastEnforced, isFalse);

        expect(amoledStyle, isNotNull);
        expect(amoledStyle!.statusBarColor, Colors.transparent);
        expect(amoledStyle.statusBarIconBrightness, Brightness.light);
        expect(amoledStyle.systemNavigationBarColor, Colors.black);
      },
    );

    test(
      'preserves FilledButton minimumSize, DialogTheme paddings, and InputDecorationTheme contentPadding',
      () {
        for (final theme in [
          AppTheme.light(),
          AppTheme.dark(),
          AppTheme.dark(amoled: true),
        ]) {
          expect(
            theme.filledButtonTheme.style?.minimumSize?.resolve({}),
            const Size(0, 48),
          );
          expect(
            theme.dialogTheme.actionsPadding,
            const EdgeInsets.only(left: 16, right: 16, bottom: 16),
          );
          expect(
            theme.dialogTheme.insetPadding,
            const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          );
          expect(
            theme.inputDecorationTheme.contentPadding,
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          );
        }
      },
    );
  });
}
