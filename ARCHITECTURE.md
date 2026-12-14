# MediaGrab architecture

This document describes the existing application boundaries. Read [AGENTS.md](AGENTS.md) for detailed compatibility rules and [the documentation index](docs/README.md) for task-specific references. The [known limitations](docs/known-limitations.md) explain safeguard rationale and unresolved risks; this overview does not establish new test results.

## Application structure

MediaGrab uses Flutter, manual Riverpod providers, and feature directories with domain, data, and presentation layers where applicable. Production persistence uses JSON and SharedPreferences. Declared database and incoming-share plugins do not imply an implemented database or incoming-share Dart workflow.

| Area | Responsibility |
| --- | --- |
| `lib/main.dart`, `lib/app.dart` | Initialize notifications and providers, configure themes/router, and checkpoint initialized subsystems on background transitions. |
| `lib/shared/widgets/app_startup.dart` | Render the destination immediately, schedule first-frame work, and observe lifecycle changes. Android resources own the launch splash. |
| `lib/features/home/` | URL input, clipboard handling, recent media, and entry into extraction. |
| `lib/features/extractor/` | Source adapters, metadata and stream entities, quality selection, and batch preparation. |
| `lib/features/downloads/` | Settings/connectivity policy, FIFO execution, transport, media processing, output validation, and persistence. |
| `lib/features/library/` | Search/filter/sort projections of registered completed media. |
| `lib/features/player/` | App-scoped local audio/video session, full/mini-player presentation, gestures, playback preferences and native service bridge. |
| `lib/features/settings/` | Persisted preferences, color theme palettes, and per-place vibration feedback (`settings_haptics_v1`). |
| `lib/core/` | Themes, brand artwork, file/URL/storage utilities, and download notifications. |
| `lib/routing/`, `lib/shared/` | Routes, navigation shell, and reusable widgets. |

## Download data flow

```mermaid
flowchart TD
    Input[URL input] --> Factory[Platform detection and ExtractorFactory]
    Factory --> Selection[Metadata and exact StreamInfo selection]
    Selection --> Manager[DownloadManagerNotifier]
    Batch[Reviewed batch selections] --> Helper[enqueueBatchMediaDownloads]
    Helper --> Manager
    Manager --> Engine[DownloadEngine FIFO admission]
    Engine --> Target[Writable output and unique filename]
    Target --> Transfer[Platform transfer]
    Transfer --> Processing[Merge or conversion when required]
    Processing --> Validation[Output validation]
    Validation --> Registry[DownloadRegistry]
    Registry --> Completed[Completed downloads and Library]
    Completed --> Playback[Playback or safe external opening]
```

The manager owns cellular checks, configured directories, and concurrency preferences. The engine owns admission, execution, cancellation, and completion. UI code owns navigation. Every playlist or multi-URL enqueue uses `enqueueBatchMediaDownloads` (3-worker bounded stream resolution, container-compatible companion audio `mp4`→AAC / `webm`→Opus, directory resolution, filename sanitization, and `sourceUrl` preservation).

## Extraction and source extensions

`ExtractorFactory` owns registered `BaseExtractor` adapters (including `streamPlaylist`) and closes them according to the existing client ownership contracts. Manual FutureProvider and StreamProvider families expose metadata, streams, and progressive playlists (`playlistStreamProvider` alongside `playlistProvider`).

YouTube extraction preserves the primary metadata request, official oEmbed fallback, default manifest attempt, manifest deduplication (`_inFlightManifests`), session `_preferVisionOs` fast-path (reset in `clearCache()`), legacy client fallbacks, and maintained VisionOS recovery. Playlist extraction caches bounded results and streams progressively with Innertube `/browse` and `/next` fallbacks (retaining items without `channelId`). Native stream recovery remains available, but does not guarantee recovery from every attestation or access restriction. Exact itag, codec, dimensions, frame rate, and original-language (never auto-dubbed) companion-audio selection must survive recovery.

Facebook and Instagram adapters parse source HTML/JSON and shared social stream representations. New adapters return real muxed, video-only, or audio-only `StreamInfo` entries and use the existing manager, engine, and shared merger. See [platform contribution guidance](CONTRIBUTING.md#adding-support-for-another-platform).

## Queue, cancellation, and restart behavior

Tasks move through queued, downloading, merging/converting, and completed or failed states. Pause releases execution; explicit Resume admits paused work. Retry reuses a failed or cancelled task ID. Runtime concurrency reductions let already-active work finish.

YouTube runs use cancellation tokens and acknowledged writer completion before resume/retry. Generic merge pause/cancel also joins its FFmpeg writer. Failed or paused processing preserves source tracks; successful completion removes them after validation. Generic network and native callback handling still have documented lifecycle risks; see the [known limitations](docs/known-limitations.md).

| Store | Purpose and compatibility boundary |
| --- | --- |
| `mediagrab_download_registry_v1` and `mediagrab_registry.json` | Authoritative completed-media records and documents backup. Existing IDs and fields remain compatible (`originalUrl` retains stream URL; optional `sourceUrl` persists the original video page URL). |
| `mediagrab_download_session_v1` | Selected streams, task state, paths, byte counts, optional `sourceUrl`, companion audio, and native-task checkpoints. |
| `batch_draft_v2` | Batch selections, overrides, inclusion flags, and linked task state. |
| `settings_playback_v1` and `settings_haptics_v1` | Serialized JSON playback preferences and per-action vibration feedback preferences (with corrupt-JSON fallback). |

Restoration hydrates completed registry records, reconnects native jobs, and restores interrupted in-process/queued work paused for explicit Resume. Batch edits debounce and flush on disposal/background transitions. SharedPreferences and lifecycle callbacks cannot guarantee persistence before sudden process death.

## Media processing and validation

The engine uses `MediaMerger` across platforms. `YoutubeMergePlan` keeps its compatible API by delegating to the shared policy. Muxed streams skip merging.

- MP4 can copy compatible AAC only when probing verifies start differences within 50 ms and duration differences within 250 ms. Missing or invalid timing uses audio resampling.
- WebM uses compatible copy/Opus rather than AAC.
- Processing preserves `-avoid_negative_ts make_zero -shortest`; encoding/repair keeps `aresample=async=1`. Audio filtering is not combined with audio stream copy.
- YouTube keeps video stream copy and strict validation of selected dimensions, frame rate, required tracks, known codecs, duration, and packet-read integrity. A 416 response alone never proves a complete YouTube transfer.
- Generic completion still has weaker legacy validation and transport rules. Do not treat these as equivalent guarantees or copy them into new transport code.

## Storage and presentation

The library reads registered completed media and verifies files without scanning shared storage or silently removing registry history. File deletion must succeed before history is removed.

Output selection physically probes writability and falls back to app documents/MediaGrab when needed. A fallback must reserve a unique name against both files and tasks. External opening uses `openMediaFile` and Android FileProvider; titles use sanitized display names.

The indexed navigation shell contains `/home`, `/downloads`, `/library`, and `/settings`. Details, batch preparation, and player routes sit outside it. New downloads select `/downloads?tab=active`; recent completed-media navigation selects `/downloads?tab=completed`. Completed audio and video use the in-app player with URI-encoded file path and title. Playback-only entry adapters snapshot the current visible list into an immutable queue. Explicit external opening still uses `openMediaFile`.

Ordinary widgets use semantic theme colors. System/light/dark, Modern Blue default with 8 curated palettes (neutral surfaces/text/borders locked across palettes when `dynamicScheme == null`), optional wallpaper colors (`dynamicColors` defaults to `false`), and true-black AMOLED remain supported. Downloads and Library surface each item's stored original video URL (`http`/`https` only) with Copy and Open actions. Native Android resources own the single launch splash; `HeroBackground` and `HeroWavePalette` own the current Flutter brand artwork.

## Android background execution

`DownloadNotificationService` serializes actual notification-plugin foreground-service starts/stops while tasks change. The `mediagrab_downloads` channel, notification-plugin service, WorkManager `SystemForegroundService` dataSync declaration, and foreground-service permissions are all required.

A notification alone does not promote the process. Background-start restrictions, dataSync time budgets, force-stop, and OEM process termination still apply. Plugin 18.0.1 lacks a timeout override; Dart/FFmpeg work has no guaranteed process-death continuation.

Compile SDK is configured as 37. The maintenance build recorded minSdk 24 and targetSdk 36 from the merged manifest; recheck generated manifests after toolchain changes rather than assuming old values. Release currently uses debug signing. Exact toolchain versions, commands, and unresolved risks are maintained in [AGENTS.md](AGENTS.md).

## Playback ownership

`PlaybackManager` is app-scoped, independent of the `/player` route. Full player,
mini-player and system controls share its session. Queue changes and Close use
serialized operations and generation guards; rapid seeks coalesce against the
last requested position. Closing releases playback; leaving the full player
minimizes unless automatic mini-player is disabled.

On Android, `PlaybackService` owns one Media3 ExoPlayer, an optional media
session, and `AudioManager.STREAM_MUSIC` system-volume synchronization
(`VOLUME_CHANGED_ACTION`). `PlaybackBridge` binds Flutter commands/events and a
SurfaceProducer texture without owning the player's lifetime. Its separate
`mediaPlayback` foreground service/channel never substitutes for either download
dataSync service. Audio-only/background playback disables video tracks and
detaches the surface; foreground/PiP reattaches it to the same player. The full
player uses a 56dp direct pan/tap red scrub bar and threshold/flick haptic
feedback on swipe-down minimize. Sleep deadlines use native elapsed realtime.
Playback and vibration preferences live under `settings_playback_v1` and
`settings_haptics_v1`; completed records, download sessions and batch drafts
retain their backward-compatible formats.

The existing video_player package remains the portable/test adapter and is still
used by diagnostic probes. There is no iOS runner; native iOS playback features
are not delivered by the Android integration. See [Playback](docs/playback.md)
for controls, preference policy and verification boundaries.
