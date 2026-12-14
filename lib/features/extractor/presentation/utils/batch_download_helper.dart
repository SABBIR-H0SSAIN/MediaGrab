import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../core/utils/file_utils.dart';
import '../../../downloads/domain/entities/download_task.dart';
import '../../../downloads/presentation/providers/download_manager_provider.dart';
import '../../../settings/presentation/providers/settings_provider.dart';
import '../../domain/entities/media_info.dart';
import '../../domain/entities/prepared_download.dart';
import '../../domain/entities/stream_info.dart';
import '../providers/extractor_provider.dart';
import 'video_quality_options.dart';

class _ResolvedBatchItem {
  final String videoUrl;
  final MediaInfo? media;
  final StreamInfo? selected;
  final StreamInfo? companion;
  final String? targetPath;
  final Object? error;
  final StackTrace? stackTrace;

  const _ResolvedBatchItem.success({
    required this.videoUrl,
    required this.media,
    required this.selected,
    required this.companion,
    required this.targetPath,
  }) : error = null,
       stackTrace = null;

  const _ResolvedBatchItem.failure({
    required this.videoUrl,
    required this.error,
    required this.stackTrace,
  }) : media = null,
       selected = null,
       companion = null,
       targetPath = null;
}

StreamInfo? _selectCompanionAudio(
  StreamInfo selected,
  List<StreamInfo> audio,
) {
  if (!selected.isVideoOnly || audio.isEmpty) return null;
  final container = selected.container.toLowerCase();
  final isMp4 = container.contains('mp4') || container.contains('m4v');
  final isWebm = container.contains('webm');

  if (isMp4) {
    for (final track in audio) {
      final codec = track.codec.toLowerCase();
      final trackContainer = track.container.toLowerCase();
      if (codec.contains('mp4a') ||
          codec.contains('aac') ||
          trackContainer.contains('m4a') ||
          trackContainer.contains('mp4')) {
        return track;
      }
    }
  } else if (isWebm) {
    for (final track in audio) {
      final codec = track.codec.toLowerCase();
      final trackContainer = track.container.toLowerCase();
      if (codec.contains('opus') || trackContainer.contains('webm')) {
        return track;
      }
    }
  }
  return audio.first;
}

/// Centralized helper to resolve download directories and actual media streams,
/// sanitize filenames, and enqueue a batch of [MediaInfo] items into [downloadManagerProvider].
Future<List<DownloadTask>> enqueueBatchMediaDownloads({
  required WidgetRef ref,
  List<MediaInfo> videos = const [],
  List<PreparedDownload> prepared = const [],
  void Function(String sourceUrl, Object error)? onItemError,
  void Function(String sourceUrl, DownloadTask task)? onItemQueued,
  String? targetDirectory,
  String? preferredQuality,
}) async {
  final total = videos.length + prepared.length;
  if (total == 0) return const [];

  final settings = ref.read(settingsProvider);
  final factory = ref.read(extractorFactoryProvider);
  final downloadManager = ref.read(downloadManagerProvider.notifier);
  final qualityPreference =
      (preferredQuality != null && preferredQuality.trim().isNotEmpty)
          ? preferredQuality.trim()
          : settings.defaultVideoQuality;
  String baseDir = targetDirectory ?? '';
  if (baseDir.isEmpty) {
    baseDir = settings.downloadDirectory.trim();
  }
  if (baseDir.isEmpty) {
    try {
      final dir = await getApplicationDocumentsDirectory();
      baseDir = dir.path;
    } catch (_) {
      try {
        final extDir = await getExternalStorageDirectory();
        baseDir = extDir?.path ?? Directory.systemTemp.path;
      } catch (_) {
        baseDir = Directory.systemTemp.path;
      }
    }
  }

  final resolved = List<_ResolvedBatchItem?>.filled(total, null);
  var nextIndex = 0;
  const maxConcurrency = 3;
  final workerCount = total < maxConcurrency ? total : maxConcurrency;

  Future<void> worker() async {
    while (true) {
      final index = nextIndex++;
      if (index >= total) return;

      final reviewed =
          index >= videos.length ? prepared[index - videos.length] : null;
      final video = reviewed?.media ?? videos[index];
      final videoUrl =
          reviewed != null
              ? reviewed.sourceUrl
              : (video.sourceUrl?.isNotEmpty == true
                  ? video.sourceUrl!
                  : video.id.startsWith('http')
                  ? video.id
                  : 'https://www.youtube.com/watch?v=${video.id}');
      try {
        final extractor = factory.getExtractorOrThrow(videoUrl);
        final rawMedia =
            reviewed?.media ??
            (video.id.startsWith('http')
                ? await extractor.extractInfo(videoUrl)
                : video);
        final media =
            rawMedia.sourceUrl?.isNotEmpty == true
                ? rawMedia
                : rawMedia.copyWith(sourceUrl: videoUrl);
        final streams =
            reviewed != null
                ? [
                  reviewed.stream,
                  if (reviewed.audioStream != null) reviewed.audioStream!,
                ]
                : await extractor.getStreams(videoUrl);
        final wantsAudio = qualityPreference.toLowerCase().contains('audio');
        final candidates =
            streams
                .where(
                  (s) =>
                      s.isAudioOnly ==
                      (reviewed?.stream.isAudioOnly ?? wantsAudio),
                )
                .toList();
        if (candidates.isEmpty) {
          throw StateError('No downloadable streams found for "${media.title}"');
        }
        candidates.sort(
          (a, b) =>
              wantsAudio
                  ? (b.bitrate ?? 0).compareTo(a.bitrate ?? 0)
                  : (videoResolution(b) ?? 0).compareTo(videoResolution(a) ?? 0),
        );
        var selected = reviewed?.stream ?? candidates.first;
        final preferredHeight = int.tryParse(
          qualityPreference.replaceAll(RegExp(r'[^0-9]'), ''),
        );
        if (reviewed == null && !wantsAudio && preferredHeight != null) {
          selected = candidates.firstWhere(
            (s) => videoResolution(s) == preferredHeight,
            orElse: () => candidates.first,
          );
        }
        final audio =
            streams.where((s) => s.isAudioOnly).toList()
              ..sort((a, b) => (b.bitrate ?? 0).compareTo(a.bitrate ?? 0));
        final StreamInfo? companion =
            reviewed?.audioStream ?? _selectCompanionAudio(selected, audio);
        if (selected.isVideoOnly && companion == null) {
          throw StateError('No companion audio available for "${media.title}"');
        }
        final container = selected.container.replaceAll('.', '').trim();
        final ext =
            selected.isAudioOnly
                ? resolveAudioOutputExtension(
                  container,
                  preferredAudioFormat: settings.defaultAudioFormat,
                )
                : (container.isEmpty ? 'mp4' : container);
        final name = sanitizeFilename('${media.title} [${media.id}]');
        resolved[index] = _ResolvedBatchItem.success(
          videoUrl: videoUrl,
          media: media,
          selected: selected,
          companion: companion,
          targetPath: '$baseDir/$name.$ext',
        );
      } catch (error, stackTrace) {
        resolved[index] = _ResolvedBatchItem.failure(
          videoUrl: videoUrl,
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
  }

  await Future.wait(List.generate(workerCount, (_) => worker()));

  final tasks = <DownloadTask>[];
  for (var index = 0; index < total; index++) {
    final item = resolved[index]!;
    if (item.error != null) {
      onItemError?.call(item.videoUrl, item.error!);
      if (onItemError == null && total == 1) {
        Error.throwWithStackTrace(item.error!, item.stackTrace!);
      }
      continue;
    }

    try {
      final task = await downloadManager.startDownload(
        item.media!,
        item.selected!,
        item.targetPath!,
        audioStream: item.companion,
      );
      tasks.add(task);
      onItemQueued?.call(item.videoUrl, task);
    } on CellularDownloadBlockedException catch (error) {
      onItemError?.call(item.videoUrl, error);
      if (onItemError == null) break;
    } catch (error) {
      onItemError?.call(item.videoUrl, error);
      if (onItemError == null && total == 1) rethrow;
    }
  }

  return tasks;
}
