import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mediagrab/core/constants/app_constants.dart';
import 'package:mediagrab/core/theme/app_theme.dart';
import 'package:mediagrab/features/home/presentation/providers/home_provider.dart';
import 'package:mediagrab/features/home/presentation/screens/home_screen.dart';
import 'package:mediagrab/features/home/presentation/widgets/quick_actions_row.dart';
import 'package:mediagrab/features/home/presentation/widgets/recent_downloads_section.dart';
import 'package:mediagrab/features/home/presentation/widgets/url_input_card.dart';

void main() {
  String? mockClipboardText;

  setUp(() {
    mockClipboardText = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (
          MethodCall methodCall,
        ) async {
          if (methodCall.method == 'Clipboard.getData') {
            return {'text': mockClipboardText};
          }
          return null;
        });
  });

  group('HomeScreen', () {
    testWidgets(
      'renders header, hero URL card, quick actions, and recent downloads',
      (tester) async {
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(home: Scaffold(body: HomeScreen())),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));

        expect(find.text(AppConstants.appName), findsOneWidget);
        expect(find.byType(UrlInputCard), findsOneWidget);
        expect(find.byType(QuickActionsRow), findsOneWidget);
        expect(find.byType(RecentDownloadsSection), findsOneWidget);

        final scrollViews = tester.widgetList<SingleChildScrollView>(
          find.byType(SingleChildScrollView),
        );
        // Horizontal insets belong to foreground content, not the artwork.
        final outerScrollView = scrollViews.firstWhere(
          (view) => view.scrollDirection == Axis.vertical,
        );
        expect(outerScrollView.padding, const EdgeInsets.only(bottom: 20));
      },
    );

    testWidgets('auto-pastes valid YouTube URL from clipboard on app launch', (
      tester,
    ) async {
      const youtubeUrl = 'https://www.youtube.com/watch?v=dQw4w9WgXcQ';
      mockClipboardText = youtubeUrl;

      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: HomeScreen())),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(container.read(urlInputProvider), youtubeUrl);
      expect(find.text(youtubeUrl), findsOneWidget);
    });

    testWidgets(
      'auto-pastes valid Instagram reel URL from clipboard on app launch',
      (tester) async {
        const instaUrl = 'https://www.instagram.com/reel/Cxyz123/';
        mockClipboardText = instaUrl;

        final container = ProviderContainer();
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: Scaffold(body: HomeScreen())),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));

        expect(container.read(urlInputProvider), instaUrl);
        expect(find.text(instaUrl), findsOneWidget);
      },
    );

    testWidgets(
      'does NOT auto-paste unsupported or non-media text from clipboard on launch',
      (tester) async {
        mockClipboardText = 'https://google.com/search?q=flutter';

        final container = ProviderContainer();
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: Scaffold(body: HomeScreen())),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));

        expect(container.read(urlInputProvider), '');
      },
    );

    testWidgets(
      'new valid clipboard link replaces previous input but unchanged clipboard preserves edits',
      (tester) async {
        mockClipboardText = 'https://www.youtube.com/watch?v=dQw4w9WgXcQ';
        final container = ProviderContainer();
        addTearDown(container.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: Scaffold(body: HomeScreen())),
          ),
        );
        await tester.pumpAndSettle();
        mockClipboardText = 'https://www.instagram.com/reel/NEW123/';
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(container.read(urlInputProvider), mockClipboardText);
        expect(find.text(mockClipboardText!), findsOneWidget);
        container.read(urlInputProvider.notifier).state =
            'editing another link';
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(container.read(urlInputProvider), 'editing another link');
        mockClipboardText = 'https://www.youtube.com/watch?v=aqz-KE-bpKQ';
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(container.read(urlInputProvider), 'editing another link');
        // Clearing the draft makes the newly copied link eligible again.
        container.read(urlInputProvider.notifier).state = '';
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(container.read(urlInputProvider), mockClipboardText);
        container.read(urlInputProvider.notifier).state =
            'editing another link';
        mockClipboardText = 'not a supported video link';
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(container.read(urlInputProvider), 'editing another link');
      },
    );

    testWidgets(
      'auto-pastes valid media URL when app lifecycle state resumes',
      (tester) async {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: Scaffold(body: HomeScreen())),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));

        expect(container.read(urlInputProvider), '');

        // Copy Facebook video URL to clipboard and simulate app resume
        const fbUrl = 'https://www.facebook.com/watch/?v=987654321';
        mockClipboardText = fbUrl;

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));

        expect(container.read(urlInputProvider), fbUrl);
      },
    );

    testWidgets(
      'hero headline expands without overlapping UrlInputCard on narrow screen at 1.6x text scale',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.light(),
              builder:
                  (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: const TextScaler.linear(1.6)),
                    child: child!,
                  ),
              home: const HomeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final headlineRect = tester.getRect(
          find.textContaining('Download videos'),
        );
        final inputRect = tester.getRect(find.byType(UrlInputCard));
        expect(headlineRect.bottom, lessThanOrEqualTo(inputRect.top));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'info dialog inherits AppTheme.dialogTheme, is scrollable, and uses surface scaffold background',
      (tester) async {
        final theme = AppTheme.light();
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(theme: theme, home: const HomeScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
        expect(scaffold.backgroundColor, theme.colorScheme.surface);

        await tester.tap(find.byTooltip('About MediaGrab'));
        await tester.pumpAndSettle();

        final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
        expect(dialog.scrollable, isTrue);
        expect(dialog.backgroundColor, isNull);
        expect(dialog.shape, isNull);
        expect(dialog.actionsAlignment, MainAxisAlignment.end);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'unfocuses URL input before navigating to /batch-download',
      (tester) async {
        final router = GoRouter(
          initialLocation: '/home',
          routes: [
            GoRoute(path: '/home', builder: (_, _) => const HomeScreen()),
            GoRoute(
              path: '/batch-download',
              builder: (_, _) => const Scaffold(body: Text('Batch Screen')),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          ProviderScope(child: MaterialApp.router(routerConfig: router)),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byType(TextField));
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.hasFocus, isTrue);

        await tester.ensureVisible(find.text('Batch Download'));
        await tester.tap(find.text('Batch Download'));
        await tester.pumpAndSettle();

        expect(find.text('Batch Screen'), findsOneWidget);
        router.pop();
        await tester.pumpAndSettle();

        final editable = tester.state<EditableTextState>(
          find.byType(EditableText),
        );
        expect(editable.widget.focusNode.hasFocus, isFalse);
      },
    );
  });
}
