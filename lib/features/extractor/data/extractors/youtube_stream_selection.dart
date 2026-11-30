import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;
import '../../domain/entities/stream_info.dart';

String youtubeQuality(yt.VideoStreamInfo stream) {
  final fps = stream.framerate.framesPerSecond;
  return fps > 30 && !RegExp(r'p\d{2,3}').hasMatch(stream.qualityLabel)
      ? '${stream.qualityLabel}${fps.round()}'
      : stream.qualityLabel;
}

/// An itag is mandatory when originally supplied. Never replace it with a
/// different resolution, frame rate, codec or language track during recovery.
yt.StreamInfo selectYoutubeStream(
  yt.StreamManifest manifest,
  StreamInfo selected,
) {
  final query = Uri.tryParse(selected.url)?.queryParameters ?? {};
  final tag = int.tryParse(query['itag'] ?? '');
  for (final stream in manifest.streams) {
    if (tag != null && stream.tag != tag) continue;
    final freshQuery = stream.url.queryParameters;
    if (selected.isAudioOnly && stream is yt.AudioOnlyStreamInfo) {
      // Clients may expose DRC and original encodings of the same original
      // language. Allow a fresh encoding, but never substitute a dubbed track.
      // The transfer layer sees changed xtags/size and restarts its bytes.
      if (!sameYoutubeAudioTrack(query['xtags'], freshQuery['xtags'], stream)) {
        continue;
      }
    } else if (query['xtags'] != freshQuery['xtags']) {
      continue;
    }
    if (stream is yt.VideoStreamInfo &&
        RegExp(r'p\d{2,3}').hasMatch(selected.qualityLabel) &&
        youtubeQuality(stream) != selected.qualityLabel) {
      continue;
    }
    if (selected.isAudioOnly && stream is yt.AudioOnlyStreamInfo) {
      if (stream.container.name.toLowerCase() ==
              selected.container.toLowerCase() &&
          stream.audioCodec == selected.codec) {
        return stream;
      }
    } else if (selected.isVideoOnly && stream is yt.VideoOnlyStreamInfo) {
      if (stream.videoResolution.height == selected.videoHeight &&
          stream.videoResolution.width == selected.videoWidth &&
          stream.container.name == selected.container &&
          stream.videoCodec == selected.codec &&
          (tag != null || youtubeQuality(stream) == selected.qualityLabel)) {
        return stream;
      }
    } else if (!selected.isVideoOnly &&
        !selected.isAudioOnly &&
        stream is yt.MuxedStreamInfo) {
      if (stream.videoResolution.height == selected.videoHeight &&
          stream.videoResolution.width == selected.videoWidth &&
          stream.container.name == selected.container &&
          (tag != null || youtubeQuality(stream) == selected.qualityLabel)) {
        return stream;
      }
    }
    // Audio fallback entities can refer to the progressive stream from which
    // audio is extracted. Preserve that exact itag as well.
    if (selected.isAudioOnly &&
        stream is yt.MuxedStreamInfo &&
        tag == stream.tag) {
      return stream;
    }
  }
  throw StateError(
    'Selected YouTube format ${tag ?? selected.qualityLabel} is no longer available; quality was preserved.',
  );
}

Map<String, String> parseYoutubeXtags(String? xtags) {
  if (xtags == null || xtags.isEmpty) return const {};
  final result = <String, String>{};
  for (final part in xtags.split(':')) {
    final idx = part.indexOf('=');
    if (idx > 0) {
      result[part.substring(0, idx)] = part.substring(idx + 1);
    }
  }
  return result;
}

bool isYoutubeExplicitlyDubbed(yt.StreamInfo stream) {
  final xtags = parseYoutubeXtags(stream.url.queryParameters['xtags']);
  final acont = xtags['acont']?.toLowerCase();
  if (acont != null &&
      (acont.startsWith('dubbed') ||
          acont == 'descriptive' ||
          acont == 'secondary')) {
    return true;
  }
  if (stream is yt.AudioOnlyStreamInfo) {
    final track = stream.audioTrack;
    if (track != null) {
      final displayName = track.displayName.toLowerCase();
      if (displayName.contains('dubbed') ||
          displayName.contains('descriptive')) {
        return true;
      }
      final id = track.id.trim();
      if (id.endsWith('.3') || id.endsWith('.2')) {
        return true;
      }
    }
  }
  return false;
}

bool isYoutubeExplicitlyOriginal(yt.StreamInfo stream) {
  if (isYoutubeExplicitlyDubbed(stream)) return false;
  final xtags = parseYoutubeXtags(stream.url.queryParameters['xtags']);
  if (xtags['acont']?.toLowerCase() == 'original') {
    return true;
  }
  if (stream is yt.AudioOnlyStreamInfo) {
    final track = stream.audioTrack;
    if (track != null) {
      if (track.displayName.toLowerCase().contains('original')) {
        return true;
      }
      if (track.id.trim().endsWith('.4')) {
        return true;
      }
    }
  }
  return false;
}

List<yt.AudioOnlyStreamInfo> selectOriginalYoutubeAudioTracks(
  Iterable<yt.AudioOnlyStreamInfo> streams,
) {
  final all = streams.toList();
  if (all.isEmpty) return all;

  // 1. Prefer explicitly original tracks even if audioIsDefault is false
  //    (YouTube may mark an auto-dubbed track as audioIsDefault == true).
  final explicitOriginal = all.where(isYoutubeExplicitlyOriginal).toList();
  if (explicitOriginal.isNotEmpty) return explicitOriginal;

  // 2. Otherwise prefer non-dubbed tracks (default/untagged first if available).
  final nonDubbed = all.where((s) => !isYoutubeExplicitlyDubbed(s)).toList();
  if (nonDubbed.isNotEmpty) {
    final defaultNonDubbed =
        nonDubbed
            .where((s) => s.audioTrack == null || s.audioTrack!.audioIsDefault)
            .toList();
    return defaultNonDubbed.isNotEmpty ? defaultNonDubbed : nonDubbed;
  }

  // 3. Last resort when every stream is dubbed.
  return all;
}

bool hasYoutubeDubbedDefaultAudio(yt.StreamManifest manifest) {
  var hasOriginal = false;
  var hasDubbed = false;
  var hasDubbedDefault = false;
  for (final stream in manifest.audioOnly) {
    if (isYoutubeExplicitlyOriginal(stream)) {
      hasOriginal = true;
    }
    if (isYoutubeExplicitlyDubbed(stream)) {
      hasDubbed = true;
      if (stream.audioTrack?.audioIsDefault == true) {
        hasDubbedDefault = true;
      }
    }
  }
  return hasDubbedDefault || (hasOriginal && hasDubbed);
}

bool sameYoutubeAudioTrack(
  String? oldTags,
  String? newTags,
  yt.AudioOnlyStreamInfo stream,
) {
  final old = parseYoutubeXtags(oldTags);
  final fresh = parseYoutubeXtags(newTags);

  if (isYoutubeExplicitlyDubbed(stream)) {
    final oldAcont = old['acont'];
    final freshAcont = fresh['acont'];
    final oldLang = old['lang'];
    final freshLang = fresh['lang'];
    return oldAcont != null &&
        oldAcont == freshAcont &&
        oldLang != null &&
        oldLang == freshLang;
  }

  if (oldTags == null && newTags == null) {
    return isYoutubeExplicitlyOriginal(stream) ||
        stream.audioTrack?.audioIsDefault != false;
  }

  if (oldTags == newTags) {
    return true;
  }
  if (newTags == null) return false;
  if (oldTags == null) {
    return fresh['acont'] == 'original' || isYoutubeExplicitlyOriginal(stream);
  }
  return old['lang'] != null &&
      old['lang'] == fresh['lang'] &&
      old['acont'] == fresh['acont'];
}

StreamInfo refreshedYoutubeEntity(yt.StreamInfo stream, StreamInfo selected) =>
    StreamInfo(
      url: stream.url.toString(),
      qualityLabel: selected.qualityLabel,
      codec: selected.codec,
      container: selected.container,
      sizeInBytes: stream.size.totalBytes,
      isAudioOnly: selected.isAudioOnly,
      isVideoOnly: selected.isVideoOnly,
      bitrate: selected.bitrate,
      videoWidth: selected.videoWidth,
      videoHeight: selected.videoHeight,
    );
