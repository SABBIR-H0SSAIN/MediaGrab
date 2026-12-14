import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mediagrab/core/theme/app_theme.dart';
import 'package:mediagrab/features/extractor/presentation/widgets/batch_edit_link_dialog.dart';
import 'package:mediagrab/features/home/presentation/widgets/quick_actions_row.dart';
import 'package:mediagrab/shared/widgets/media_link_field.dart';

void main() {
  testWidgets('playlist uses compact home field with Paste and Clear', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async =>
              call.method == 'Clipboard.getData'
                  ? {'text': 'https://youtube.com/playlist?list=PL_demo'}
                  : null,
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(
            body: SingleChildScrollView(child: QuickActionsRow()),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Playlists'));
    await tester.pumpAndSettle();
    expect(find.byType(MediaLinkField), findsOneWidget);
    final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
    expect(
      dialog.insetPadding,
      const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    );
    expect(dialog.actionsAlignment, MainAxisAlignment.end);
    expect(dialog.actionsPadding, const EdgeInsets.fromLTRB(16, 0, 16, 16));

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.maxLines, 1);
    expect(field.decoration?.labelText, isNull);
    final fieldSize = tester.getSize(find.byType(TextField));
    expect(fieldSize.height, lessThanOrEqualTo(60));
    expect(fieldSize.width, greaterThanOrEqualTo(270));
    await tester.tap(find.byTooltip('Paste from clipboard'));
    await tester.pumpAndSettle();
    expect(
      find.text('https://youtube.com/playlist?list=PL_demo'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Clear'));
    await tester.pumpAndSettle();
    expect(field.controller!.text, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('playlist dialog accepts music.youtube.com and root ?list= URLs', (
    tester,
  ) async {
    final navigated = <String>[];
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder:
              (_, _) => const Scaffold(
                body: SingleChildScrollView(child: QuickActionsRow()),
              ),
        ),
        GoRoute(
          path: '/media-info',
          builder: (_, state) {
            final url = state.uri.queryParameters['url'] ?? '';
            navigated.add(url);
            return Scaffold(body: Text('Media: $url'));
          },
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(theme: AppTheme.dark(), routerConfig: router),
      ),
    );

    for (final testUrl in const [
      'https://music.youtube.com/playlist?list=PL_music',
      'https://youtube.com/?list=PL_root',
    ]) {
      await tester.tap(find.text('Playlists'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), testUrl);
      await tester.tap(find.text('Load Playlist'));
      await tester.pumpAndSettle();
      expect(
        find.text('Enter a YouTube link containing a playlist.'),
        findsNothing,
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(navigated.last, testUrl);
      router.pop();
      await tester.pumpAndSettle();
    }
    expect(navigated, [
      'https://music.youtube.com/playlist?list=PL_music',
      'https://youtube.com/?list=PL_root',
    ]);
  });

  testWidgets(
    'BatchEditLinkDialog uses compact modal inset padding and full input width',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder:
                  (context) => FilledButton(
                    onPressed:
                        () => showDialog<String>(
                          context: context,
                          builder:
                              (_) => BatchEditLinkDialog(
                                initialUrl: 'https://youtu.be/dQw4w9WgXcQ',
                                validate: (_) => null,
                              ),
                        ),
                    child: const Text('Open Edit'),
                  ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Edit'));
      await tester.pumpAndSettle();

      final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
      expect(
        dialog.insetPadding,
        const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      );
      expect(dialog.actionsPadding, const EdgeInsets.fromLTRB(16, 0, 16, 16));
      expect(dialog.actionsAlignment, MainAxisAlignment.end);
      expect(
        tester.getSize(find.byKey(const ValueKey('batch_edit_url'))).width,
        greaterThanOrEqualTo(270),
      );
    },
  );
}
