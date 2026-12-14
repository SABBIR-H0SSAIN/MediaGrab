import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http_parser/http_parser.dart';
import 'package:mediagrab/core/utils/url_parser.dart';
import 'package:mediagrab/features/extractor/data/extractors/youtube_extractor.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

class _FakeStreamClient extends StreamClient {
  int getManifestCallCount = 0;
  final List<({String? clients, bool requireWatchPage})> calls = [];
  final Future<StreamManifest> Function(dynamic videoId)? getManifestHandler;
  final Future<StreamManifest> Function(
    dynamic videoId,
    List<YoutubeApiClient>? ytClients,
    bool requireWatchPage,
  )?
  detailedHandler;

  _FakeStreamClient({this.getManifestHandler, this.detailedHandler})
    : super(YoutubeHttpClient());

  @override
  Future<StreamManifest> getManifest(
    dynamic videoId, {
    bool fullManifest = false,
    List<YoutubeApiClient>? ytClients,
    bool requireWatchPage = true,
  }) async {
    getManifestCallCount++;
    calls.add((
      clients: ytClients
          ?.map((c) => c.payload['context']['client']['clientName'] as String)
          .join(','),
      requireWatchPage: requireWatchPage,
    ));
    if (detailedHandler != null) {
      return detailedHandler!(videoId, ytClients, requireWatchPage);
    }
    if (getManifestHandler != null) {
      return getManifestHandler!(videoId);
    }
    return StreamManifest([]);
  }
}

class _FakeVideoClient extends VideoClient {
  final Future<Video> Function(dynamic videoId)? getHandler;
  final StreamClient? _mockStreams;

  _FakeVideoClient({this.getHandler, StreamClient? streamsClient})
      : _mockStreams = streamsClient,
        super(YoutubeHttpClient());

  @override
  StreamClient get streamsClient => _mockStreams ?? super.streamsClient;

  @override
  StreamClient get streams => streamsClient;

  @override
  Future<Video> get(dynamic videoId) async {
    if (getHandler != null) {
      return getHandler!(videoId);
    }
    throw VideoUnavailableException('Video "$videoId" is private or unavailable');
  }
}

class _FakePlaylistClient extends PlaylistClient {
  int getCallCount = 0;
  int getVideosCallCount = 0;
  final Future<Playlist> Function(dynamic id)? getHandler;

  _FakePlaylistClient({this.getHandler}) : super(YoutubeHttpClient());

  @override
  Future<Playlist> get(dynamic id) async {
    getCallCount++;
    if (getHandler != null) return getHandler!(id);
    throw YoutubeExplodeException('Playlist scrape failed');
  }

  @override
  Stream<Video> getVideos(dynamic id) {
    getVideosCallCount++;
    return const Stream.empty();
  }
}

class _FakeYoutubeExplode extends YoutubeExplode {
  final VideoClient _mockVideos;
  final PlaylistClient? _mockPlaylists;

  _FakeYoutubeExplode({required VideoClient videos, PlaylistClient? playlists})
    : _mockVideos = videos,
      _mockPlaylists = playlists,
      super();

  @override
  VideoClient get videos => _mockVideos;

  @override
  PlaylistClient get playlists => _mockPlaylists ?? super.playlists;
}

class _MockHttpClientAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;

  _MockHttpClientAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

StreamManifest _createTestManifest({
  String videoId = 'dQw4w9WgXcQ',
  String url = 'https://example.com/stream.mp4',
  String qualityLabel = '720p',
  int width = 1280,
  int height = 720,
}) {
  final stream = MuxedStreamInfo(
    VideoId(videoId),
    22,
    Uri.parse(url),
    StreamContainer.mp4,
    const FileSize(15000000),
    const Bitrate(2500000),
    'mp4a.40.2',
    'avc1.64001F',
    qualityLabel,
    VideoQuality.high720,
    VideoResolution(width, height),
    const Framerate(30),
    MediaType('video', 'mp4'),
  );
  return StreamManifest([stream]);
}

void main() {
  late YoutubeExtractor extractor;

  setUp(() {
    YoutubeExtractor.clearCache();
    extractor = YoutubeExtractor();
  });

  tearDown(() {
    YoutubeExtractor.clearCache();
    extractor.close();
  });

  group('YoutubeExtractor - URL Handling & ID Extraction', () {
    test('canHandle identifies YouTube URLs accurately', () {
      expect(
        extractor.canHandle('https://www.youtube.com/watch?v=dQw4w9WgXcQ'),
        isTrue,
      );
      expect(extractor.canHandle('https://youtu.be/dQw4w9WgXcQ'), isTrue);
      expect(
        extractor.canHandle('https://www.youtube.com/shorts/dQw4w9WgXcQ'),
        isTrue,
      );
      expect(
        extractor.canHandle('https://www.youtube.com/live/dQw4w9WgXcQ'),
        isTrue,
      );
      expect(
        extractor.canHandle('https://www.youtube.com/playlist?list=PL123'),
        isTrue,
      );

      // Non-YouTube URLs
      expect(
        extractor.canHandle('https://www.instagram.com/reel/12345/'),
        isFalse,
      );
      expect(
        extractor.canHandle('https://www.facebook.com/watch/?v=123'),
        isFalse,
      );
      expect(extractor.canHandle('https://example.com/video.mp4'), isFalse);
    });

    test('extractVideoId handles all query parameter variations and shorts/live', () {
      const expectedId = 'dQw4w9WgXcQ';

      // Standard watch with query params
      expect(
        extractor.extractVideoId('https://www.youtube.com/watch?v=dQw4w9WgXcQ'),
        expectedId,
      );
      expect(
        extractor.extractVideoId('https://www.youtube.com/watch?v=dQw4w9WgXcQ&feature=shared'),
        expectedId,
      );
      expect(
        extractor.extractVideoId('https://www.youtube.com/watch?feature=shared&v=dQw4w9WgXcQ&t=42'),
        expectedId,
      );

      // youtu.be with tracking parameters
      expect(
        extractor.extractVideoId('https://youtu.be/dQw4w9WgXcQ'),
        expectedId,
      );
      expect(
        extractor.extractVideoId('https://youtu.be/dQw4w9WgXcQ?si=abcdef123'),
        expectedId,
      );
      expect(
        extractor.extractVideoId('https://youtu.be/dQw4w9WgXcQ?feature=share'),
        expectedId,
      );

      // Shorts with tracking parameters and trailing slashes
      expect(
        extractor.extractVideoId('https://www.youtube.com/shorts/dQw4w9WgXcQ'),
        expectedId,
      );
      expect(
        extractor.extractVideoId('https://www.youtube.com/shorts/dQw4w9WgXcQ/'),
        expectedId,
      );
      expect(
        extractor.extractVideoId('https://www.youtube.com/shorts/dQw4w9WgXcQ?si=tracking123'),
        expectedId,
      );
      expect(
        extractor.extractVideoId('https://m.youtube.com/shorts/dQw4w9WgXcQ?feature=share'),
        expectedId,
      );

      // Live streams with tracking parameters
      expect(
        extractor.extractVideoId('https://www.youtube.com/live/dQw4w9WgXcQ'),
        expectedId,
      );
      expect(
        extractor.extractVideoId('https://www.youtube.com/live/dQw4w9WgXcQ?si=xyz987'),
        expectedId,
      );

      // Embed and older URL formats
      expect(
        extractor.extractVideoId('https://www.youtube.com/embed/dQw4w9WgXcQ'),
        expectedId,
      );
      expect(
        extractor.extractVideoId('https://www.youtube.com/v/dQw4w9WgXcQ'),
        expectedId,
      );

      // Raw 11-char ID
      expect(extractor.extractVideoId('dQw4w9WgXcQ'), expectedId);

      // Negative cases
      expect(extractor.extractVideoId(''), isNull);
      expect(extractor.extractVideoId('https://google.com'), isNull);
      expect(extractor.extractVideoId('https://youtube.com'), isNull);
    });

    test('extractPlaylistId extracts playlist ID from playlist and watch URLs', () {
      const expectedList = 'PLrEnWoR732-DNXkZt3Rz-z2mF1u4nL123';

      expect(
        extractor.extractPlaylistId('https://www.youtube.com/playlist?list=$expectedList'),
        expectedList,
      );
      expect(
        extractor.extractPlaylistId('https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=$expectedList'),
        expectedList,
      );
      expect(
        extractor.extractPlaylistId('https://www.youtube.com/watch?v=dQw4w9WgXcQ'),
        isNull,
      );
    });
  });

  group('YoutubeExtractor - Resilient Fallback', () {
    test('falls back to oEmbed when _yt.videos.get throws VideoUnavailableException', () async {
      final fakeYt = _FakeYoutubeExplode(
        videos: _FakeVideoClient(
          getHandler: (id) => throw VideoUnavailableException('Video "$id" does not exist'),
        ),
      );

      final dio = Dio()
        ..httpClientAdapter = _MockHttpClientAdapter((options) async {
          expect(options.path, contains('youtube.com/oembed'));
          expect(options.path, contains('dQw4w9WgXcQ'));

          final responseJson = jsonEncode({
            'title': 'Rick Astley - Never Gonna Give You Up (Official Video)',
            'author_name': 'Rick Astley',
            'thumbnail_url': 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg',
          });

          return ResponseBody.fromString(
            responseJson,
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        });

      final fallbackExtractor = YoutubeExtractor(
        youtubeExplode: fakeYt,
        dio: dio,
      );

      final info = await fallbackExtractor.extractInfo('https://www.youtube.com/watch?v=dQw4w9WgXcQ');

      expect(info.id, 'dQw4w9WgXcQ');
      expect(info.title, 'Rick Astley - Never Gonna Give You Up (Official Video)');
      expect(info.uploader, 'Rick Astley');
      expect(info.thumbnailUrl, 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg');
      expect(info.platform, PlatformType.youtube);
      expect(info.sourceUrl, 'https://www.youtube.com/watch?v=dQw4w9WgXcQ');

      fallbackExtractor.close();
    });

    test('falls back to oEmbed on shorts when scraping fails', () async {
      final fakeYt = _FakeYoutubeExplode(
        videos: _FakeVideoClient(
          getHandler: (id) => throw YoutubeExplodeException('Watch page bot check blocked'),
        ),
      );

      final dio = Dio()
        ..httpClientAdapter = _MockHttpClientAdapter((options) async {
          final responseJson = jsonEncode({
            'title': 'Viral YouTube Short',
            'author_name': 'Popular Creator',
            'thumbnail_url': 'https://i.ytimg.com/vi/3i_b7Xp08kU/hqdefault.jpg',
          });

          return ResponseBody.fromString(
            responseJson,
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        });

      final fallbackExtractor = YoutubeExtractor(
        youtubeExplode: fakeYt,
        dio: dio,
      );

      final info = await fallbackExtractor.extractInfo('https://www.youtube.com/shorts/3i_b7Xp08kU?si=abc');

      expect(info.id, '3i_b7Xp08kU');
      expect(info.title, 'Viral YouTube Short');
      expect(info.uploader, 'Popular Creator');
      expect(info.platform, PlatformType.youtube);

      fallbackExtractor.close();
    });

    test('throws VideoUnavailableException when both _yt and oEmbed fail', () async {
      final fakeYt = _FakeYoutubeExplode(
        videos: _FakeVideoClient(
          getHandler: (id) => throw VideoUnavailableException('Private video'),
        ),
      );

      final dio = Dio()
        ..httpClientAdapter = _MockHttpClientAdapter((options) async {
          return ResponseBody.fromString(
            'Not Found',
            404,
            headers: {
              Headers.contentTypeHeader: [Headers.textPlainContentType],
            },
          );
        });

      final fallbackExtractor = YoutubeExtractor(
        youtubeExplode: fakeYt,
        dio: dio,
      );

      expect(
        () => fallbackExtractor.extractInfo('https://www.youtube.com/watch?v=dQw4w9WgXcQ'),
        throwsA(isA<Exception>()),
      );

      fallbackExtractor.close();
    });
  });

  group('YoutubeExtractor - In-Memory Manifest Caching & Fast-Path', () {
    test('fetches manifest from network on first call and caches it', () async {
      final fakeStreams = _FakeStreamClient(
        getManifestHandler: (id) async => _createTestManifest(videoId: id.toString()),
      );
      final fakeYt = _FakeYoutubeExplode(
        videos: _FakeVideoClient(streamsClient: fakeStreams),
      );
      final cachedExtractor = YoutubeExtractor(youtubeExplode: fakeYt);

      final streams = await cachedExtractor.getStreams('https://www.youtube.com/watch?v=dQw4w9WgXcQ');

      expect(streams, isNotEmpty);
      expect(streams.first.qualityLabel, '720p');
      expect(fakeStreams.getManifestCallCount, equals(1));

      cachedExtractor.close();
    });

    test('repeated calls to getStreams return cached results without re-invoking network client', () async {
      final fakeStreams = _FakeStreamClient(
        getManifestHandler: (id) async => _createTestManifest(videoId: id.toString()),
      );
      final fakeYt = _FakeYoutubeExplode(
        videos: _FakeVideoClient(streamsClient: fakeStreams),
      );
      final cachedExtractor = YoutubeExtractor(youtubeExplode: fakeYt);

      // Call 1: Fetches from network
      final streams1 = await cachedExtractor.getStreams('https://www.youtube.com/watch?v=dQw4w9WgXcQ');
      expect(fakeStreams.getManifestCallCount, equals(1));
      expect(streams1.first.url, 'https://example.com/stream.mp4');

      // Call 2: Standard watch URL (should hit cache)
      final streams2 = await cachedExtractor.getStreams('https://www.youtube.com/watch?v=dQw4w9WgXcQ');
      expect(fakeStreams.getManifestCallCount, equals(1));
      expect(streams2.first.url, streams1.first.url);

      // Call 3: youtu.be short URL for same video ID (should hit cache)
      final streams3 = await cachedExtractor.getStreams('https://youtu.be/dQw4w9WgXcQ?feature=share');
      expect(fakeStreams.getManifestCallCount, equals(1));
      expect(streams3.first.url, streams1.first.url);

      // Call 4: /shorts/ URL for same video ID (should hit cache)
      final streams4 = await cachedExtractor.getStreams('https://www.youtube.com/shorts/dQw4w9WgXcQ');
      expect(fakeStreams.getManifestCallCount, equals(1));
      expect(streams4.first.url, streams1.first.url);

      cachedExtractor.close();
    });

    test('clearCache() invalidates cached manifest and triggers fresh network request', () async {
      final fakeStreams = _FakeStreamClient(
        getManifestHandler: (id) async => _createTestManifest(videoId: id.toString()),
      );
      final fakeYt = _FakeYoutubeExplode(
        videos: _FakeVideoClient(streamsClient: fakeStreams),
      );
      final cachedExtractor = YoutubeExtractor(youtubeExplode: fakeYt);

      await cachedExtractor.getStreams('https://www.youtube.com/watch?v=dQw4w9WgXcQ');
      expect(fakeStreams.getManifestCallCount, equals(1));

      // Invalidate cache statically
      YoutubeExtractor.clearCache();

      // Next call should invoke network client again
      await cachedExtractor.getStreams('https://www.youtube.com/watch?v=dQw4w9WgXcQ');
      expect(fakeStreams.getManifestCallCount, equals(2));

      // Invalidate cache via instance method
      cachedExtractor.clearManifestCache();

      // Next call should invoke network client a third time
      await cachedExtractor.getStreams('https://www.youtube.com/watch?v=dQw4w9WgXcQ');
      expect(fakeStreams.getManifestCallCount, equals(3));

      cachedExtractor.close();
    });

    test('different video IDs are cached independently', () async {
      final fakeStreams = _FakeStreamClient(
        getManifestHandler: (id) async => _createTestManifest(
          videoId: id.toString(),
          url: 'https://example.com/$id.mp4',
        ),
      );
      final fakeYt = _FakeYoutubeExplode(
        videos: _FakeVideoClient(streamsClient: fakeStreams),
      );
      final cachedExtractor = YoutubeExtractor(youtubeExplode: fakeYt);

      // Video 1
      final v1Streams = await cachedExtractor.getStreams('https://www.youtube.com/watch?v=videoOne123');
      expect(fakeStreams.getManifestCallCount, equals(1));
      expect(v1Streams.first.url, 'https://example.com/videoOne123.mp4');

      // Video 2
      final v2Streams = await cachedExtractor.getStreams('https://www.youtube.com/watch?v=videoTwo456');
      expect(fakeStreams.getManifestCallCount, equals(2));
      expect(v2Streams.first.url, 'https://example.com/videoTwo456.mp4');

      // Video 1 again - must be served from cache
      final v1StreamsCached = await cachedExtractor.getStreams('https://youtu.be/videoOne123');
      expect(fakeStreams.getManifestCallCount, equals(2));
      expect(v1StreamsCached.first.url, 'https://example.com/videoOne123.mp4');

      cachedExtractor.close();
    });

    test('deduplicates concurrent getStreams calls for the same video ID', () async {
      final completer = Completer<StreamManifest>();
      final fakeStreams = _FakeStreamClient(
        getManifestHandler: (_) => completer.future,
      );
      final fakeYt = _FakeYoutubeExplode(
        videos: _FakeVideoClient(streamsClient: fakeStreams),
      );
      final concurrentExtractor = YoutubeExtractor(youtubeExplode: fakeYt);

      final f1 = concurrentExtractor.getStreams(
        'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      );
      final f2 = concurrentExtractor.getStreams(
        'https://youtu.be/dQw4w9WgXcQ',
      );

      completer.complete(_createTestManifest(videoId: 'dQw4w9WgXcQ'));

      final results = await Future.wait([f1, f2]);
      expect(fakeStreams.getManifestCallCount, equals(1));
      expect(results[0].first.url, 'https://example.com/stream.mp4');
      expect(results[1].first.url, 'https://example.com/stream.mp4');

      concurrentExtractor.close();
    });

    test('fallback cascade stops on first succeeding client', () async {
      final fakeStreams = _FakeStreamClient(
        detailedHandler: (id, ytClients, requireWatchPage) async {
          // Attempt 1 (default) fails, Attempt 2 (VISIONOS) returns empty,
          // Attempt 3 (IOS) succeeds and stops the cascade.
          if (ytClients == null) {
            throw YoutubeExplodeException('Default failed');
          }
          final name = ytClients.first.payload['context']['client']['clientName'];
          if (name == 'VISIONOS') {
            return StreamManifest(const []);
          }
          if (name == 'IOS') {
            return _createTestManifest(videoId: id.toString());
          }
          throw StateError('Should not reach $name after IOS succeeded');
        },
      );
      final fakeYt = _FakeYoutubeExplode(
        videos: _FakeVideoClient(streamsClient: fakeStreams),
      );
      final fallbackExtractor = YoutubeExtractor(youtubeExplode: fakeYt);

      final streams = await fallbackExtractor.getStreams(
        'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      );

      expect(streams, isNotEmpty);
      expect(fakeStreams.getManifestCallCount, equals(3));
      expect(fakeStreams.calls, [
        (clients: null, requireWatchPage: false),
        (clients: 'VISIONOS', requireWatchPage: false),
        (clients: 'IOS', requireWatchPage: false),
      ]);

      fallbackExtractor.close();
    });
  });

  group('YoutubeExtractor - Original-Language Audio & Muxed Filtering', () {
    AudioOnlyStreamInfo buildAudio({
      required int tag,
      required int bitrate,
      String? xtags,
      bool? trackDefault,
      String displayName = 'Track',
      String trackId = 'en.10',
    }) {
      final base = AudioOnlyStreamInfo(
        VideoId('dQw4w9WgXcQ'),
        tag,
        Uri.https('example.com', '/audio', {
          'itag': '$tag',
          if (xtags != null) 'xtags': xtags,
        }),
        StreamContainer.mp4,
        const FileSize(2000000),
        Bitrate(bitrate),
        'mp4a.40.2',
        '${bitrate ~/ 1000} kbps',
        const [],
        MediaType('audio', 'mp4'),
        null,
      );
      if (trackDefault == null) return base;
      final data = jsonDecode(jsonEncode(base)) as Map<String, dynamic>;
      data['audioTrack'] = {
        'displayName': displayName,
        'id': trackId,
        'audioIsDefault': trackDefault,
      };
      return AudioOnlyStreamInfo.fromJson(data);
    }

    MuxedStreamInfo buildMuxed({
      int tag = 18,
      int height = 360,
      int width = 640,
      String? xtags,
    }) {
      return MuxedStreamInfo(
        VideoId('dQw4w9WgXcQ'),
        tag,
        Uri.https('example.com', '/muxed', {
          'itag': '$tag',
          if (xtags != null) 'xtags': xtags,
        }),
        StreamContainer.mp4,
        const FileSize(5000000),
        const Bitrate(800000),
        'mp4a.40.2',
        'avc1.42001E',
        '${height}p',
        VideoQuality.medium360,
        VideoResolution(width, height),
        const Framerate(30),
        MediaType('video', 'mp4'),
      );
    }

    VideoOnlyStreamInfo buildVideoOnly({
      int tag = 134,
      int height = 360,
      int width = 640,
    }) {
      return VideoOnlyStreamInfo(
        VideoId('dQw4w9WgXcQ'),
        tag,
        Uri.https('example.com', '/video', {'itag': '$tag'}),
        StreamContainer.mp4,
        const FileSize(4000000),
        const Bitrate(600000),
        'avc1.4d401e',
        '${height}p',
        VideoQuality.medium360,
        VideoResolution(width, height),
        const Framerate(30),
        const [],
        MediaType('video', 'mp4'),
      );
    }

    test(
      'selects <100 kbps original audio over >=100 kbps auto-dubbed default track',
      () async {
        final dubbedDefault128 = buildAudio(
          tag: 140,
          bitrate: 128000,
          xtags: 'acont=dubbed-auto:lang=bn',
          trackDefault: true,
          displayName: 'Bengali (auto-dubbed)',
          trackId: 'bn.3',
        );
        final original48 = buildAudio(
          tag: 139,
          bitrate: 48000,
          xtags: 'acont=original:lang=en',
          trackDefault: false,
          displayName: 'English original',
          trackId: 'en.4',
        );

        final fakeStreams = _FakeStreamClient(
          getManifestHandler:
              (_) async => StreamManifest([dubbedDefault128, original48]),
        );
        final fakeYt = _FakeYoutubeExplode(
          videos: _FakeVideoClient(streamsClient: fakeStreams),
        );
        final ytExtractor = YoutubeExtractor(youtubeExplode: fakeYt);

        final streams = await ytExtractor.getStreams(
          'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        );
        final audioStreams = streams.where((s) => s.isAudioOnly).toList();
        expect(audioStreams, hasLength(1));
        expect(audioStreams.first.url, contains('itag=139'));
        expect(audioStreams.first.url, contains('acont%3Doriginal'));

        ytExtractor.close();
      },
    );

    test(
      'bypasses ambiguous untagged muxed 360p when dubbed default audio is present',
      () async {
        final untaggedMuxed360 = buildMuxed(tag: 18, height: 360);
        final videoOnly360 = buildVideoOnly(tag: 134, height: 360);
        final dubbedAudio = buildAudio(
          tag: 140,
          bitrate: 128000,
          xtags: 'acont=dubbed-auto:lang=bn',
          trackDefault: true,
        );
        final originalAudio = buildAudio(
          tag: 140,
          bitrate: 128000,
          xtags: 'acont=original:lang=en',
          trackDefault: false,
        );

        final fakeStreams = _FakeStreamClient(
          getManifestHandler:
              (_) async => StreamManifest([
                untaggedMuxed360,
                videoOnly360,
                dubbedAudio,
                originalAudio,
              ]),
        );
        final fakeYt = _FakeYoutubeExplode(
          videos: _FakeVideoClient(streamsClient: fakeStreams),
        );
        final ytExtractor = YoutubeExtractor(youtubeExplode: fakeYt);

        final streams = await ytExtractor.getStreams(
          'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        );
        final videoStreams = streams.where((s) => !s.isAudioOnly).toList();
        expect(videoStreams, hasLength(1));
        expect(videoStreams.first.isVideoOnly, isTrue);
        expect(videoStreams.first.url, contains('itag=134'));

        final audioStreams = streams.where((s) => s.isAudioOnly).toList();
        expect(audioStreams, hasLength(1));
        expect(audioStreams.first.url, contains('acont%3Doriginal'));

        ytExtractor.close();
      },
    );

    test(
      'preserves progressive muxed 360p for normal single-language videos',
      () async {
        final muxed360 = buildMuxed(tag: 18, height: 360);
        final videoOnly360 = buildVideoOnly(tag: 134, height: 360);
        final normalAudio = buildAudio(tag: 140, bitrate: 128000);

        final fakeStreams = _FakeStreamClient(
          getManifestHandler:
              (_) async => StreamManifest([muxed360, videoOnly360, normalAudio]),
        );
        final fakeYt = _FakeYoutubeExplode(
          videos: _FakeVideoClient(streamsClient: fakeStreams),
        );
        final ytExtractor = YoutubeExtractor(youtubeExplode: fakeYt);

        final streams = await ytExtractor.getStreams(
          'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        );
        final videoStreams = streams.where((s) => !s.isAudioOnly).toList();
        expect(videoStreams, hasLength(1));
        expect(videoStreams.first.isVideoOnly, isFalse);
        expect(videoStreams.first.url, contains('itag=18'));

        ytExtractor.close();
      },
    );
  });

  group('YoutubeExtractor - Resilient Playlist Streaming & VisionOS Hint', () {
    test(
      'falls back to Innertube browse with pageHeaderRenderer, empty channelId, pagination, and caches across calls',
      () async {
        final fakePlaylists = _FakePlaylistClient(
          getHandler: (_) => throw YoutubeExplodeException('pageHeaderRenderer unsupported'),
        );
        final fakeStreams = _FakeStreamClient(
          getManifestHandler: (id) async => _createTestManifest(videoId: id.toString()),
        );
        final fakeYt = _FakeYoutubeExplode(
          videos: _FakeVideoClient(streamsClient: fakeStreams),
          playlists: fakePlaylists,
        );

        var browseCalls = 0;
        final dio = Dio()
          ..httpClientAdapter = _MockHttpClientAdapter((options) async {
            expect(options.path, contains('youtubei/v1/browse'));
            browseCalls++;
            final reqData = options.data as Map<String, dynamic>;
            if (reqData.containsKey('browseId')) {
              expect(reqData['browseId'], 'VLPLtest123');
              return ResponseBody.fromString(
                jsonEncode({
                  'header': {
                    'pageHeaderRenderer': {
                      'pageTitle': 'My Resilient Playlist',
                      'content': {
                        'pageHeaderViewModel': {
                          'metadata': {
                            'contentMetadataViewModel': {
                              'metadataRows': [
                                {
                                  'metadataParts': [
                                    {'text': {'content': 'by Test Channel'}},
                                    {'text': {'content': '2 videos'}},
                                  ],
                                },
                              ],
                            },
                          },
                        },
                      },
                    },
                  },
                  'contents': {
                    'playlistVideoRenderer': {
                      'videoId': 'vid00000001',
                      'title': {'runs': [{'text': 'Video One (no channelId)'}]},
                      'shortBylineText': {'runs': [{'text': 'Creator One'}]},
                      'lengthSeconds': '185',
                      'thumbnail': {
                        'thumbnails': [
                          {'url': 'https://i.ytimg.com/vi/vid00000001/hqdefault.jpg', 'width': 480},
                        ],
                      },
                    },
                    'continuationItemRenderer': {
                      'continuationEndpoint': {
                        'continuationCommand': {'token': 'page_2_token'},
                      },
                    },
                  },
                }),
                200,
                headers: {
                  Headers.contentTypeHeader: [Headers.jsonContentType],
                },
              );
            } else {
              expect(reqData['continuation'], 'page_2_token');
              return ResponseBody.fromString(
                jsonEncode({
                  'onResponseReceivedActions': [
                    {
                      'playlistVideoRenderer': {
                        'videoId': 'vid00000002',
                        'title': {'simpleText': 'Video Two'},
                        'lengthText': {'simpleText': '4:10'},
                      },
                    },
                  ],
                }),
                200,
                headers: {
                  Headers.contentTypeHeader: [Headers.jsonContentType],
                },
              );
            }
          });

        final ytExtractor = YoutubeExtractor(youtubeExplode: fakeYt, dio: dio);
        const url = 'https://www.youtube.com/playlist?list=PLtest123';

        final snapshots = await ytExtractor.streamPlaylist(url).toList();
        expect(snapshots.length, greaterThanOrEqualTo(2));
        expect(snapshots.first.videos.length, 1);
        expect(snapshots.last.title, 'My Resilient Playlist');
        expect(snapshots.last.author, 'Test Channel');
        expect(snapshots.last.videoCount, 2);
        expect(snapshots.last.videos.length, 2);
        expect(snapshots.last.videos[0].sourceUrl, 'https://www.youtube.com/watch?v=vid00000001');
        expect(snapshots.last.videos[0].duration, const Duration(seconds: 185));
        expect(snapshots.last.videos[1].duration, const Duration(minutes: 4, seconds: 10));
        expect(browseCalls, 2);

        // Subsequent extractInfo, extractPlaylist, and getStreams reuse cache without extra browse calls!
        final info = await ytExtractor.extractInfo(url);
        expect(info.id, 'vid00000001');
        final cachedPlaylist = await ytExtractor.extractPlaylist(url);
        expect(cachedPlaylist?.videos.length, 2);
        final streams = await ytExtractor.getStreams(url);
        expect(streams, isNotEmpty);
        expect(browseCalls, 2);
        expect(fakePlaylists.getCallCount, 1);

        ytExtractor.close();
      },
    );

    test(
      'falls back to Innertube next for RD Mix playlists',
      () async {
        final fakePlaylists = _FakePlaylistClient(
          getHandler: (_) => throw YoutubeExplodeException('Mix unsupported'),
        );
        final fakeYt = _FakeYoutubeExplode(
          videos: _FakeVideoClient(),
          playlists: fakePlaylists,
        );

        final dio = Dio()
          ..httpClientAdapter = _MockHttpClientAdapter((options) async {
            expect(options.path, contains('youtubei/v1/next'));
            final reqData = options.data as Map<String, dynamic>;
            expect(reqData['playlistId'], 'RDMM12345');
            expect(reqData['videoId'], 'dQw4w9WgXcQ');
            return ResponseBody.fromString(
              jsonEncode({
                'contents': {
                  'playlistPanelRenderer': {
                    'title': 'My Mix',
                    'ownerName': {'simpleText': 'YouTube'},
                    'contents': [
                      {
                        'playlistPanelVideoRenderer': {
                          'videoId': 'dQw4w9WgXcQ',
                          'title': {'simpleText': 'Mix Track 1'},
                          'shortBylineText': {'simpleText': 'Artist 1'},
                          'lengthText': {'simpleText': '3:32'},
                        },
                      },
                    ],
                  },
                },
              }),
              200,
              headers: {
                Headers.contentTypeHeader: [Headers.jsonContentType],
              },
            );
          });

        final ytExtractor = YoutubeExtractor(youtubeExplode: fakeYt, dio: dio);
        final playlist = await ytExtractor.extractPlaylist(
          'https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=RDMM12345',
        );
        expect(playlist, isNotNull);
        expect(playlist!.title, 'My Mix');
        expect(playlist.videos, hasLength(1));
        expect(playlist.videos.first.title, 'Mix Track 1');
        expect(playlist.videos.first.sourceUrl, 'https://www.youtube.com/watch?v=dQw4w9WgXcQ');

        ytExtractor.close();
      },
    );

    test(
      'remembers VisionOS fast-path after default fails and resets on clearCache',
      () async {
        final fakeStreams = _FakeStreamClient(
          detailedHandler: (id, ytClients, requireWatchPage) async {
            if (ytClients == null) {
              throw YoutubeExplodeException('Default failed');
            }
            final name = ytClients.first.payload['context']['client']['clientName'];
            if (name == 'VISIONOS') {
              return _createTestManifest(videoId: id.toString());
            }
            throw StateError('Unexpected client $name');
          },
        );
        final fakeYt = _FakeYoutubeExplode(
          videos: _FakeVideoClient(streamsClient: fakeStreams),
        );
        final ytExtractor = YoutubeExtractor(youtubeExplode: fakeYt);

        // Video 1: tries default (fails), then VISIONOS (succeeds & sets hint).
        await ytExtractor.getStreams('https://www.youtube.com/watch?v=videoOne123');
        expect(fakeStreams.calls, [
          (clients: null, requireWatchPage: false),
          (clients: 'VISIONOS', requireWatchPage: false),
        ]);

        // Video 2: tries VISIONOS FIRST!
        await ytExtractor.getStreams('https://www.youtube.com/watch?v=videoTwo456');
        expect(fakeStreams.calls.last, (clients: 'VISIONOS', requireWatchPage: false));
        expect(fakeStreams.getManifestCallCount, 3);

        // clearCache resets _preferVisionOs back to false.
        YoutubeExtractor.clearCache();
        await ytExtractor.getStreams('https://www.youtube.com/watch?v=videoThr789');
        expect(fakeStreams.calls.sublist(3), [
          (clients: null, requireWatchPage: false),
          (clients: 'VISIONOS', requireWatchPage: false),
        ]);

        ytExtractor.close();
      },
    );
  });
}
