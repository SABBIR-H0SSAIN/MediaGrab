import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediagrab/features/player/data/playback_backend.dart';
import 'package:mediagrab/features/player/domain/playback_preferences.dart';
import 'package:mediagrab/features/player/domain/playback_state.dart';
import 'package:mediagrab/features/player/presentation/providers/playback_provider.dart';
import 'package:mediagrab/features/player/presentation/screens/video_player_screen.dart';
import 'package:mediagrab/features/player/presentation/widgets/mini_player.dart';
import 'package:mediagrab/features/player/presentation/widgets/playback_settings_section.dart';
import 'package:mediagrab/features/player/presentation/widgets/playback_surface.dart';
import 'package:mediagrab/features/settings/domain/haptic_preferences.dart';
import 'package:mediagrab/features/settings/presentation/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart'
    hide VideoAudioTrack, VideoTrack;
import '../screens/video_player_screen_test.dart'
    show FakeVideoPlayerController, FakeVideoPlayerPlatform;

class _PipDeniedBackend extends VideoPlayerPlaybackBackend {
  _PipDeniedBackend(VideoPlayerController controller)
    : super(controller: controller);

  @override
  Stream<PlaybackState> get states => super.states.map(
    (s) => PlaybackState(
      items: s.items,
      index: s.index,
      generation: s.generation,
      initialized: s.initialized,
      playing: s.playing,
      loading: s.loading,
      position: s.position,
      duration: s.duration,
      speed: s.speed,
      volume: s.volume,
      loop: s.loop,
      audioOnly: s.audioOnly,
      pip: s.pip,
      pipSupported: true,
      textureId: s.textureId,
      rotation: s.rotation,
      width: s.width,
      height: s.height,
      timerRemaining: s.timerRemaining,
      error: s.error,
      fullPlayer: s.fullPlayer,
      restoreRequested: s.restoreRequested,
    ),
  );

  @override
  Future<void> command(
    String name, [
    Map<String, Object?> arguments = const {},
  ]) async {
    if (name == 'pip') {
      throw PlatformException(code: 'PIP_DENIED', message: 'Disabled');
    }
    return super.command(name, arguments);
  }
}

class _DelayedSeekVideoPlayerController extends FakeVideoPlayerController {
  _DelayedSeekVideoPlayerController({super.initialValue});

  final List<Duration> requestedSeeks = <Duration>[];
  Completer<void>? seekGate;

  @override
  Future<void> seekTo(Duration moment) async {
    requestedSeeks.add(moment);
    final gate = seekGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    value = value.copyWith(position: moment);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    VideoPlayerPlatform.instance = FakeVideoPlayerPlatform();
  });

  group('Player UX audit fixes', () {
    testWidgets(
      'custom sleep timer dialog validates inline, disables Start, and submits via done',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        final controller = FakeVideoPlayerController();
        addTearDown(controller.dispose);
        final backend = VideoPlayerPlaybackBackend(controller: controller);
        final container = ProviderContainer(
          overrides: [
            playbackBackendProvider.overrideWithValue(backend),
            sharedPreferencesProvider.overrideWithValue(prefs),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: VideoPlayerScreen(
                filePath: '/local.mp4',
                title: 'Sleep Timer Test',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Playback settings'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sleep timer'));
        await tester.pumpAndSettle();
        final sheetScrollable = find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.text('Custom duration'),
          100,
          scrollable: sheetScrollable,
        );
        await tester.tap(find.text('Custom duration'));
        await tester.pumpAndSettle();

        expect(find.text('Custom sleep timer'), findsOneWidget);
        final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
        expect(
          dialog.insetPadding,
          const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        );
        expect(dialog.titlePadding, const EdgeInsets.fromLTRB(20, 20, 20, 8));
        expect(
          dialog.contentPadding,
          const EdgeInsets.fromLTRB(20, 8, 20, 16),
        );
        expect(dialog.content, isA<SizedBox>());
        expect((dialog.content! as SizedBox).width, double.maxFinite);
        TextButton startButton() =>
            tester.widget<TextButton>(find.widgetWithText(TextButton, 'Start'));

        // Initially valid (30)
        expect(startButton().onPressed, isNotNull);

        // Empty input disables Start and shows inline error
        await tester.enterText(find.byType(TextField), '');
        await tester.pump();
        expect(startButton().onPressed, isNull);
        expect(
          find.text('Enter a duration between 1 and 1440 minutes'),
          findsOneWidget,
        );

        // 0 disables Start and shows range error
        await tester.enterText(find.byType(TextField), '0');
        await tester.pump();
        expect(startButton().onPressed, isNull);
        expect(find.text('Must be between 1 and 1440 minutes'), findsOneWidget);

        // > 1440 disables Start and shows range error
        await tester.enterText(find.byType(TextField), '1441');
        await tester.pump();
        expect(startButton().onPressed, isNull);
        expect(find.text('Must be between 1 and 1440 minutes'), findsOneWidget);

        // Valid input enables Start and submits with TextInputAction.done
        await tester.enterText(find.byType(TextField), '15');
        await tester.pump();
        expect(startButton().onPressed, isNotNull);
        expect(find.text('Must be between 1 and 1440 minutes'), findsNothing);

        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.text('Custom sleep timer'), findsNothing);
        expect(
          container.read(settingsProvider).playback.lastTimerMinutes,
          15,
        );
        expect(tester.takeException(), isNull);
        await container.read(playbackProvider.notifier).close();
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'error state labels audio files and scrolls without overflow in landscape at 2x text',
      (tester) async {
        tester.view.physicalSize = const Size(568, 320);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final controller = FakeVideoPlayerController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            builder:
                (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: const TextScaler.linear(2.0)),
                  child: child!,
                ),
            home: VideoPlayerScreen(
              filePath: '/local/track.mp3',
              title: 'Broken Audio',
              controller: controller,
            ),
          ),
        );
        await tester.pumpAndSettle();

        controller.value = VideoPlayerValue.erroneous(
          List.filled(
            20,
            'Detailed playback decoder failure message',
          ).join(' '),
        );
        await tester.pump();

        expect(find.text('Failed to play audio'), findsOneWidget);
        expect(find.text('Failed to play video'), findsNothing);
        expect(find.byType(SingleChildScrollView), findsOneWidget);
        final errorText = tester.widget<Text>(
          find.textContaining('Detailed playback decoder failure'),
        );
        expect(errorText.maxLines, 4);
        expect(errorText.overflow, TextOverflow.ellipsis);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'mid-playback buffering shows loading indicator while keeping controls interactive',
      (tester) async {
        final controller = FakeVideoPlayerController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: VideoPlayerScreen(
              filePath: '/local.mp4',
              title: 'Buffering Test',
              controller: controller,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(CircularProgressIndicator), findsNothing);

        controller.value = controller.value.copyWith(isBuffering: true);
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        // Play button remains tappable underneath the IgnorePointer indicator
        await tester.tap(
          find.byKey(const Key('video_player_play_pause_button')),
        );
        await tester.pump();
        expect(controller.value.isPlaying, isTrue);

        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('top-bar PiP button shows SnackBar feedback when denied', (
      tester,
    ) async {
      final prefs = await SharedPreferences.getInstance();
      final controller = FakeVideoPlayerController();
      addTearDown(controller.dispose);
      final backend = _PipDeniedBackend(controller);
      final container = ProviderContainer(
        overrides: [
          playbackBackendProvider.overrideWithValue(backend),
          sharedPreferencesProvider.overrideWithValue(prefs),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: VideoPlayerScreen(
              filePath: '/local.mp4',
              title: 'PiP Feedback Test',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Picture-in-picture'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Picture-in-picture is unavailable or disabled in Android settings.',
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'hidden controls exclude semantics and focus; tooltips, scrim gradient, and scrub halo are applied',
      (tester) async {
        final controller = FakeVideoPlayerController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: VideoPlayerScreen(
              filePath: '/local.mp4',
              title: 'A11y & Polish Test',
              controller: controller,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Accessibility tooltips (#8.6)
        expect(find.byTooltip('Minimize player'), findsOneWidget);
        expect(find.byTooltip('Mute'), findsOneWidget);
        expect(find.byTooltip('Playback speed'), findsOneWidget);

        // Mute toggles tooltip dynamically to Unmute
        await tester.tap(find.byTooltip('Mute'));
        await tester.pump();
        expect(find.byTooltip('Unmute'), findsOneWidget);

        // Replay tooltip when finished
        controller.value = controller.value.copyWith(
          position: controller.value.duration,
          isPlaying: false,
        );
        await tester.pump();
        expect(find.byTooltip('Replay'), findsOneWidget);

        // Scrim gradient (#8.12)
        final scrimBox = tester.widget<DecoratedBox>(
          find.descendant(
            of: find.byKey(const Key('player_controls_opacity')),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is DecoratedBox &&
                  w.decoration is BoxDecoration &&
                  (w.decoration as BoxDecoration).gradient is LinearGradient,
            ),
          ),
        );
        expect(
          (scrimBox.decoration as BoxDecoration).gradient,
          isA<LinearGradient>(),
        );

        // Scrub halo (#8.13)
        final sliderTheme = tester.widget<SliderTheme>(
          find.ancestor(
            of: find.byKey(const Key('video_player_scrub_slider')),
            matching: find.byType(SliderTheme),
          ),
        );
        expect(
          sliderTheme.data.overlayColor,
          playbackRed.withValues(alpha: 0.2),
        );

        // Toggle controls off and verify ExcludeSemantics + FocusScope (#8.5)
        await tester.tapAt(const Offset(50, 200));
        await tester.pumpAndSettle();

        final excludeSemantics = tester.widget<ExcludeSemantics>(
          find.ancestor(
            of: find.byKey(const Key('player_controls_opacity')),
            matching: find.byType(ExcludeSemantics),
          ).first,
        );
        expect(excludeSemantics.excluding, isTrue);

        final focusScope = tester.widget<FocusScope>(
          find.ancestor(
            of: find.byKey(const Key('player_controls_opacity')),
            matching: find.byType(FocusScope),
          ).first,
        );
        expect(focusScope.canRequestFocus, isFalse);

        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'hardware keyboard shortcuts control play/pause, skip, mute, and fullscreen',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final orientations = <List<Object?>>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'SystemChrome.setPreferredOrientations') {
              orientations.add(List<Object?>.from(call.arguments as List));
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );

        final controller = FakeVideoPlayerController(
          initialValue: const VideoPlayerValue(
            duration: Duration(minutes: 5),
            position: Duration(seconds: 30),
            isInitialized: true,
            size: Size(1920, 1080),
          ),
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: VideoPlayerScreen(
              filePath: '/local.mp4',
              title: 'Shortcuts Test',
              controller: controller,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Space toggles play
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(controller.value.isPlaying, isTrue);

        // ArrowRight skips +10s
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(controller.value.position, const Duration(seconds: 40));

        // ArrowLeft skips -10s
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();
        expect(controller.value.position, const Duration(seconds: 30));

        // M toggles mute
        await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
        await tester.pump();
        expect(controller.value.volume, 0);

        await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
        await tester.pump();
        expect(controller.value.volume, 1);

        // F toggles fullscreen
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.pump();
        expect(orientations.last, [
          'DeviceOrientation.landscapeLeft',
          'DeviceOrientation.landscapeRight',
        ]);

        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'MiniPlayer has InkWell, expand semantics, hairline top border, and handles error at 2x text',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        final controller = FakeVideoPlayerController(
          initialValue: const VideoPlayerValue.erroneous('Failed'),
        );
        addTearDown(controller.dispose);
        final backend = VideoPlayerPlaybackBackend(controller: controller);
        final container = ProviderContainer(
          overrides: [
            playbackBackendProvider.overrideWithValue(backend),
            sharedPreferencesProvider.overrideWithValue(prefs),
          ],
        );
        addTearDown(container.dispose);

        await container.read(playbackProvider.notifier).open(
          PlaybackQueue([
            const PlaybackItem(
              id: 'a1',
              filePath: '/audio.mp3',
              title: 'Audio Track Title',
              isAudio: true,
            ),
          ]),
        );
        container.read(playbackProvider.notifier).minimize();

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              builder:
                  (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: const TextScaler.linear(2.0)),
                    child: child!,
                  ),
              home: const Scaffold(
                body: SizedBox.expand(),
                bottomNavigationBar: MiniPlayer(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('playback_mini_player')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('playback_mini_player')),
            matching: find.byType(InkWell),
          ),
          findsWidgets,
        );

        final material = tester.widget<Material>(
          find.byKey(const Key('playback_mini_player')),
        );
        expect(material.shape, isA<Border>());
        expect((material.shape! as Border).top.width, 0.5);

        final errorText = tester.widget<Text>(
          find.text('Playback unavailable'),
        );
        expect(errorText.maxLines, 1);
        expect(errorText.overflow, TextOverflow.ellipsis);

        final semantics = tester.widget<Semantics>(
          find
              .descendant(
                of: find.byKey(const Key('playback_mini_player')),
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is Semantics &&
                      w.properties.button == true &&
                      w.properties.label ==
                          'Expand player for Audio Track Title',
                ),
              )
              .first,
        );
        expect(semantics.properties.button, isTrue);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('PlaybackSurface scales audio placeholder icon proportionally', (
      tester,
    ) async {
      const audioState = PlaybackState(
        items: [
          PlaybackItem(
            id: 'a1',
            filePath: '/track.mp3',
            title: 'Track',
            isAudio: true,
          ),
        ],
        index: 0,
      );

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Column(
              children: [
                SizedBox(
                  key: Key('mini_surface'),
                  width: 96,
                  height: 64,
                  child: PlaybackSurface(state: audioState),
                ),
                SizedBox(
                  key: Key('full_surface'),
                  width: 390,
                  height: 400,
                  child: PlaybackSurface(state: audioState),
                ),
              ],
            ),
          ),
        ),
      );

      final miniIcon = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const Key('mini_surface')),
          matching: find.byIcon(Icons.music_note_rounded),
        ),
      );
      expect(miniIcon.size, closeTo(64 * 0.45, 0.01));

      final fullIcon = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const Key('full_surface')),
          matching: find.byIcon(Icons.music_note_rounded),
        ),
      );
      expect(fullIcon.size, 64.0);
    });

    testWidgets(
      'PlaybackSettingsSection shows Normal for 1.0x speed and disables Seek increment when double-tap seek is off',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: Scaffold(body: PlaybackSettingsSection()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Playback preferences'));
        await tester.pumpAndSettle();

        final sheetScrollable = find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(Scrollable),
            )
            .first;

        await tester.scrollUntilVisible(
          find.text('Default playback speed'),
          120,
          scrollable: sheetScrollable,
        );
        await tester.pumpAndSettle();
        final speedTile = tester.widget<ListTile>(
          find.widgetWithText(ListTile, 'Default playback speed'),
        );
        expect((speedTile.subtitle! as Text).data, 'Normal');

        await tester.scrollUntilVisible(
          find.text('Seek increment'),
          120,
          scrollable: sheetScrollable,
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<ListTile>(find.widgetWithText(ListTile, 'Seek increment'))
              .enabled,
          isTrue,
        );

        await container.read(settingsProvider.notifier).setPlayback(
          const PlaybackPreferences(defaultSpeed: 1.5, doubleTapSeek: false),
        );
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<ListTile>(find.widgetWithText(ListTile, 'Seek increment'))
              .enabled,
          isFalse,
        );

        await tester.scrollUntilVisible(
          find.text('Default playback speed'),
          -120,
          scrollable: sheetScrollable,
        );
        await tester.pumpAndSettle();
        final updatedSpeedTile = tester.widget<ListTile>(
          find.widgetWithText(ListTile, 'Default playback speed'),
        );
        expect((updatedSpeedTile.subtitle! as Text).data, '1.5x');
      },
    );

    testWidgets(
      'scrub bar has >=48dp hit zone, tolerates vertical drift, and never snaps back on release',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final controller = _DelayedSeekVideoPlayerController(
          initialValue: const VideoPlayerValue(
            duration: Duration(minutes: 2),
            position: Duration.zero,
            isInitialized: true,
            size: Size(1920, 1080),
          ),
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: VideoPlayerScreen(
              filePath: '/local.mp4',
              title: 'Scrub Bar UX Test',
              controller: controller,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final scrubFinder = find.byKey(const Key('video_player_scrub_slider'));
        expect(scrubFinder, findsOneWidget);

        // Generous >=48dp vertical touch target
        final scrubRect = tester.getRect(scrubFinder);
        expect(scrubRect.height, greaterThanOrEqualTo(48));

        // Semantics exposes slider metadata
        final semanticsWidget = tester.widget<Semantics>(
          find
              .ancestor(of: scrubFinder, matching: find.byType(Semantics))
              .first,
        );
        expect(semanticsWidget.properties.slider, isTrue);

        // Block seek completion to verify no snap-back immediately after release
        final gate = Completer<void>();
        controller.seekGate = gate;

        // Start near the left edge of the scrub bar, hold briefly, then drag
        // right while drifting significantly vertically upward and downward.
        final start = Offset(scrubRect.left + 20, scrubRect.center.dy);
        final gesture = await tester.startGesture(start);
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byKey(const Key('seek_preview_timestamp')), findsOneWidget);

        // Drift upward by 70dp while moving right to ~50% of the bar
        await gesture.moveTo(
          Offset(scrubRect.left + scrubRect.width * 0.5, scrubRect.center.dy - 70),
        );
        await tester.pump();
        expect(find.byKey(const Key('seek_preview_timestamp')), findsOneWidget);

        // Continue dragging right to ~75% while drifting downward
        await gesture.moveTo(
          Offset(scrubRect.left + scrubRect.width * 0.75, scrubRect.center.dy + 40),
        );
        await tester.pump();

        // Release finger; seek has NOT completed in backend yet (position is still 0)
        await gesture.up();
        await tester.pump();

        expect(controller.value.position, Duration.zero);
        expect(controller.requestedSeeks, isNotEmpty);

        // Displayed timestamp stays pinned to the optimistic ~75% target (never snaps back to 00:00)
        final timestampText =
            tester.widget<Text>(find.byKey(const Key('video_player_timestamp'))).data!;
        expect(timestampText, isNot(startsWith('00:00')));
        expect(timestampText, endsWith('/ 02:00'));
        final parts = timestampText.split(' / ').first.split(':');
        final displayedSeconds = int.parse(parts[0]) * 60 + int.parse(parts[1]);
        expect(displayedSeconds, inInclusiveRange(75, 105));

        // Complete the delayed backend seek; manager drains coalesced final seek (~75%)
        gate.complete();
        await tester.pump();
        final target = controller.requestedSeeks.last;
        expect(target.inSeconds, inInclusiveRange(75, 105));
        expect(controller.value.position, target);

        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'swipe-down minimize triggers mediumImpact haptic when enabled and respects haptic preferences',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final haptics = <Object?>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'HapticFeedback.vibrate') {
              haptics.add(call.arguments);
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );

        Future<void> runSwipeTest(HapticPreferences prefsValue) async {
          haptics.clear();
          final prefs = await SharedPreferences.getInstance();
          final controller = FakeVideoPlayerController();
          addTearDown(controller.dispose);
          final backend = VideoPlayerPlaybackBackend(controller: controller);
          final container = ProviderContainer(
            overrides: [
              playbackBackendProvider.overrideWithValue(backend),
              sharedPreferencesProvider.overrideWithValue(prefs),
            ],
          );
          addTearDown(container.dispose);

          await container.read(settingsProvider.notifier).setHaptics(prefsValue);

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: const MaterialApp(
                home: VideoPlayerScreen(
                  filePath: '/local.mp4',
                  title: 'Swipe Haptic Test',
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Drag straight down in the center lane past the 16% height threshold (~135dp)
          final gesture = await tester.startGesture(const Offset(195, 220));
          await gesture.moveBy(const Offset(0, 40));
          await tester.pump();
          await gesture.moveBy(const Offset(0, 140));
          await tester.pump();
          await gesture.up();
          await tester.pumpAndSettle();

          await container.read(playbackProvider.notifier).close();
          await tester.pumpWidget(const SizedBox());
        }

        // 1. Default enabled -> emits mediumImpact once
        await runSwipeTest(const HapticPreferences());
        expect(haptics, ['HapticFeedbackType.mediumImpact']);

        // 2. playerMinimize disabled -> emits 0 haptics
        await runSwipeTest(const HapticPreferences(playerMinimize: false));
        expect(haptics, isEmpty);

        // 3. Master enabled == false -> emits 0 haptics
        await runSwipeTest(const HapticPreferences(enabled: false));
        expect(haptics, isEmpty);
      },
    );
  });
}
