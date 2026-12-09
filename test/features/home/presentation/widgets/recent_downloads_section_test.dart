import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mediagrab/core/utils/url_parser.dart';
import 'package:mediagrab/features/downloads/domain/entities/download_task.dart';
import 'package:mediagrab/features/downloads/domain/enums/download_status.dart';
import 'package:mediagrab/features/downloads/presentation/providers/download_manager_provider.dart';
import 'package:mediagrab/features/extractor/domain/entities/media_info.dart';
import 'package:mediagrab/features/extractor/domain/entities/stream_info.dart';
import 'package:mediagrab/features/home/presentation/widgets/recent_downloads_section.dart';

void main() {
  DownloadTask createDummyTask({
    required String id,
    required String title,
    required String quality,
    DownloadStatus status = DownloadStatus.completed,
    double progress = 1.0,
    String? filePath,
  }) {
    return DownloadTask(
      id: id,
      mediaInfo: MediaInfo(
        id: id,
        title: title,
        platform: PlatformType.youtube,
        thumbnailUrl: '',
        duration: const Duration(minutes: 3),
        uploader: 'Test Channel',
      ),
      selectedStream: StreamInfo(
        url: 'https://example.com/stream.mp4',
        qualityLabel: quality,
        codec: 'h264',
        container: 'mp4',
      ),
      status: status,
      progress: progress,
      filePath: filePath,
      createdAt: DateTime.now(),
    );
  }

  group('RecentDownloadsSection', () {
    testWidgets('renders title, See all button, and empty state when no downloads', (
      tester,
    ) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: Scaffold(body: RecentDownloadsSection())),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.text('Recent Downloads'), findsOneWidget);
      expect(find.text('See all'), findsOneWidget);
      expect(find.text('No recent downloads'), findsOneWidget);
      expect(
        find.text('Your downloaded videos will appear here'),
        findsOneWidget,
      );
    });

    testWidgets('renders download cards when recent downloads exist', (
      tester,
    ) async {
      final task1 = createDummyTask(
        id: '1',
        title: 'Flutter 3 Tutorial',
        quality: '1080p',
        status: DownloadStatus.completed,
      );
      final task2 = createDummyTask(
        id: '2',
        title: 'Riverpod State Management',
        quality: '720p',
        status: DownloadStatus.downloading,
        progress: 0.45,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            recentDownloadsProvider.overrideWithValue([task1, task2]),
          ],
          child: const MaterialApp(
            home: Scaffold(body: RecentDownloadsSection()),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.text('Recent Downloads'), findsOneWidget);
      expect(find.text('Flutter 3 Tutorial'), findsOneWidget);
      expect(find.text('Riverpod State Management'), findsOneWidget);
      expect(find.text('1080p'), findsOneWidget);
      expect(find.text('720p'), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('45.0%'), findsOneWidget);
    });

    testWidgets('invokes onSeeAll callback when See all is tapped', (
      tester,
    ) async {
      bool seeAllTapped = false;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: RecentDownloadsSection(onSeeAll: () => seeAllTapped = true),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      await tester.tap(find.text('See all'));
      await tester.pump();
      expect(seeAllTapped, isTrue);
    });

    testWidgets('invokes onTapDownload callback when a download card is tapped', (
      tester,
    ) async {
      final task = createDummyTask(
        id: '1',
        title: 'Flutter 3 Tutorial',
        quality: '1080p',
      );
      DownloadTask? tappedTask;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            recentDownloadsProvider.overrideWithValue([task]),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: RecentDownloadsSection(
                onTapDownload: (t) => tappedTask = t,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      await tester.tap(find.text('Flutter 3 Tutorial'));
      await tester.pump();
      expect(tappedTask, equals(task));
    });

    testWidgets(
      'tapping an in-progress card routes to Active tab (/downloads?tab=active)',
      (tester) async {
        final activeTask = createDummyTask(
          id: 'active-1',
          title: 'Active Download Card',
          quality: '1080p',
          status: DownloadStatus.downloading,
          progress: 0.5,
        );
        String? navigatedTab;
        final router = GoRouter(
          initialLocation: '/',
          routes: [
            GoRoute(
              path: '/',
              builder:
                  (_, _) => const Scaffold(body: RecentDownloadsSection()),
            ),
            GoRoute(
              path: '/downloads',
              builder: (_, state) {
                navigatedTab = state.uri.queryParameters['tab'];
                return Scaffold(body: Text('Downloads tab: $navigatedTab'));
              },
            ),
          ],
        );

        final container = ProviderContainer(
          overrides: [
            recentDownloadsProvider.overrideWithValue([activeTask]),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Active Download Card'));
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();

        expect(navigatedTab, 'active');
        expect(container.read(downloadsSelectedTabProvider), 0);
      },
    );

    testWidgets(
      'scales horizontal list height at 1.6x text scale without overflow and keeps See all >= 48dp',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        try {
          final task = createDummyTask(
          id: 'scale-1',
          title: 'Very Long Video Title That Wraps Across Two Lines Easily',
          quality: '1080p',
          status: DownloadStatus.completed,
          filePath: '/tmp/video.mp4',
        );
        final pausedTask = createDummyTask(
          id: 'scale-2',
          title: 'Paused Video Title',
          quality: '720p',
          status: DownloadStatus.paused,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              recentDownloadsProvider.overrideWithValue([task, pausedTask]),
            ],
            child: MaterialApp(
              builder:
                  (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: const TextScaler.linear(1.6)),
                    child: child!,
                  ),
              home: const Scaffold(body: RecentDownloadsSection()),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final seeAllSize = tester.getSize(
          find.widgetWithText(TextButton, 'See all'),
        );
        expect(seeAllSize.height, greaterThanOrEqualTo(48));
        expect(seeAllSize.width, greaterThanOrEqualTo(48));

        // Playable completed card shows play icon overlay and Semantics hint.
        expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is Semantics &&
                w.properties.button == true &&
                w.properties.hint == 'Tap to play',
          ),
          findsOneWidget,
        );
        final semantics = tester.getSemantics(
          find.descendant(
            of: find.byType(Card).first,
            matching: find.byType(MergeSemantics),
          ),
        );
        expect(semantics.hint, contains('Tap to play'));
          expect(
            semantics.label,
            contains(
              'Very Long Video Title That Wraps Across Two Lines Easily',
            ),
          );
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets('uses semantic colorScheme tokens for Completed and Paused status', (
      tester,
    ) async {
      final completed = createDummyTask(
        id: 'c1',
        title: 'Completed Item',
        quality: '1080p',
        status: DownloadStatus.completed,
      );
      final paused = createDummyTask(
        id: 'p1',
        title: 'Paused Item',
        quality: '720p',
        status: DownloadStatus.paused,
      );
      final scheme = ColorScheme.fromSeed(seedColor: Colors.teal);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            recentDownloadsProvider.overrideWithValue([completed, paused]),
          ],
          child: MaterialApp(
            theme: ThemeData(colorScheme: scheme, useMaterial3: true),
            home: const Scaffold(body: RecentDownloadsSection()),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      final completedText = tester.widget<Text>(find.text('Completed'));
      final pausedText = tester.widget<Text>(find.text('Paused'));
      expect(completedText.style?.color, scheme.primary);
      expect(pausedText.style?.color, scheme.tertiary);
    });
  });
}
