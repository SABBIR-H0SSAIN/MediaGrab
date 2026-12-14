import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediagrab/core/utils/file_utils.dart';
import 'package:mediagrab/core/utils/url_parser.dart';
import 'package:mediagrab/features/downloads/data/services/download_registry.dart';
import 'package:mediagrab/features/downloads/domain/entities/download_task.dart';
import 'package:mediagrab/features/downloads/domain/enums/download_status.dart';
import 'package:mediagrab/features/extractor/domain/entities/media_info.dart';
import 'package:mediagrab/features/extractor/domain/entities/stream_info.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('mediagrab_registry_test_');
  });

  tearDown(() async {
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('DownloadRecord', () {
    test('creates DownloadRecord from DownloadTask correctly', () {
      final task = DownloadTask(
        id: 'task_1',
        mediaInfo: const MediaInfo(
          id: 'vid_1',
          title: 'Test Video',
          thumbnailUrl: 'https://example.com/thumb.jpg',
          platform: PlatformType.youtube,
          uploader: 'Test Channel',
          duration: Duration(minutes: 5),
        ),
        selectedStream: const StreamInfo(
          url: 'https://example.com/stream.mp4',
          qualityLabel: '1080p',
          codec: 'avc1',
          container: 'mp4',
          sizeInBytes: 15000000,
          isAudioOnly: false,
          isVideoOnly: false,
          videoWidth: 1920,
          videoHeight: 1080,
        ),
        filePath: '/tmp/test_video.mp4',
        status: DownloadStatus.completed,
        progress: 1.0,
        downloadedBytes: 15000000,
        totalBytes: 15000000,
        createdAt: DateTime(2026, 1, 1),
        completedAt: DateTime(2026, 1, 1, 0, 5),
      );

      final record = DownloadRecord.fromTask(task);

      expect(record.id, 'task_1');
      expect(record.title, 'Test Video');
      expect(record.platform, PlatformType.youtube);
      expect(record.fileSize, 15000000);
      expect(record.filePath, '/tmp/test_video.mp4');
      expect(record.fileFormat, 'mp4');
      expect(record.mediaType, FileType.video);
      expect(record.qualityLabel, '1080p');

      final taskRestored = record.toTask();
      expect(taskRestored.id, 'task_1');
      expect(taskRestored.status, DownloadStatus.completed);
      expect(taskRestored.progress, 1.0);
      expect(taskRestored.filePath, '/tmp/test_video.mp4');
    });

    test('serializes to and from JSON', () {
      final record = DownloadRecord(
        id: 'rec_1',
        originalUrl: 'https://example.com/video',
        platform: PlatformType.facebook,
        title: 'FB Video',
        mediaType: FileType.video,
        fileFormat: 'mp4',
        fileSize: 5000000,
        filePath: '/tmp/fb.mp4',
        completedAt: DateTime(2026, 2, 1),
      );

      final json = record.toJson();
      final fromJson = DownloadRecord.fromJson(json);

      expect(fromJson.id, 'rec_1');
      expect(fromJson.platform, PlatformType.facebook);
      expect(fromJson.title, 'FB Video');
      expect(fromJson.fileSize, 5000000);
      expect(fromJson.sourceUrl, isNull);
    });

    test(
      'persists explicit sourceUrl, derives YouTube URL, and stays backward-compatible',
      () {
        final explicitTask = DownloadTask(
          id: 'task_fb',
          mediaInfo: const MediaInfo(
            id: 'fb_999',
            title: 'FB Reel',
            thumbnailUrl: '',
            platform: PlatformType.facebook,
            uploader: 'Creator',
            duration: Duration(seconds: 30),
            sourceUrl: 'https://www.facebook.com/reel/123456789',
          ),
          selectedStream: const StreamInfo(
            url: 'https://video.fbcdn.net/stream.mp4',
            qualityLabel: '720p',
            codec: 'avc1',
            container: 'mp4',
          ),
          filePath: '/tmp/fb_reel.mp4',
          status: DownloadStatus.completed,
          progress: 1.0,
          createdAt: DateTime(2026, 3, 1),
          completedAt: DateTime(2026, 3, 1),
        );

        final explicitRecord = DownloadRecord.fromTask(explicitTask);
        expect(explicitRecord.originalUrl, 'https://video.fbcdn.net/stream.mp4');
        expect(
          explicitRecord.sourceUrl,
          'https://www.facebook.com/reel/123456789',
        );

        final roundTripped = DownloadRecord.fromJson(explicitRecord.toJson());
        expect(
          roundTripped.sourceUrl,
          'https://www.facebook.com/reel/123456789',
        );
        expect(
          roundTripped.toTask().mediaInfo.sourceUrl,
          'https://www.facebook.com/reel/123456789',
        );

        final ytTask = DownloadTask(
          id: 'task_yt',
          mediaInfo: const MediaInfo(
            id: 'dQw4w9WgXcQ',
            title: 'YT Video',
            thumbnailUrl: '',
            platform: PlatformType.youtube,
            uploader: 'Channel',
            duration: Duration(minutes: 3),
          ),
          selectedStream: const StreamInfo(
            url: 'https://rr1---sn.googlevideo.com/videoplayback?id=1',
            qualityLabel: '1080p',
            codec: 'avc1',
            container: 'mp4',
          ),
          filePath: '/tmp/yt.mp4',
          status: DownloadStatus.completed,
          progress: 1.0,
          createdAt: DateTime(2026, 3, 1),
          completedAt: DateTime(2026, 3, 1),
        );

        final ytRecord = DownloadRecord.fromTask(ytTask);
        expect(
          ytRecord.sourceUrl,
          'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        );
        expect(ytRecord.sourceUrl, isNot(contains('googlevideo.com')));

        // Legacy JSON without sourceUrl deserializes cleanly with null sourceUrl.
        final legacyRecord = DownloadRecord.fromJson({
          'id': 'legacy_1',
          'originalUrl': 'https://example.com/cdn.mp4',
          'platform': 'instagram',
          'title': 'Legacy Clip',
          'mediaType': 'video',
          'fileFormat': 'mp4',
          'fileSize': 1024,
          'filePath': '/tmp/legacy.mp4',
          'completedAt': '2026-01-01T00:00:00.000',
        });
        expect(legacyRecord.sourceUrl, isNull);
        expect(legacyRecord.originalUrl, 'https://example.com/cdn.mp4');
      },
    );
  });

  group('DownloadRegistry Persistence', () {
    test(
      'concurrent registration and deletion persist the latest registry',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final registry = DownloadRegistry(prefs: prefs);
        DownloadRecord record(String id) => DownloadRecord(
          id: id,
          originalUrl: 'https://example.com/$id',
          platform: PlatformType.youtube,
          title: id,
          mediaType: FileType.video,
          fileFormat: 'mp4',
          fileSize: 1,
          filePath: '${tempDir.path}/$id.mp4',
          completedAt: DateTime(2026),
        );
        await Future.wait([
          registry.register(record('first')),
          registry.register(record('second')),
        ]);
        await Future.wait([
          registry.remove('first'),
          registry.register(record('third')),
        ]);
        final restored = DownloadRegistry(prefs: prefs);
        final records = await restored.getCompletedRecords(
          verifyFileExists: false,
        );
        expect(records.map((r) => r.id).toSet(), {'second', 'third'});
      },
    );

    test('registers and retrieves completed records', () async {
      final prefs = await SharedPreferences.getInstance();
      final registry = DownloadRegistry(prefs: prefs);
      await registry.init();

      // Create dummy file
      final file = File('${tempDir.path}/media1.mp4');
      await file.writeAsString('test media content');

      final record = DownloadRecord(
        id: 'reg_test_1',
        originalUrl: 'https://youtube.com/watch?v=123',
        platform: PlatformType.youtube,
        title: 'Registry Video 1',
        mediaType: FileType.video,
        fileFormat: 'mp4',
        fileSize: await file.length(),
        filePath: file.path,
        completedAt: DateTime.now(),
      );

      await registry.register(record);

      final allRecords = await registry.getCompletedRecords(
        verifyFileExists: false,
      );
      expect(allRecords.length, 1);
      expect(allRecords.first.id, 'reg_test_1');
      expect(await registry.getCompletedCount(), 1);
      expect(await registry.getTotalStorageBytes(), await file.length());

      // Test with verifyFileExists: true
      final verifiedRecords = await registry.getCompletedRecords(
        verifyFileExists: true,
      );
      expect(verifiedRecords.length, 1);

      // Delete the file from filesystem
      await file.delete();

      // Should now filter out the missing file when verifyFileExists: true
      final missingFiltered = await registry.getCompletedRecords(
        verifyFileExists: true,
      );
      expect(missingFiltered, isEmpty);
    });

    test('removes records from registry and persists deletion', () async {
      final prefs = await SharedPreferences.getInstance();
      final registry = DownloadRegistry(prefs: prefs);
      await registry.init();

      final file = File('${tempDir.path}/to_remove.mp4');
      await file.writeAsString('temp');

      final record1 = DownloadRecord(
        id: 'to_remove',
        originalUrl: 'https://youtube.com',
        platform: PlatformType.youtube,
        title: 'To Remove',
        mediaType: FileType.video,
        fileFormat: 'mp4',
        fileSize: 1000,
        filePath: file.path,
        completedAt: DateTime.now(),
      );

      await registry.register(record1);
      expect((await registry.getCompletedRecords()).length, 1);

      await registry.remove('to_remove');
      expect((await registry.getCompletedRecords()), isEmpty);

      // Re-init new registry instance from same prefs
      final registry2 = DownloadRegistry(prefs: prefs);
      await registry2.init();
      expect((await registry2.getCompletedRecords()), isEmpty);
    });

    test(
      'corrupt primary JSON falls back to mediagrab_registry.json backup',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final primary = DownloadRegistry(prefs: prefs, backupDirectory: tempDir);
        await primary.init();
        await primary.register(
          DownloadRecord(
            id: 'backed_up',
            originalUrl: 'https://youtube.com/watch?v=backup',
            platform: PlatformType.youtube,
            title: 'Backed Up Video',
            mediaType: FileType.video,
            fileFormat: 'mp4',
            fileSize: 2048,
            filePath: '${tempDir.path}/backed_up.mp4',
            completedAt: DateTime(2026, 3, 1),
          ),
        );

        // Corrupt the primary SharedPreferences payload.
        await prefs.setString('mediagrab_download_registry_v1', '{not valid');

        final salvaged = DownloadRegistry(
          prefs: prefs,
          backupDirectory: tempDir,
        );
        final records = await salvaged.getCompletedRecords(
          verifyFileExists: false,
        );
        expect(records, hasLength(1));
        expect(records.single.id, 'backed_up');
        expect(salvaged.contains('backed_up'), isTrue);
      },
    );

    test(
      'single malformed record in primary JSON does not discard valid records',
      () async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'mediagrab_download_registry_v1',
          '[{"bad": 123}, {"id": "good_1", "originalUrl": "https://example.com/1", "platform": "youtube", "title": "Good", "mediaType": "video", "fileFormat": "mp4", "fileSize": 100, "filePath": "/tmp/good.mp4", "completedAt": "2026-03-01T00:00:00.000"}]',
        );

        final registry = DownloadRegistry(
          prefs: prefs,
          backupDirectory: tempDir,
        );
        final records = await registry.getCompletedRecords(
          verifyFileExists: false,
        );
        expect(records, hasLength(1));
        expect(records.single.id, 'good_1');
      },
    );
  });
}
