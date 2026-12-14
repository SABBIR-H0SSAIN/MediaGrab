import '../../../../core/utils/media_error_message.dart';
import '../../../../shared/widgets/media_feedback_content.dart';
import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shimmer/shimmer.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/utils/file_utils.dart';
import '../../../downloads/presentation/providers/download_manager_provider.dart';
import '../../../settings/presentation/providers/settings_provider.dart';
import '../../domain/entities/media_info.dart';
import '../../domain/entities/playlist_info.dart';
import '../../domain/entities/stream_info.dart';
import '../providers/extractor_provider.dart';
import '../utils/batch_download_helper.dart';
import '../utils/video_quality_options.dart';
import '../widgets/playlist_selector_sheet.dart';
import '../widgets/quality_selector_sheet.dart';
import '../widgets/video_preview_card.dart';

/// Screen displaying extracted media information and download options for a given URL.
class MediaInfoScreen extends ConsumerStatefulWidget {
  final String url;

  const MediaInfoScreen({super.key, required this.url});

  @override
  ConsumerState<MediaInfoScreen> createState() => _MediaInfoScreenState();
}

class _MediaInfoScreenState extends ConsumerState<MediaInfoScreen> {
  static final _singleVideoPattern = RegExp(
    r'([?&]v=|youtu\.be/|/shorts/|/live/|/embed/|/v/)',
    caseSensitive: false,
  );
  static final _playlistPattern = RegExp(
    r'([?&]list=|/playlist\b)',
    caseSensitive: false,
  );

  bool _isDescriptionExpanded = false;
  bool _isEnqueueingPlaylist = false;
  final Set<String> _selectedPlaylistVideoIds = <String>{};
  final Set<String> _knownPlaylistVideoIds = <String>{};

  bool _hasSingleVideoId(String url) => _singleVideoPattern.hasMatch(url);
  bool _isPlaylistUrl(String url) => _playlistPattern.hasMatch(url);
  bool _isPurePlaylistUrl(String url) =>
      _isPlaylistUrl(url) && !_hasSingleVideoId(url);

  void _prefetchIfSingleVideo(String url) {
    if (!_isPurePlaylistUrl(url)) {
      // Prefetch streams concurrently with media info so quality options load instantly
      ref.read(streamsProvider(url));
    }
  }

  void _syncPlaylistSelections(PlaylistInfo playlist) {
    for (final video in playlist.videos) {
      if (_knownPlaylistVideoIds.add(video.id)) {
        _selectedPlaylistVideoIds.add(video.id);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _prefetchIfSingleVideo(widget.url);
  }

  @override
  void didUpdateWidget(covariant MediaInfoScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _isDescriptionExpanded = false;
      _selectedPlaylistVideoIds.clear();
      _knownPlaylistVideoIds.clear();
      _prefetchIfSingleVideo(widget.url);
    }
  }

  void _openQualitySheet(
    BuildContext context,
    WidgetRef ref,
    MediaInfo mediaInfo, {
    bool initialIsAudio = false,
    String? overrideUrl,
  }) {
    final targetUrl = overrideUrl ?? widget.url;
    QualitySelectorSheet.show(
      context,
      url: targetUrl,
      initialIsAudio: initialIsAudio,
      onDownloadWithAudio: (StreamInfo stream, StreamInfo? audioStream) async {
        final messenger = ScaffoldMessenger.of(context);
        final router = GoRouter.maybeOf(context);
        final errorColor = Theme.of(context).colorScheme.error;
        final settings = ref.read(settingsProvider);
        String baseDir = settings.downloadDirectory.trim();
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

        final cleanContainer = stream.container.replaceAll('.', '').trim();
        final ext =
            stream.isAudioOnly
                ? resolveAudioOutputExtension(
                  cleanContainer,
                  preferredAudioFormat: settings.defaultAudioFormat,
                )
                : (cleanContainer.isNotEmpty ? cleanContainer : 'mp4');
        final sanitizedTitle = sanitizeFilename(mediaInfo.title);
        final targetPath = '$baseDir/$sanitizedTitle.$ext';
        final mediaWithSource =
            mediaInfo.sourceUrl?.isNotEmpty == true
                ? mediaInfo
                : mediaInfo.copyWith(sourceUrl: targetUrl);

        try {
          await ref
              .read(downloadManagerProvider.notifier)
              .startDownload(
                mediaWithSource,
                stream,
                targetPath,
                audioStream: audioStream,
              );

          ref.read(settingsProvider).haptics.triggerDownloadAction();

          if (context.mounted) {
            ref.read(downloadsSelectedTabProvider.notifier).state = 0;
            router?.go('/downloads?tab=active');
            messenger.showSnackBar(
              SnackBar(
                content: MediaFeedbackContent(
                  message: 'Download started · ${stream.qualityLabel}',
                  title: mediaInfo.title,
                ),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        } on CellularDownloadBlockedException catch (e) {
          if (context.mounted) {
            messenger.showSnackBar(
              SnackBar(
                content: Text(e.message),
                behavior: SnackBarBehavior.floating,
                action: SnackBarAction(
                  label: 'Settings',
                  onPressed: () {
                    router?.go('/settings');
                  },
                ),
              ),
            );
          }
        } catch (e) {
          if (context.mounted) {
            messenger.showSnackBar(
              SnackBar(
                content: MediaFeedbackContent(
                  message: 'Failed to start download: ${mediaErrorMessage(e)}',
                ),
                behavior: SnackBarBehavior.floating,
                backgroundColor: errorColor,
              ),
            );
          }
        }
      },
    );
  }

  void _openPlaylistSheet(
    BuildContext context,
    WidgetRef ref,
    PlaylistInfo playlist,
  ) async {
    final selected = await PlaylistSelectorSheet.show(
      context,
      playlist: playlist,
    );
    if (selected != null && selected.isNotEmpty && context.mounted) {
      ref.read(downloadsSelectedTabProvider.notifier).state = 0;
      try {
        context.go('/downloads?tab=active');
      } catch (_) {
        try {
          context.push('/downloads?tab=active');
        } catch (_) {}
      }
    }
  }

  Future<void> _downloadPlaylistVideos(
    BuildContext context,
    WidgetRef ref,
    List<MediaInfo> videosToDownload,
  ) async {
    if (videosToDownload.isEmpty || _isEnqueueingPlaylist) return;
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.maybeOf(context);
    setState(() => _isEnqueueingPlaylist = true);
    try {
      final tasks = await enqueueBatchMediaDownloads(
        ref: ref,
        videos: videosToDownload,
      );
      if (!context.mounted) return;
      if (tasks.isEmpty) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text(
              'No downloads could be queued. Check your connection and try each video individually.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
      ref.read(downloadsSelectedTabProvider.notifier).state = 0;
      router?.go('/downloads?tab=active');
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tasks.length == videosToDownload.length
                ? 'Starting download for ${tasks.length} videos from playlist'
                : 'Queued ${tasks.length} of ${videosToDownload.length} videos from playlist',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (error) {
      if (!context.mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(mediaErrorMessage(error)),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _isEnqueueingPlaylist = false);
    }
  }

  Future<void> _openInBrowser(BuildContext context, String urlString) async {
    try {
      final uri = Uri.tryParse(urlString);
      if (uri == null) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not open link in browser'),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return;
      }
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open link in browser'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to open link in browser'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _shareUrl(
    BuildContext context,
    String urlString,
    String title,
  ) async {
    try {
      await Share.share(urlString, subject: title);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to share link'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Widget _buildShimmerLoading(BuildContext context) {
    final theme = Theme.of(context);
    final baseColor = theme.colorScheme.surfaceContainerHighest;
    final highlightColor = theme.colorScheme.surfaceContainer;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Shimmer.fromColors(
        baseColor: baseColor,
        highlightColor: highlightColor,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Thumbnail skeleton
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Container(
                decoration: BoxDecoration(
                  color: baseColor,
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
            ),
            const SizedBox(height: 16),
            // Title skeleton (2 lines)
            Container(
              height: 20,
              width: double.infinity,
              decoration: BoxDecoration(
                color: baseColor,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(height: 8),
            Container(
              height: 20,
              width: 200,
              decoration: BoxDecoration(
                color: baseColor,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(height: 12),
            // Uploader skeleton
            Row(
              children: [
                CircleAvatar(backgroundColor: baseColor, radius: 18),
                const SizedBox(width: 10),
                Container(
                  height: 14,
                  width: 140,
                  decoration: BoxDecoration(
                    color: baseColor,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            // Action button skeleton
            Container(
              height: 52,
              width: double.infinity,
              decoration: BoxDecoration(
                color: baseColor,
                borderRadius: BorderRadius.circular(28),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorState(BuildContext context, WidgetRef ref, Object error) {
    final theme = Theme.of(context);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline_rounded,
              size: 64,
              color: theme.colorScheme.error,
            ),
            const SizedBox(height: 16),
            Text(
              'Extraction Failed',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              mediaErrorMessage(error),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: () {
                ref.invalidate(mediaInfoProvider(widget.url));
                ref.invalidate(streamsProvider(widget.url));
                ref.invalidate(playlistProvider(widget.url));
                ref.invalidate(playlistStreamProvider(widget.url));
                _prefetchIfSingleVideo(widget.url);
              },
              icon: const Icon(Icons.refresh),
              label: const Text('Try Again'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlaylistSkeletonRows(BuildContext context, {int count = 4}) {
    final colors = Theme.of(context).colorScheme;
    final baseColor = colors.surfaceContainerHighest;
    final highlightColor = colors.surfaceContainer;

    return Shimmer.fromColors(
      baseColor: baseColor,
      highlightColor: highlightColor,
      child: Column(
        children: List.generate(count, (index) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 22,
                  height: 14,
                  decoration: BoxDecoration(
                    color: baseColor,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 120,
                  height: 68,
                  decoration: BoxDecoration(
                    color: baseColor,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        height: 14,
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: baseColor,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        height: 14,
                        width: 130,
                        decoration: BoxDecoration(
                          color: baseColor,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        height: 11,
                        width: 90,
                        decoration: BoxDecoration(
                          color: baseColor,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }),
      ),
    );
  }

  Widget _buildPlaylistErrorCard(
    BuildContext context,
    WidgetRef ref,
    Object error,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      elevation: 0,
      color: colors.errorContainer.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.playlist_remove_rounded, color: colors.error),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Could not load playlist',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colors.onErrorContainer,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              mediaErrorMessage(error),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onErrorContainer,
              ),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: () {
                ref.invalidate(playlistProvider(widget.url));
                ref.invalidate(playlistStreamProvider(widget.url));
                ref.invalidate(mediaInfoProvider(widget.url));
              },
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Retry Playlist'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInlinePlaylistRow(
    BuildContext context,
    WidgetRef ref,
    MediaInfo video,
    int index,
    bool isSelected,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final videoUrl =
        video.sourceUrl?.isNotEmpty == true
            ? video.sourceUrl!
            : 'https://www.youtube.com/watch?v=${video.id}';

    void toggleSelection() {
      setState(() {
        if (_selectedPlaylistVideoIds.contains(video.id)) {
          _selectedPlaylistVideoIds.remove(video.id);
        } else {
          _selectedPlaylistVideoIds.add(video.id);
        }
      });
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color:
            isSelected
                ? colors.primaryContainer.withValues(alpha: 0.25)
                : colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: toggleSelection,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(
                  width: 24,
                  child: Text(
                    '${index + 1}',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 120,
                    height: 68,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (video.thumbnailUrl.isNotEmpty)
                          CachedNetworkImage(
                            imageUrl: video.thumbnailUrl,
                            fit: BoxFit.cover,
                            placeholder:
                                (_, _) => Container(
                                  color: colors.surfaceContainerHighest,
                                ),
                            errorWidget:
                                (_, _, _) => Container(
                                  color: colors.surfaceContainerHighest,
                                  child: Icon(
                                    Icons.play_circle_outline_rounded,
                                    color: colors.outline,
                                  ),
                                ),
                          )
                        else
                          Container(
                            color: colors.surfaceContainerHighest,
                            child: Icon(
                              Icons.play_circle_outline_rounded,
                              color: colors.outline,
                            ),
                          ),
                        if (video.duration > Duration.zero)
                          Positioned(
                            right: 4,
                            bottom: 4,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: colors.scrim.withValues(alpha: 0.82),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                video.formattedDuration,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        video.title,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          height: 1.25,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        video.uploader,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                Checkbox(
                  value: isSelected,
                  onChanged: (_) => toggleSelection(),
                  visualDensity: VisualDensity.compact,
                ),
                IconButton(
                  icon: const Icon(Icons.download_rounded),
                  tooltip: 'Download video',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed:
                      () => _openQualitySheet(
                        context,
                        ref,
                        video,
                        overrideUrl: videoUrl,
                      ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPlaylistSection(
    BuildContext context,
    WidgetRef ref,
    PlaylistInfo playlist, {
    required bool isStreamingMore,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final videos = playlist.videos;
    final selectedVideos =
        videos.where((v) => _selectedPlaylistVideoIds.contains(v.id)).toList();
    final selectedCount = selectedVideos.length;
    final totalLoaded = videos.length;
    final allSelected = totalLoaded > 0 && selectedCount == totalLoaded;
    final noneSelected = selectedCount == 0;
    final coverUrl =
        (playlist.thumbnailUrl != null && playlist.thumbnailUrl!.isNotEmpty)
            ? playlist.thumbnailUrl!
            : (videos.firstOrNull?.thumbnailUrl ?? '');
    final displayCount =
        playlist.videoCount > totalLoaded ? playlist.videoCount : totalLoaded;

    void toggleSelectAll() {
      setState(() {
        if (allSelected) {
          _selectedPlaylistVideoIds.clear();
        } else {
          _selectedPlaylistVideoIds
            ..clear()
            ..addAll(videos.map((v) => v.id));
        }
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          elevation: 0,
          color: colors.surfaceContainerHigh,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(
              color: colors.primary.withValues(alpha: 0.3),
              width: 1.2,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 16:9 YouTube-style Playlist Hero Cover Artwork
              AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (coverUrl.isNotEmpty)
                      CachedNetworkImage(
                        imageUrl: coverUrl,
                        fit: BoxFit.cover,
                        placeholder:
                            (_, _) => Container(
                              color: colors.surfaceContainerHighest,
                            ),
                        errorWidget:
                            (_, _, _) => Container(
                              color: colors.surfaceContainerHighest,
                              child: Icon(
                                Icons.playlist_play_rounded,
                                size: 56,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                      )
                    else
                      Container(
                        color: colors.surfaceContainerHighest,
                        child: Icon(
                          Icons.playlist_play_rounded,
                          size: 56,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    Positioned(
                      left: 12,
                      top: 12,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: colors.primary,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'PLAYLIST',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.onPrimary,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 12,
                      bottom: 12,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: colors.scrim.withValues(alpha: 0.78),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.playlist_play_rounded,
                              color: Colors.white,
                              size: 18,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '$displayCount',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      playlist.title,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$displayCount videos • ${playlist.author}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    if (isStreamingMore) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.primary,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Loading more videos…',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.primary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed:
                            _isEnqueueingPlaylist || selectedVideos.isEmpty
                                ? null
                                : () => _downloadPlaylistVideos(
                                  context,
                                  ref,
                                  selectedVideos,
                                ),
                        icon:
                            _isEnqueueingPlaylist
                                ? SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: colors.onSurface.withValues(
                                      alpha: 0.38,
                                    ),
                                  ),
                                )
                                : const Icon(
                                  Icons.download_for_offline_rounded,
                                ),
                        label: Text(
                          _isEnqueueingPlaylist
                              ? 'Queueing…'
                              : (allSelected || totalLoaded == 0)
                              ? 'Download Entire Playlist'
                              : 'Download Selected ($selectedCount)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        onPressed:
                            () => _openPlaylistSheet(context, ref, playlist),
                        icon: const Icon(Icons.checklist_rounded),
                        label: const Text('Select Videos to Download'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (videos.isNotEmpty) ...[
          const SizedBox(height: 12),
          Material(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: toggleSelectAll,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  children: [
                    Checkbox(
                      value:
                          allSelected
                              ? true
                              : (noneSelected ? false : null),
                      tristate: true,
                      onChanged: (_) => toggleSelectAll(),
                    ),
                    Expanded(
                      child: Text(
                        'Select All',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '$selectedCount / $totalLoaded selected',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onPrimaryContainer,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < videos.length; i++)
            _buildInlinePlaylistRow(
              context,
              ref,
              videos[i],
              i,
              _selectedPlaylistVideoIds.contains(videos[i].id),
            ),
        ],
        if (isStreamingMore) ...[
          if (videos.isNotEmpty) const SizedBox(height: 4),
          _buildPlaylistSkeletonRows(context, count: 4),
        ],
      ],
    );
  }

  String _formatStreamsReadiness(List<StreamInfo> streams) {
    final topVideos =
        bestVideoQualityOptions(
          streams,
        ).take(2).map((s) => s.qualityLabel).toList();
    final hasAudio = streams.any((s) => s.isAudioOnly);
    if (topVideos.isNotEmpty && hasAudio) {
      return 'Ready · ${topVideos.join(', ')} & Audio';
    }
    if (topVideos.isNotEmpty) {
      return 'Ready · ${topVideos.join(', ')}';
    }
    if (hasAudio) {
      return 'Ready · Audio';
    }
    return 'Select resolution, format, and bitrate';
  }

  Widget _buildDownloadOptionsCard(BuildContext context, MediaInfo mediaInfo) {
    final theme = Theme.of(context);
    return Consumer(
      builder: (context, cardRef, _) {
        final streamsAsync = cardRef.watch(streamsProvider(widget.url));
        final isLoading = streamsAsync.isLoading;
        final subtitleText = streamsAsync.when(
          data: _formatStreamsReadiness,
          loading: () => 'Loading download options…',
          error: (_, _) => 'Select resolution, format, and bitrate',
        );

        return Card(
          elevation: 0,
          color: theme.colorScheme.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 8,
            ),
            leading: CircleAvatar(
              backgroundColor: theme.colorScheme.primaryContainer,
              child: Icon(
                Icons.tune_rounded,
                color: theme.colorScheme.onPrimaryContainer,
              ),
            ),
            title: Text(
              'Choose Quality & Format',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            subtitle: Text(
              subtitleText,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing:
                isLoading
                    ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: theme.colorScheme.primary,
                      ),
                    )
                    : const Icon(Icons.chevron_right),
            onTap: () => _openQualitySheet(context, cardRef, mediaInfo),
          ),
        );
      },
    );
  }

  Widget _buildDescriptionCard(BuildContext context, String description) {
    final theme = Theme.of(context);
    final isLong =
        description.length > 150 || '\n'.allMatches(description).length >= 4;

    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap:
            isLong
                ? () {
                  setState(() {
                    _isDescriptionExpanded = !_isDescriptionExpanded;
                  });
                }
                : null,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                description,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
                maxLines: _isDescriptionExpanded ? null : 4,
                overflow: _isDescriptionExpanded ? null : TextOverflow.ellipsis,
              ),
              if (isLong) ...[
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      _isDescriptionExpanded ? 'Show less' : 'Show more',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Icon(
                      _isDescriptionExpanded
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                      size: 16,
                      color: theme.colorScheme.primary,
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBrowserShareRow(
    BuildContext context,
    String title,
  ) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _openInBrowser(context, widget.url),
            icon: const Icon(Icons.open_in_browser),
            label: const Text(
              'Open in Browser',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _shareUrl(context, widget.url, title),
            icon: const Icon(Icons.share),
            label: const Text(
              'Share',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isPlaylistUrl = _isPlaylistUrl(widget.url);
    final isPurePlaylist = _isPurePlaylistUrl(widget.url);
    final playlistAsync = ref.watch(playlistProvider(widget.url));
    final streamAsync =
        isPlaylistUrl
            ? ref.watch(playlistStreamProvider(widget.url))
            : const AsyncValue<PlaylistInfo?>.data(null);

    final streamValue = streamAsync.valueOrNull;
    final futureValue = playlistAsync.valueOrNull;
    final PlaylistInfo? effectivePlaylist =
        streamValue != null &&
                streamValue.videos.length >= (futureValue?.videos.length ?? 0)
            ? streamValue
            : (futureValue ?? streamValue);
    if (effectivePlaylist != null) {
      _syncPlaylistSelections(effectivePlaylist);
    }

    final isStreamingMore =
        isPlaylistUrl && (streamAsync.isLoading || playlistAsync.isLoading);
    final playlistError = streamAsync.error ?? playlistAsync.error;

    if (isPurePlaylist) {
      return Scaffold(
        backgroundColor: theme.colorScheme.surface,
        appBar: AppBar(title: const Text('Playlist'), centerTitle: false),
        body:
            effectivePlaylist != null
                ? SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildPlaylistSection(
                        context,
                        ref,
                        effectivePlaylist,
                        isStreamingMore: isStreamingMore,
                      ),
                      const SizedBox(height: 16),
                      _buildBrowserShareRow(context, effectivePlaylist.title),
                    ],
                  ),
                )
                : isStreamingMore
                ? SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Shimmer.fromColors(
                        baseColor: theme.colorScheme.surfaceContainerHighest,
                        highlightColor: theme.colorScheme.surfaceContainer,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AspectRatio(
                              aspectRatio: 16 / 9,
                              child: Container(
                                decoration: BoxDecoration(
                                  color:
                                      theme.colorScheme.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Container(
                              height: 20,
                              width: 220,
                              decoration: BoxDecoration(
                                color:
                                    theme.colorScheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      _buildPlaylistSkeletonRows(context, count: 4),
                    ],
                  ),
                )
                : playlistError != null
                ? SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildPlaylistErrorCard(context, ref, playlistError),
                      const SizedBox(height: 16),
                      _buildBrowserShareRow(context, 'YouTube Playlist'),
                    ],
                  ),
                )
                : _buildErrorState(
                  context,
                  ref,
                  StateError('No videos found in this playlist.'),
                ),
      );
    }

    final mediaInfoAsync = ref.watch(mediaInfoProvider(widget.url));

    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      appBar: AppBar(title: const Text('Media Details'), centerTitle: false),
      body: mediaInfoAsync.when(
        data: (mediaInfo) {
          return SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                VideoPreviewCard(mediaInfo: mediaInfo),

                const SizedBox(height: 16),

                // Action buttons: Download & Audio Only
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed:
                            () => _openQualitySheet(
                              context,
                              ref,
                              mediaInfo,
                              initialIsAudio: false,
                            ),
                        icon: const Icon(Icons.download),
                        label: const Text(
                          'Download',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed:
                            () => _openQualitySheet(
                              context,
                              ref,
                              mediaInfo,
                              initialIsAudio: true,
                            ),
                        icon: const Icon(Icons.audiotrack),
                        label: const Text(
                          'Audio Only',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 8),

                // Browser & Share actions
                _buildBrowserShareRow(context, mediaInfo.title),

                const SizedBox(height: 24),
                Text(
                  'Download Options',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                _buildDownloadOptionsCard(context, mediaInfo),

                // Inline YouTube-style Playlist section when URL has playlist data
                if (effectivePlaylist != null) ...[
                  const SizedBox(height: 24),
                  _buildPlaylistSection(
                    context,
                    ref,
                    effectivePlaylist,
                    isStreamingMore: isStreamingMore,
                  ),
                ] else if (isPlaylistUrl && isStreamingMore) ...[
                  const SizedBox(height: 24),
                  _buildPlaylistSkeletonRows(context, count: 4),
                ] else if (isPlaylistUrl && playlistError != null) ...[
                  const SizedBox(height: 24),
                  _buildPlaylistErrorCard(context, ref, playlistError),
                ],

                // Expandable Description
                if (mediaInfo.description != null &&
                    mediaInfo.description!.trim().isNotEmpty) ...[
                  const SizedBox(height: 24),
                  Text(
                    'Description',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _buildDescriptionCard(context, mediaInfo.description!),
                ],
              ],
            ),
          );
        },
        loading: () => _buildShimmerLoading(context),
        error: (error, stack) => _buildErrorState(context, ref, error),
      ),
    );
  }
}
