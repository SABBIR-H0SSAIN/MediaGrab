import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import '../../../../core/utils/url_parser.dart';
import '../../domain/entities/media_info.dart';
import '../../domain/entities/playlist_info.dart';
import '../../domain/entities/stream_info.dart' as entity;
import 'base_extractor.dart';
import 'youtube_recovery.dart';
import 'youtube_stream_selection.dart';

class _CachedManifest {
  final StreamManifest manifest;
  final DateTime timestamp;

  _CachedManifest(this.manifest, this.timestamp);
}

class _CachedPlaylist {
  final PlaylistInfo playlist;
  final DateTime timestamp;

  _CachedPlaylist(this.playlist, this.timestamp);
}

/// YouTube implementation of [BaseExtractor] using `youtube_explode_dart`
/// with resilient fallback using oEmbed, Innertube playlist browse/next, and
/// multi-client stream manifests.
class YoutubeExtractor extends BaseExtractor {
  static const _cacheTtl = Duration(minutes: 10);
  static const _maxPlaylistCacheEntries = 30;
  static const _innertubeClientContext = {
    'client': {
      'clientName': 'WEB',
      'clientVersion': '2.20260401.00.00',
      'hl': 'en',
      'gl': 'US',
    },
  };

  static final Map<String, _CachedManifest> _manifestCache = {};
  static final Map<String, Future<StreamManifest>> _inFlightManifests = {};
  static final Map<String, _CachedPlaylist> _playlistCache = {};
  static final Map<String, Future<PlaylistInfo?>> _inFlightPlaylists = {};
  static bool _preferVisionOs = false;

  /// Clears in-memory manifest/playlist caches and client hints. Useful for test isolation.
  static void clearCache() {
    _manifestCache.clear();
    _inFlightManifests.clear();
    _playlistCache.clear();
    _inFlightPlaylists.clear();
    _preferVisionOs = false;
  }

  /// Instance method helper to clear the manifest cache.
  void clearManifestCache() => clearCache();

  final YoutubeExplode _yt;
  final Dio _dio;
  final bool _shouldCloseYt;
  final bool _shouldCloseDio;

  YoutubeExtractor({YoutubeExplode? youtubeExplode, Dio? dio})
    : _yt = youtubeExplode ?? YoutubeExplode(),
      _dio = dio ?? Dio(),
      _shouldCloseYt = youtubeExplode == null,
      _shouldCloseDio = dio == null;

  @override
  bool canHandle(String url) {
    return detectPlatform(url) == PlatformType.youtube;
  }

  /// Parses YouTube video ID from various URL patterns including shorts, live,
  /// youtu.be, and URLs with tracking query parameters.
  String? extractVideoId(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;

    if (VideoId.validateVideoId(trimmed)) return trimmed;

    final parsed = VideoId.parseVideoId(trimmed);
    if (parsed != null && VideoId.validateVideoId(parsed)) return parsed;

    // Shorts: /shorts/<id> with query parameters, hashes, or trailing slashes
    final shortsMatch = RegExp(
      r'(?:youtube\.com|youtu\.be)/shorts/([a-zA-Z0-9_-]{11})(?:[/?&#]|$)',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (shortsMatch != null) return shortsMatch.group(1);

    // Live: /live/<id> with query parameters or trailing slashes
    final liveMatch = RegExp(
      r'(?:youtube\.com|youtu\.be)/live/([a-zA-Z0-9_-]{11})(?:[/?&#]|$)',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (liveMatch != null) return liveMatch.group(1);

    // youtu.be/<id>
    final youtuBeMatch = RegExp(
      r'youtu\.be/([a-zA-Z0-9_-]{11})(?:[/?&#]|$)',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (youtuBeMatch != null) return youtuBeMatch.group(1);

    // Standard watch: ?v=<id> or &v=<id>
    final watchMatch = RegExp(
      r'[?&]v=([a-zA-Z0-9_-]{11})(?:[&#]|$)',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (watchMatch != null) return watchMatch.group(1);

    // Embed, /v/, /e/
    final embedMatch = RegExp(
      r'(?:/embed/|/v/|/e/)([a-zA-Z0-9_-]{11})(?:[/?&#]|$)',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (embedMatch != null) return embedMatch.group(1);

    return null;
  }

  /// Parses YouTube playlist ID from URLs.
  String? extractPlaylistId(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;

    if (PlaylistId.validatePlaylistId(trimmed)) return trimmed;

    final parsed = PlaylistId.parsePlaylistId(trimmed);
    if (parsed != null) return parsed;

    final match = RegExp(r'[?&]list=([a-zA-Z0-9_-]+)').firstMatch(trimmed);
    if (match != null) return match.group(1);

    return null;
  }

  @override
  Future<MediaInfo> extractInfo(String url) async {
    final videoIdStr = extractVideoId(url);

    if (videoIdStr != null) {
      try {
        final video = await _yt.videos
            .get(videoIdStr)
            .timeout(const Duration(seconds: 10));
        return _mapVideoToMediaInfo(video);
      } on VideoUnavailableException {
        return await _fetchOEmbedFallback(videoIdStr);
      } catch (e) {
        // Fallback for scraping/network blocks on watch page
        try {
          return await _fetchOEmbedFallback(videoIdStr);
        } catch (_) {
          rethrow;
        }
      }
    }

    // Check if it is a playlist URL
    final playlistIdStr = extractPlaylistId(url);
    if (playlistIdStr != null) {
      final playlist = await _loadPlaylist(url, playlistIdStr);
      if (playlist != null) {
        if (playlist.videos.isNotEmpty) {
          return playlist.videos.first;
        }
        return MediaInfo(
          id: playlist.id,
          title: playlist.title,
          thumbnailUrl:
              playlist.thumbnailUrl ??
              playlist.videos.firstOrNull?.thumbnailUrl ??
              '',
          duration: Duration.zero,
          uploader: playlist.author,
          platform: PlatformType.youtube,
          sourceUrl: url.trim(),
        );
      }
    }

    throw ArgumentError('Invalid or unsupported YouTube URL: $url');
  }

  Future<MediaInfo> _fetchOEmbedFallback(String videoId) async {
    final oembedUrl =
        'https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v=$videoId&format=json';
    final response = await _dio
        .get(oembedUrl)
        .timeout(const Duration(seconds: 8));
    if (response.statusCode == 200) {
      final data =
          response.data is Map<String, dynamic>
              ? response.data as Map<String, dynamic>
              : jsonDecode(response.data.toString()) as Map<String, dynamic>;

      final title = data['title'] as String? ?? 'YouTube Video';
      final author = data['author_name'] as String? ?? 'YouTube Creator';
      final thumb =
          data['thumbnail_url'] as String? ??
          'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';

      return MediaInfo(
        id: videoId,
        title: title,
        thumbnailUrl: thumb,
        duration: Duration.zero,
        uploader: author,
        platform: PlatformType.youtube,
        description: null,
        sourceUrl: 'https://www.youtube.com/watch?v=$videoId',
      );
    }
    throw VideoUnavailableException('Video "$videoId" is unavailable.');
  }

  @override
  Future<List<entity.StreamInfo>> getStreams(String url) async {
    var videoIdStr = extractVideoId(url);

    if (videoIdStr == null) {
      final playlistIdStr = extractPlaylistId(url);
      if (playlistIdStr != null) {
        final playlist = await _loadPlaylist(url, playlistIdStr);
        final firstVideo = playlist?.videos.firstOrNull;
        if (firstVideo != null) {
          videoIdStr = firstVideo.id;
        }
      }
    }

    if (videoIdStr == null) {
      throw ArgumentError('Could not find video ID for URL: $url');
    }

    // Check in-memory manifest cache with 10-minute TTL
    final cached = _manifestCache[videoIdStr];
    if (cached != null) {
      if (DateTime.now().difference(cached.timestamp) <
          const Duration(minutes: 10)) {
        return _parseManifest(cached.manifest);
      } else {
        _manifestCache.remove(videoIdStr);
      }
    }

    // Deduplicate concurrent manifest fetches for the same video ID
    final inFlight = _inFlightManifests[videoIdStr];
    final Future<StreamManifest> manifestFuture;
    if (inFlight != null) {
      manifestFuture = inFlight;
    } else {
      manifestFuture = _fetchManifestWithFallback(videoIdStr);
      _inFlightManifests[videoIdStr] = manifestFuture;
    }

    final StreamManifest manifest;
    try {
      manifest = await manifestFuture;
      if (identical(_inFlightManifests[videoIdStr], manifestFuture)) {
        // Cache successfully fetched manifest
        // Keep memory bounded when processing long playlists.
        if (_manifestCache.length >= 100) {
          _manifestCache.remove(_manifestCache.keys.first);
        }
        _manifestCache[videoIdStr] = _CachedManifest(manifest, DateTime.now());
      }
    } finally {
      if (identical(_inFlightManifests[videoIdStr], manifestFuture)) {
        _inFlightManifests.remove(videoIdStr);
      }
    }

    return _parseManifest(manifest);
  }

  Future<StreamManifest> _fetchManifestWithFallback(String videoIdStr) async {
    Object? lastError;
    StackTrace? lastStackTrace;
    StreamManifest? lastEmptyManifest;

    final attempts = <(YoutubeApiClient?, bool, Duration)>[
      if (_preferVisionOs) ...[
        (YoutubeRecovery.visionOs, false, const Duration(seconds: 6)),
        (null, false, const Duration(seconds: 4)),
      ] else ...[
        (null, false, const Duration(seconds: 4)),
        (YoutubeRecovery.visionOs, false, const Duration(seconds: 6)),
      ],
      (YoutubeApiClient.ios, false, const Duration(seconds: 8)),
      (YoutubeApiClient.android, false, const Duration(seconds: 8)),
      (YoutubeApiClient.tv, false, const Duration(seconds: 8)),
      (YoutubeRecovery.visionOs, true, const Duration(seconds: 10)),
      (YoutubeApiClient.androidSdkless, true, const Duration(seconds: 10)),
      (YoutubeApiClient.tv, true, const Duration(seconds: 10)),
    ];

    for (final (client, requireWatchPage, timeout) in attempts) {
      try {
        final manifest = await (client == null
                ? _yt.videos.streamsClient.getManifest(
                  videoIdStr,
                  requireWatchPage: requireWatchPage,
                )
                : _yt.videos.streamsClient.getManifest(
                  videoIdStr,
                  ytClients: [client],
                  requireWatchPage: requireWatchPage,
                ))
            .timeout(timeout);
        if (manifest.streams.isNotEmpty) {
          if (identical(client, YoutubeRecovery.visionOs) &&
              !requireWatchPage) {
            _preferVisionOs = true;
          }
          return manifest;
        }
        lastEmptyManifest = manifest;
      } catch (e, st) {
        lastError = e;
        lastStackTrace = st;
      }
    }

    if (lastError != null) {
      Error.throwWithStackTrace(lastError, lastStackTrace!);
    }
    return lastEmptyManifest ?? StreamManifest(const []);
  }

  /// Returns a byte stream directly from `youtube_explode_dart` for a video ID and stream entity.
  Future<Stream<List<int>>?> getByteStream(
    String videoId,
    entity.StreamInfo streamEntity,
  ) async {
    final videoIdStr = extractVideoId(videoId) ?? videoId;
    try {
      StreamManifest? manifest;
      final cached = _manifestCache[videoIdStr];
      if (cached != null) {
        manifest = cached.manifest;
      } else {
        manifest = await _fetchManifestWithFallback(videoIdStr);
      }

      final targetStream = selectYoutubeStream(manifest, streamEntity);
      return _yt.videos.streamsClient.get(targetStream);
    } catch (_) {}
    return null;
  }

  List<entity.StreamInfo> _parseManifest(StreamManifest manifest) {
    // 1. Audio-only streams: filter to original language tracks BEFORE bitrate
    //    filtering so a >=100 kbps dubbed track can never displace a lower-bitrate
    //    original track.
    final originalAudio = selectOriginalYoutubeAudioTracks(manifest.audioOnly);
    final highBitrateAudio =
        originalAudio.where((a) {
          final kbps = a.bitrate.kiloBitsPerSecond;
          return kbps >= 100;
        }).toList();
    final effectiveAudio =
        highBitrateAudio.isNotEmpty ? highBitrateAudio : originalAudio;

    // 2. Muxed streams (both video + audio)
    final hasDubbedDefaultAudio = hasYoutubeDubbedDefaultAudio(manifest);
    final videoOnlyHeights =
        manifest.videoOnly.map((v) => v.videoResolution.height).toSet();
    final hasVideoOnlyWithOriginalAudio =
        manifest.videoOnly.isNotEmpty && effectiveAudio.isNotEmpty;
    final hasNonDubbedMuxed = manifest.muxed.any(
      (m) => !isYoutubeExplicitlyDubbed(m),
    );

    final filteredMuxed =
        manifest.muxed.where((m) {
          if (isYoutubeExplicitlyDubbed(m) &&
              (hasNonDubbedMuxed || hasVideoOnlyWithOriginalAudio)) {
            return false;
          }
          if (hasDubbedDefaultAudio &&
              effectiveAudio.isNotEmpty &&
              !isYoutubeExplicitlyOriginal(m) &&
              videoOnlyHeights.contains(m.videoResolution.height)) {
            return false;
          }
          return true;
        }).toList();

    final muxedStreams =
        filteredMuxed.map((m) {
          final codec =
              m.videoCodec.isNotEmpty && m.audioCodec.isNotEmpty
                  ? '${m.videoCodec} / ${m.audioCodec}'
                  : (m.videoCodec.isNotEmpty ? m.videoCodec : m.container.name);

          return entity.StreamInfo(
            url: m.url.toString(),
            qualityLabel: youtubeQuality(m),
            codec: codec,
            container: m.container.name,
            sizeInBytes: m.size.totalBytes,
            isAudioOnly: false,
            bitrate: m.bitrate.bitsPerSecond,
            videoWidth: m.videoResolution.width,
            videoHeight: m.videoResolution.height,
            isVideoOnly: false,
          );
        }).toList();

    // 3. Video-only streams (require merging with audio)
    // Filter out 144p and 240p streams that YouTube blocks with 403 on Android client range requests.
    // Also deduplicate: if a progressive muxed stream already provides this resolution (e.g. 360p),
    // prefer the pristine muxed stream which has ratebypass=yes and does not require FFmpeg merging!
    final muxedHeights = muxedStreams.map((m) => m.videoHeight ?? 0).toSet();
    final filteredVideoOnly =
        manifest.videoOnly.where((v) {
          final h = v.videoResolution.height;
          if (muxedHeights.contains(h)) return false;
          return h >= 360;
        }).toList();
    final effectiveVideoOnly = filteredVideoOnly;

    final videoOnlyStreams =
        effectiveVideoOnly.map((v) {
          return entity.StreamInfo(
            url: v.url.toString(),
            qualityLabel: youtubeQuality(v),
            codec: v.videoCodec.isNotEmpty ? v.videoCodec : v.container.name,
            container: v.container.name,
            sizeInBytes: v.size.totalBytes,
            isAudioOnly: false,
            bitrate: v.bitrate.bitsPerSecond,
            videoWidth: v.videoResolution.width,
            videoHeight: v.videoResolution.height,
            isVideoOnly: true,
          );
        }).toList();

    final audioOnlyStreams =
        effectiveAudio.map((a) {
          final kbps = (a.bitrate.kiloBitsPerSecond).round();
          return entity.StreamInfo(
            url: a.url.toString(),
            qualityLabel: '$kbps kbps',
            codec: a.audioCodec.isNotEmpty ? a.audioCodec : a.container.name,
            container: a.container.name,
            sizeInBytes: a.size.totalBytes,
            isAudioOnly: true,
            bitrate: a.bitrate.bitsPerSecond,
            videoWidth: null,
            videoHeight: null,
            isVideoOnly: false,
          );
        }).toList();

    // Always ensure a pristine high-quality AAC audio option is available from muxed stream
    if (audioOnlyStreams.isEmpty && muxedStreams.isNotEmpty) {
      final m = muxedStreams.first;
      audioOnlyStreams.add(
        entity.StreamInfo(
          url: m.url,
          qualityLabel: '128 kbps',
          codec: 'mp4a.40.2',
          container: 'm4a',
          sizeInBytes: m.sizeInBytes,
          isAudioOnly: true,
          bitrate: 128000,
          videoWidth: null,
          videoHeight: null,
          isVideoOnly: false,
        ),
      );
    }

    // Sort video streams: quality descending (height, then bitrate)
    final allVideoStreams = [...muxedStreams, ...videoOnlyStreams];
    allVideoStreams.sort((a, b) {
      final heightA = a.videoHeight ?? 0;
      final heightB = b.videoHeight ?? 0;
      if (heightA != heightB) {
        return heightB.compareTo(heightA);
      }
      if (a.isVideoOnly != b.isVideoOnly) {
        return a.isVideoOnly ? 1 : -1;
      }
      final bitA = a.bitrate ?? 0;
      final bitB = b.bitrate ?? 0;
      return bitB.compareTo(bitA);
    });

    // Sort audio streams: bitrate descending
    audioOnlyStreams.sort((a, b) {
      final bitA = a.bitrate ?? 0;
      final bitB = b.bitrate ?? 0;
      return bitB.compareTo(bitA);
    });

    return [...allVideoStreams, ...audioOnlyStreams];
  }

  PlaylistInfo? _getCachedPlaylist(String playlistIdStr) {
    final cached = _playlistCache[playlistIdStr];
    if (cached == null) return null;
    if (DateTime.now().difference(cached.timestamp) < _cacheTtl) {
      return cached.playlist;
    }
    _playlistCache.remove(playlistIdStr);
    return null;
  }

  void _cachePlaylist(String playlistIdStr, PlaylistInfo playlist) {
    if (_playlistCache.length >= _maxPlaylistCacheEntries &&
        !_playlistCache.containsKey(playlistIdStr)) {
      _playlistCache.remove(_playlistCache.keys.first);
    }
    _playlistCache[playlistIdStr] = _CachedPlaylist(playlist, DateTime.now());
  }

  Future<PlaylistInfo?> _loadPlaylist(String url, String playlistIdStr) {
    final cached = _getCachedPlaylist(playlistIdStr);
    if (cached != null) return Future.value(cached);

    final inFlight = _inFlightPlaylists[playlistIdStr];
    if (inFlight != null) return inFlight;

    final completer = Completer<PlaylistInfo?>();
    _inFlightPlaylists[playlistIdStr] = completer.future;
    () async {
      PlaylistInfo? last;
      try {
        await for (final snapshot in _streamPlaylistUncached(
          url,
          playlistIdStr,
        )) {
          last = snapshot;
        }
        if (last != null) {
          _cachePlaylist(playlistIdStr, last);
        }
        if (!completer.isCompleted) {
          completer.complete(last);
        }
      } catch (e, st) {
        if (!completer.isCompleted) {
          completer.completeError(e, st);
        }
      } finally {
        if (identical(_inFlightPlaylists[playlistIdStr], completer.future)) {
          _inFlightPlaylists.remove(playlistIdStr);
        }
      }
    }();
    return completer.future;
  }

  @override
  Future<PlaylistInfo?> extractPlaylist(String url) async {
    final playlistIdStr = extractPlaylistId(url);
    if (playlistIdStr == null) return null;
    return _loadPlaylist(url, playlistIdStr);
  }

  @override
  Stream<PlaylistInfo> streamPlaylist(String url) async* {
    final playlistIdStr = extractPlaylistId(url);
    if (playlistIdStr == null) return;

    final cached = _getCachedPlaylist(playlistIdStr);
    if (cached != null) {
      yield cached;
      return;
    }

    final existingInFlight = _inFlightPlaylists[playlistIdStr];
    if (existingInFlight != null) {
      final result = await existingInFlight;
      if (result != null) {
        yield result;
      }
      return;
    }

    final completer = Completer<PlaylistInfo?>();
    _inFlightPlaylists[playlistIdStr] = completer.future;
    PlaylistInfo? finalSnapshot;

    try {
      await for (final snapshot in _streamPlaylistUncached(
        url,
        playlistIdStr,
      )) {
        finalSnapshot = snapshot;
        yield snapshot;
      }
      if (finalSnapshot != null) {
        _cachePlaylist(playlistIdStr, finalSnapshot);
      }
      if (!completer.isCompleted) {
        completer.complete(finalSnapshot);
      }
    } catch (e, st) {
      if (!completer.isCompleted) {
        completer.completeError(e, st);
        // Prevent unhandled error if no secondary listener awaits completer.future
        unawaited(completer.future.then<void>((_) {}, onError: (_, _) {}));
      }
      rethrow;
    } finally {
      if (identical(_inFlightPlaylists[playlistIdStr], completer.future)) {
        _inFlightPlaylists.remove(playlistIdStr);
      }
    }
  }

  Stream<PlaylistInfo> _streamPlaylistUncached(
    String url,
    String playlistIdStr,
  ) async* {
    PlaylistInfo? finalSnapshot;
    Object? primaryError;
    StackTrace? primaryStack;

    String? title;
    String? author;
    String? thumbnailUrl;
    int? reportedCount;
    final videos = <MediaInfo>[];
    final seenVideoIds = <String>{};
    var lastEmittedCount = -1;

    PlaylistInfo buildSnapshot() {
      final effectiveThumb =
          (thumbnailUrl != null && thumbnailUrl.isNotEmpty)
              ? thumbnailUrl
              : videos.firstOrNull?.thumbnailUrl;
      final effectiveCount =
          (reportedCount != null && reportedCount > videos.length)
              ? reportedCount
              : videos.length;
      return PlaylistInfo(
        id: playlistIdStr,
        title:
            (title != null && title.trim().isNotEmpty)
                ? title.trim()
                : 'YouTube Playlist',
        thumbnailUrl: effectiveThumb,
        author:
            (author != null && author.trim().isNotEmpty)
                ? author.trim()
                : 'YouTube',
        videoCount: effectiveCount,
        videos: List<MediaInfo>.unmodifiable(videos),
      );
    }

    // 1. Primary path: youtube_explode_dart (preserves mocked unit-test compatibility).
    Playlist? ytPlaylist;
    try {
      ytPlaylist = await _yt.playlists
          .get(playlistIdStr)
          .timeout(const Duration(seconds: 8));
      title = ytPlaylist.title;
      author = ytPlaylist.author;
      thumbnailUrl = ytPlaylist.thumbnails.highResUrl;
      reportedCount = ytPlaylist.videoCount;
    } catch (e, st) {
      primaryError = e;
      primaryStack = st;
    }

    if (ytPlaylist != null) {
      try {
        await for (final video in _yt.playlists.getVideos(playlistIdStr)) {
          if (seenVideoIds.add(video.id.value)) {
            videos.add(_mapVideoToMediaInfo(video));
            if (videos.length == 1 || videos.length % 12 == 0) {
              lastEmittedCount = videos.length;
              finalSnapshot = buildSnapshot();
              yield finalSnapshot;
            }
          }
        }
      } catch (e, st) {
        primaryError ??= e;
        primaryStack ??= st;
      }
    }

    // 2. Resilient Innertube fallback whenever primary fails OR yields 0 videos.
    if (videos.isEmpty) {
      final isMix = playlistIdStr.startsWith('RD');
      if (!isMix) {
        await for (final snapshot in _streamInnertubeBrowsePlaylist(
          playlistIdStr: playlistIdStr,
          initialTitle: title,
          initialAuthor: author,
          initialThumb: thumbnailUrl,
          initialCount: reportedCount,
          videos: videos,
          seenVideoIds: seenVideoIds,
        )) {
          title = snapshot.title;
          author = snapshot.author;
          thumbnailUrl = snapshot.thumbnailUrl;
          reportedCount = snapshot.videoCount;
          lastEmittedCount = snapshot.videos.length;
          finalSnapshot = snapshot;
          yield snapshot;
        }
      }

      // 2b. Mix/Radio (RD...) or if browse returned 0 videos: Innertube /next.
      if (videos.isEmpty) {
        final nextSnapshot = await _fetchInnertubeNextPlaylist(
          playlistIdStr: playlistIdStr,
          videoId: extractVideoId(url),
          initialTitle: title,
          initialAuthor: author,
          initialThumb: thumbnailUrl,
          videos: videos,
          seenVideoIds: seenVideoIds,
        );
        if (nextSnapshot != null) {
          title = nextSnapshot.title;
          author = nextSnapshot.author;
          thumbnailUrl = nextSnapshot.thumbnailUrl;
          reportedCount = nextSnapshot.videoCount;
          lastEmittedCount = nextSnapshot.videos.length;
          finalSnapshot = nextSnapshot;
          yield nextSnapshot;
        }
      }
    }

    // Emit final snapshot if new videos arrived since last emission or we have
    // valid metadata (e.g. an empty playlist returned by primary).
    if (videos.isNotEmpty) {
      if (lastEmittedCount != videos.length || finalSnapshot == null) {
        finalSnapshot = buildSnapshot();
        yield finalSnapshot;
      }
    } else if (ytPlaylist != null && finalSnapshot == null) {
      finalSnapshot = buildSnapshot();
      yield finalSnapshot;
    } else if (finalSnapshot == null && primaryError != null) {
      Error.throwWithStackTrace(primaryError, primaryStack!);
    }
  }

  Stream<PlaylistInfo> _streamInnertubeBrowsePlaylist({
    required String playlistIdStr,
    String? initialTitle,
    String? initialAuthor,
    String? initialThumb,
    int? initialCount,
    required List<MediaInfo> videos,
    required Set<String> seenVideoIds,
  }) async* {
    final browseId =
        playlistIdStr.startsWith('VL') ? playlistIdStr : 'VL$playlistIdStr';
    var title = initialTitle;
    var author = initialAuthor;
    var thumbnailUrl = initialThumb;
    var reportedCount = initialCount;

    String? continuationToken;
    final seenTokens = <String>{};
    const maxPages = 20;

    for (var page = 0; page < maxPages; page++) {
      final body = <String, dynamic>{
        'context': _innertubeClientContext,
        if (continuationToken == null)
          'browseId': browseId
        else
          'continuation': continuationToken,
      };

      Map<String, dynamic> data;
      try {
        final response = await _dio
            .post<dynamic>(
              'https://www.youtube.com/youtubei/v1/browse?prettyPrint=false',
              data: body,
              options: Options(
                headers: const {'Content-Type': 'application/json'},
              ),
            )
            .timeout(const Duration(seconds: 10));
        if (response.statusCode != 200 || response.data == null) break;
        data =
            response.data is Map<String, dynamic>
                ? response.data as Map<String, dynamic>
                : jsonDecode(response.data.toString()) as Map<String, dynamic>;
      } catch (_) {
        break;
      }

      if (page == 0) {
        final meta = _extractInnertubePlaylistMeta(data);
        title ??= meta.title;
        author ??= meta.author;
        thumbnailUrl ??= meta.thumbnailUrl;
        reportedCount ??= meta.videoCount;
      }

      final pageVideos = <MediaInfo>[];
      _collectInnertubeVideos(
        data,
        pageVideos,
        seenVideoIds,
        fallbackAuthor: author ?? 'YouTube',
      );

      if (pageVideos.isEmpty && page > 0) break;

      if (pageVideos.isNotEmpty) {
        for (var i = 0; i < pageVideos.length; i++) {
          videos.add(pageVideos[i]);
          final isChunkBoundary =
              (page == 0 && videos.length == 12) ||
              (videos.length > 12 && videos.length % 12 == 0);
          if (isChunkBoundary) {
            yield PlaylistInfo(
              id: playlistIdStr,
              title:
                  (title != null && title.trim().isNotEmpty)
                      ? title.trim()
                      : 'YouTube Playlist',
              thumbnailUrl:
                  (thumbnailUrl != null && thumbnailUrl.isNotEmpty)
                      ? thumbnailUrl
                      : videos.firstOrNull?.thumbnailUrl,
              author:
                  (author != null && author.trim().isNotEmpty)
                      ? author.trim()
                      : 'YouTube',
              videoCount:
                  (reportedCount != null && reportedCount > videos.length)
                      ? reportedCount
                      : videos.length,
              videos: List<MediaInfo>.unmodifiable(videos),
            );
          }
        }
        // Always emit after each page completes so initial batch arrives immediately
        // even for playlists with <12 videos.
        yield PlaylistInfo(
          id: playlistIdStr,
          title:
              (title != null && title.trim().isNotEmpty)
                  ? title.trim()
                  : 'YouTube Playlist',
          thumbnailUrl:
              (thumbnailUrl != null && thumbnailUrl.isNotEmpty)
                  ? thumbnailUrl
                  : videos.firstOrNull?.thumbnailUrl,
          author:
              (author != null && author.trim().isNotEmpty)
                  ? author.trim()
                  : 'YouTube',
          videoCount:
              (reportedCount != null && reportedCount > videos.length)
                  ? reportedCount
                  : videos.length,
          videos: List<MediaInfo>.unmodifiable(videos),
        );
      }

      final nextToken = _findContinuationToken(data);
      if (nextToken == null || !seenTokens.add(nextToken)) {
        break;
      }
      continuationToken = nextToken;
    }
  }

  Future<PlaylistInfo?> _fetchInnertubeNextPlaylist({
    required String playlistIdStr,
    String? videoId,
    String? initialTitle,
    String? initialAuthor,
    String? initialThumb,
    required List<MediaInfo> videos,
    required Set<String> seenVideoIds,
  }) async {
    try {
      final response = await _dio
          .post<dynamic>(
            'https://www.youtube.com/youtubei/v1/next?prettyPrint=false',
            data: {
              'context': _innertubeClientContext,
              'playlistId': playlistIdStr,
              if (videoId != null) 'videoId': videoId,
            },
            options: Options(
              headers: const {'Content-Type': 'application/json'},
            ),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200 || response.data == null) return null;
      final data =
          response.data is Map<String, dynamic>
              ? response.data as Map<String, dynamic>
              : jsonDecode(response.data.toString()) as Map<String, dynamic>;

      final meta = _extractInnertubePlaylistMeta(data);
      final title = initialTitle ?? meta.title ?? 'YouTube Playlist';
      final author = initialAuthor ?? meta.author ?? 'YouTube';
      _collectInnertubeVideos(
        data,
        videos,
        seenVideoIds,
        fallbackAuthor: author,
      );
      if (videos.isEmpty) return null;

      return PlaylistInfo(
        id: playlistIdStr,
        title: title.trim().isNotEmpty ? title.trim() : 'YouTube Playlist',
        thumbnailUrl:
            initialThumb ??
            meta.thumbnailUrl ??
            videos.firstOrNull?.thumbnailUrl,
        author: author.trim().isNotEmpty ? author.trim() : 'YouTube',
        videoCount:
            (meta.videoCount != null && meta.videoCount! > videos.length)
                ? meta.videoCount!
                : videos.length,
        videos: List<MediaInfo>.unmodifiable(videos),
      );
    } catch (_) {
      return null;
    }
  }

  static ({
    String? title,
    String? author,
    String? thumbnailUrl,
    int? videoCount,
  })
  _extractInnertubePlaylistMeta(dynamic node) {
    String? title;
    String? author;
    String? thumbnailUrl;
    int? videoCount;

    void walk(dynamic current) {
      if (current is Map) {
        if (current.containsKey('playlistMetadataRenderer') &&
            current['playlistMetadataRenderer'] is Map) {
          final meta = current['playlistMetadataRenderer'] as Map;
          title ??= _extractInnertubeText(meta['title']);
        }
        if (current.containsKey('playlistHeaderRenderer') &&
            current['playlistHeaderRenderer'] is Map) {
          final header = current['playlistHeaderRenderer'] as Map;
          title ??= _extractInnertubeText(header['title']);
          author ??= _extractInnertubeText(header['ownerText']);
          videoCount ??= _parseVideoCount(
            _extractInnertubeText(header['numVideosText']),
          );
          if (videoCount == null && header['stats'] is List) {
            for (final stat in header['stats'] as List) {
              videoCount ??= _parseVideoCount(_extractInnertubeText(stat));
            }
          }
          thumbnailUrl ??= _extractBestThumbnailUrl(
            header['playlistHeaderBanner'],
          );
        }
        if (current.containsKey('pageHeaderRenderer') &&
            current['pageHeaderRenderer'] is Map) {
          final pageHeader = current['pageHeaderRenderer'] as Map;
          title ??= _extractInnertubeText(pageHeader['pageTitle']);
          title ??= _extractInnertubeText(
            (pageHeader['content'] as Map?)?['pageHeaderViewModel']?['title']?['dynamicTextViewModel']?['text'],
          );
          thumbnailUrl ??= _extractBestThumbnailUrl(pageHeader);
          if (author == null || videoCount == null) {
            final vm =
                (pageHeader['content'] as Map?)?['pageHeaderViewModel'];
            if (vm is Map) {
              final rows =
                  (vm['metadata'] as Map?)?['contentMetadataViewModel']?['metadataRows'];
              if (rows is List) {
                for (final row in rows) {
                  final parts = (row as Map?)?['metadataParts'];
                  if (parts is List) {
                    for (final part in parts) {
                      final text = _extractInnertubeText(
                        (part as Map?)?['text'],
                      );
                      if (text == null || text.isEmpty) continue;
                      final count = _parseVideoCount(text);
                      if (count != null) {
                        videoCount ??= count;
                      } else if (author == null &&
                          !text.toLowerCase().contains('view') &&
                          !text.toLowerCase().contains('updated') &&
                          !text.toLowerCase().contains('playlist')) {
                        author = text.replaceFirst(
                          RegExp(r'^by\s+', caseSensitive: false),
                          '',
                        );
                      }
                    }
                  }
                }
              }
            }
          }
        }
        if (current.containsKey('playlistPanelRenderer') &&
            current['playlistPanelRenderer'] is Map) {
          final panel = current['playlistPanelRenderer'] as Map;
          title ??= _extractInnertubeText(panel['title']);
          author ??= _extractInnertubeText(panel['ownerName']);
          if (panel['totalVideos'] is int) {
            videoCount ??= panel['totalVideos'] as int;
          }
        }
        for (final value in current.values) {
          if (value is Map || value is List) walk(value);
        }
      } else if (current is List) {
        for (final item in current) {
          if (item is Map || item is List) walk(item);
        }
      }
    }

    walk(node);
    return (
      title: title,
      author: author,
      thumbnailUrl: thumbnailUrl,
      videoCount: videoCount,
    );
  }

  static void _collectInnertubeVideos(
    dynamic node,
    List<MediaInfo> out,
    Set<String> seenVideoIds, {
    required String fallbackAuthor,
  }) {
    if (node is Map) {
      for (final key in const [
        'playlistVideoRenderer',
        'playlistPanelVideoRenderer',
      ]) {
        final renderer = node[key];
        if (renderer is Map) {
          final videoId = renderer['videoId']?.toString().trim();
          if (videoId != null &&
              videoId.isNotEmpty &&
              seenVideoIds.add(videoId)) {
            final videoTitle =
                _extractInnertubeText(renderer['title']) ?? 'YouTube Video';
            final uploader =
                _extractInnertubeText(renderer['shortBylineText']) ??
                _extractInnertubeText(renderer['longBylineText']) ??
                fallbackAuthor;
            final thumb =
                _extractBestThumbnailUrl(renderer['thumbnail']) ??
                'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';
            final duration = _parseInnertubeDuration(renderer);
            out.add(
              MediaInfo(
                id: videoId,
                title: videoTitle,
                thumbnailUrl: thumb,
                duration: duration,
                uploader: uploader,
                platform: PlatformType.youtube,
                sourceUrl: 'https://www.youtube.com/watch?v=$videoId',
              ),
            );
          }
        }
      }
      for (final value in node.values) {
        if (value is Map || value is List) {
          _collectInnertubeVideos(
            value,
            out,
            seenVideoIds,
            fallbackAuthor: fallbackAuthor,
          );
        }
      }
    } else if (node is List) {
      for (final item in node) {
        if (item is Map || item is List) {
          _collectInnertubeVideos(
            item,
            out,
            seenVideoIds,
            fallbackAuthor: fallbackAuthor,
          );
        }
      }
    }
  }

  static String? _findContinuationToken(dynamic node) {
    if (node is Map) {
      final cmd = node['continuationCommand'];
      if (cmd is Map) {
        final token = cmd['token']?.toString().trim();
        if (token != null && token.isNotEmpty) return token;
      }
      final nextData = node['nextContinuationData'];
      if (nextData is Map) {
        final token = nextData['continuation']?.toString().trim();
        if (token != null && token.isNotEmpty) return token;
      }
      for (final value in node.values) {
        if (value is Map || value is List) {
          final found = _findContinuationToken(value);
          if (found != null) return found;
        }
      }
    } else if (node is List) {
      for (final item in node) {
        if (item is Map || item is List) {
          final found = _findContinuationToken(item);
          if (found != null) return found;
        }
      }
    }
    return null;
  }

  static String? _extractInnertubeText(dynamic node) {
    if (node == null) return null;
    if (node is String) {
      final trimmed = node.trim();
      return trimmed.isEmpty ? null : trimmed;
    }
    if (node is Map) {
      if (node['simpleText'] is String) {
        final trimmed = (node['simpleText'] as String).trim();
        if (trimmed.isNotEmpty) return trimmed;
      }
      if (node['content'] is String) {
        final trimmed = (node['content'] as String).trim();
        if (trimmed.isNotEmpty) return trimmed;
      }
      if (node['runs'] is List) {
        final joined =
            (node['runs'] as List)
                .map((r) => (r is Map ? r['text']?.toString() : null) ?? '')
                .join()
                .trim();
        if (joined.isNotEmpty) return joined;
      }
    }
    return null;
  }

  static String? _extractBestThumbnailUrl(dynamic node) {
    String? bestUrl;
    var bestWidth = -1;

    void walk(dynamic current) {
      if (current is Map) {
        if (current['thumbnails'] is List) {
          for (final t in current['thumbnails'] as List) {
            if (t is Map && t['url'] is String) {
              final url = (t['url'] as String).trim();
              final width = (t['width'] as num?)?.toInt() ?? 0;
              if (url.isNotEmpty && width >= bestWidth) {
                bestWidth = width;
                bestUrl = url.startsWith('//') ? 'https:$url' : url;
              }
            }
          }
        }
        if (current['sources'] is List) {
          for (final s in current['sources'] as List) {
            if (s is Map && s['url'] is String) {
              final url = (s['url'] as String).trim();
              final width = (s['width'] as num?)?.toInt() ?? 0;
              if (url.isNotEmpty && width >= bestWidth) {
                bestWidth = width;
                bestUrl = url.startsWith('//') ? 'https:$url' : url;
              }
            }
          }
        }
        for (final value in current.values) {
          if (value is Map || value is List) walk(value);
        }
      } else if (current is List) {
        for (final item in current) {
          if (item is Map || item is List) walk(item);
        }
      }
    }

    walk(node);
    return bestUrl;
  }

  static int? _parseVideoCount(String? text) {
    if (text == null || text.isEmpty) return null;
    if (!text.toLowerCase().contains('video')) return null;
    final match = RegExp(r'([\d,]+)\s+video', caseSensitive: false).firstMatch(
      text,
    );
    if (match == null) return null;
    return int.tryParse(match.group(1)!.replaceAll(',', ''));
  }

  static Duration _parseInnertubeDuration(Map<dynamic, dynamic> renderer) {
    final secondsRaw = renderer['lengthSeconds'];
    if (secondsRaw != null) {
      final secs = int.tryParse(secondsRaw.toString());
      if (secs != null && secs > 0) return Duration(seconds: secs);
    }
    final text = _extractInnertubeText(renderer['lengthText']);
    if (text == null || text.isEmpty) return Duration.zero;
    final parts =
        text
            .split(':')
            .map((p) => int.tryParse(p.trim()))
            .whereType<int>()
            .toList();
    if (parts.length == 2) {
      return Duration(minutes: parts[0], seconds: parts[1]);
    }
    if (parts.length == 3) {
      return Duration(hours: parts[0], minutes: parts[1], seconds: parts[2]);
    }
    return Duration.zero;
  }

  MediaInfo _mapVideoToMediaInfo(Video video) {
    return MediaInfo(
      id: video.id.value,
      title: video.title,
      thumbnailUrl: video.thumbnails.highResUrl,
      duration: video.duration ?? Duration.zero,
      uploader: video.author,
      platform: PlatformType.youtube,
      uploadDate: video.uploadDate ?? video.publishDate,
      viewCount: video.engagement.viewCount,
      description: video.description,
      sourceUrl: 'https://www.youtube.com/watch?v=${video.id.value}',
    );
  }

  @override
  void close() {
    if (_shouldCloseYt) {
      _yt.close();
    }
    if (_shouldCloseDio) {
      _dio.close();
    }
  }
}
