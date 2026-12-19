import '../../dpad/dpad_traversal.dart';
import '../../dpad/focus_navigation_intent.dart';
import 'dart:io';
import 'dart:async';
import 'dart:math' as math;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart' as mk;
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';

import 'package:zplay/models/movie/video.dart';
import 'package:zplay/models/movie/movie_detail.dart';
import 'package:zplay/models/subtitle/subtitle_model.dart';
import 'package:zplay/services/subtitles/subtitle_service.dart';
import 'package:zplay/services/subtitles/subtitle_parser.dart';

import '../../models/stream/stream_model.dart';
import '../../services/continue_watching/continue_watching_service.dart';
import '../../services/debrid/debrid_service.dart';
import '../../services/debrid/debrid_rejection_store.dart';
import '../../services/debrid/debrid_key_health.dart';
import '../../services/debrid/debrid_preflight.dart';
import '../../services/debrid/models/debrid_error.dart';
import '../../services/addon/addon_clip_flag.dart';
import '../../services/addon/addon_manager.dart';
import '../../services/stream/notice_clip.dart';
import '../../services/layout/form_factor.dart';
import '../../services/player/source_swap_policy.dart';
import '../../services/scraper/provider_health.dart';
import '../../services/stream/best_source_finder.dart';
import '../../services/stream/first_hit_search.dart';
import '../../services/player/seek_burst.dart';
import '../../services/player/subtitle_timing_memory.dart';
import '../../services/player/up_next_logic.dart';
import '../../services/player/chapter_markers.dart';
import '../../services/player/mpv_chapter_reader.dart';
import '../../models/player/player_chapter.dart';
import '../../services/playback/autoplay_settings.dart';
import '../../services/playback/last_source.dart';
import '../../widgets/player/player_up_next_card.dart';
import '../../services/stream/stream_service.dart';
import '../../services/stream/torrent_stream_service.dart';
import '../../services/theme/design_tokens.dart';
import '../../services/theme/glass_settings.dart';
import '../../services/trakt/trakt_service.dart';
import '../../services/simkl/simkl_service.dart';
import '../../services/player/player_settings.dart';
import '../../services/player/video_panel_metrics.dart';
import '../../services/player/engine/engine_selector.dart';
import '../../services/player/engine/exo_player_engine.dart';
import '../../services/storage/app_image_cache.dart';
// The torrent engine has an unrelated `EngineState` of its own, and both arrive
// through unprefixed imports, so the playback one is under a prefix rather than
// the other one being renamed.
import '../../services/player/engine/video_engine.dart' as ve;
import '../../services/diagnostics/crash_breadcrumbs.dart';
import '../../services/diagnostics/diagnostics_export.dart';
import '../../services/discord/discord_rpc_service.dart';

import '../../widgets/player/player_chrome_fade.dart';
import '../../widgets/player/player_glass.dart';
import '../../widgets/player/player_loading_overlay.dart';
import '../../widgets/player/torrent_first_run_notice.dart';
import '../../widgets/player/player_remote_keys.dart';
import '../../widgets/player/player_touch_gesture.dart';
import '../../widgets/player/player_top_bar.dart';
import '../../widgets/player/player_transport.dart';
import '../../widgets/player/player_panel.dart';
import '../../widgets/player/player_panel_controller.dart';
import '../../widgets/player/player_speed_menu.dart';
import '../../services/window/window_service.dart';
import '../../models/player/skip_segment_model.dart';
import '../../services/player/skip_segments_service.dart';
import '../../widgets/player/player_aspect_menu.dart';
import '../../widgets/player/player_audio_menu.dart';
import '../../widgets/player/player_subtitle_menu.dart';
import '../../widgets/player/player_sub_style_modal.dart';
import '../../widgets/player/player_skip_button.dart';
import '../../widgets/player/player_episodes_panel.dart';
import '../../widgets/player/player_sources_panel.dart';
import 'watch_screen.dart';
import '../../widgets/player/player_volume_control.dart';
import '../../widgets/player/sub_sync_bar.dart';
import '../../widgets/player/text_sync_overlay.dart';
import '../../models/download/download_task_model.dart';
import '../../services/download/download_service.dart';
import '../../utils/download/download_path_helper.dart';
import '../../utils/security/log_redaction.dart';

class _PlayerDismissIntent extends Intent {
  const _PlayerDismissIntent();
}

class PlayerScreen extends StatefulWidget {
  final StreamSource source;
  final String title;
  final String? backdropUrl;
  final String? logoUrl;
  final MovieDetail? detail;
  final Video? episode;
  final Duration? initialPosition;
  final List<SubtitleVariant>? initialSubtitles;

  /// Ranked alternatives behind [source], which the player walks when an
  /// attempt fails.
  ///
  /// The continue-watching resume path hands over its whole ranking, and
  /// watch_screen hands over the ranked remainder behind the source the user
  /// tapped. Null or a single entry means there is nothing to walk: no chain,
  /// no extra timer and no notice. See
  /// [_PlayerScreenState._advanceResumeChain].
  final List<StreamSource>? alternatives;

  /// The quick-play search that chose [source], kept alive so the player can
  /// ask it for another source when this one fails, stalls or never starts.
  ///
  /// Null when the source was picked from a list: that path walks
  /// [alternatives] through the resume chain instead. Owned and disposed by
  /// the player once handed over.
  final FirstHitSearch? firstHitSearch;

  const PlayerScreen({
    super.key,
    required this.source,
    required this.title,
    this.backdropUrl,
    this.logoUrl,
    this.detail,
    this.episode,
    this.initialPosition,
    this.initialSubtitles,
    this.alternatives,
    this.firstHitSearch,
  });

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late final Player _player = Player(
    configuration: PlayerSettings.getMediaKitPlayerConfiguration(),
  );
  late final mk.VideoController _videoController = mk.VideoController(
    _player,
    configuration: PlayerSettings.getVideoControllerConfiguration(),
  );

  final List<StreamSubscription> _subscriptions = [];

  // ── Engine wiring ─────────────────────────────────────────────────────────
  //
  // Media3 is the shipped engine for mainstream sources; see
  // [PlayerSettings.playbackEngine] for why. [_player] and [_videoController]
  // are built eagerly either way and the mpv path is untouched: when Media3
  // drives, [_player] is simply never opened.

  /// The policy every source goes through. Torrents and live streams stay on
  /// mpv, which is a property of the source rather than of the device.
  static const EngineSelector _engineSelector = EngineSelector();

  /// The engine actually driving playback, or null while mpv is.
  ve.VideoEngine? _engine;

  StreamSubscription<ve.EngineState>? _engineSubscription;

  /// The track lists the menus were last built from, so a position tick does
  /// not rebuild them. `EngineState.copyWith` hands the same list instances
  /// back for every other field, so identity is the test.
  List<ve.EngineTrack>? _pushedAudioTracks;
  List<ve.EngineTrack>? _pushedSubtitleTracks;

  /// Whether Media3 may take a source this session.
  ///
  /// The user's setting AND the platform, latched. It drops to false for the
  /// rest of the session the first time Media3 refuses a source, so one URL it
  /// cannot open does not send every later source - a torrent included - down
  /// the engine that just failed.
  bool _useExoPlayer = exoPlayerAvailable(
    setting: PlayerSettings.playbackEngine.value,
    isSupported: ExoPlayerEngine.isSupported,
  );

  /// The Media3 engine, when it is the one driving. The widget tree and the
  /// open path both need the concrete type: the surface is a widget only the
  /// Media3 engine knows how to build.
  ExoPlayerEngine? get _exoEngine {
    final ve.VideoEngine? engine = _engine;
    return engine is ExoPlayerEngine ? engine : null;
  }

  // The state the UI reads. mpv keeps it on [_player], Media3 on the engine,
  // and these are the only places that know which is which - otherwise every
  // widget that reads a position or a frame size would carry the question.
  Duration get _positionValue =>
      _engine?.state.position ?? _player.state.position;
  Duration get _durationValue =>
      _engine?.state.duration ?? _player.state.duration;
  bool get _isPlayingValue => _engine?.state.playing ?? _player.state.playing;
  double get _rateValue => _engine?.state.rate ?? _player.state.rate;

  /// The *decoded* frame size, or null until a frame has arrived.
  ///
  /// null is load-bearing rather than "unknown": the no-video watchdog reads
  /// it as decoding-without-rendering, which is the failure it exists to
  /// catch, and a zero would collapse that into the "no frame size reported
  /// yet" case the same watchdog has to tolerate.
  int? get _decodedWidth {
    final ve.VideoEngine? engine = _engine;
    return engine != null ? engine.state.decodedWidth : _player.state.width;
  }

  int? get _decodedHeight {
    final ve.VideoEngine? engine = _engine;
    return engine != null ? engine.state.decodedHeight : _player.state.height;
  }

  /// The audio and subtitle tracks the engine is offering, in its vocabulary.
  /// Empty under mpv, whose lists arrive as `mk.Tracks` instead.
  List<ve.EngineTrack> get _audioTracksValue =>
      _engine?.state.audioTracks ?? const <ve.EngineTrack>[];
  List<ve.EngineTrack> get _subtitleTracksValue =>
      _engine?.state.subtitleTracks ?? const <ve.EngineTrack>[];

  /// The container-reported video tracks, which the no-video watchdog reads
  /// precisely because no frame has arrived yet.
  ///
  /// mpv carries the container's own `demux-h` per video track; Media3 reports
  /// the same number as `EngineTrack.height`. The watchdog needs one shape, so
  /// the mpv one is converted here rather than inside the rule.
  List<ve.EngineTrack> get _containerVideoTracks {
    final ve.VideoEngine? engine = _engine;
    if (engine != null) return engine.state.videoTracks;
    return _player.state.tracks.video
        .map(
          (VideoTrack track) => ve.EngineTrack(
            id: int.tryParse(track.id) ?? 0,
            title: track.title ?? 'Video ${track.id}',
            width: track.w,
            height: track.h,
          ),
        )
        .toList(growable: false);
  }

  // ── Playback, routed to whichever engine is driving ───────────────────────
  //
  // Every control, every seek and every rate change goes through one of these.
  // Volume is the only one whose units differ: mpv's `setVolume` is 0-100 and
  // Media3's player volume is 0-1.

  void _requestPlay() => _engine?.play() ?? _player.play();

  void _requestPause() => _engine?.pause() ?? _player.pause();

  void _requestPlayOrPause() => _engine?.playOrPause() ?? _player.playOrPause();

  Future<void> _requestStop() => _engine?.stop() ?? _player.stop();

  /// A seek from a key, a tap or the bar: a run of them reaches the engine as one seek where
  /// the run ended ([SeekBurst]), the first going at once.
  void _requestSeek(Duration position) => _seekBurst.request(position);

  late final SeekBurst _seekBurst = SeekBurst(_engineSeek);

  void _engineSeek(Duration position) {
    if (!mounted) return;
    _engine?.seek(position) ?? _player.seek(position);
  }

  void _requestSetRate(double rate) =>
      _engine?.setRate(rate) ?? _player.setRate(rate);

  /// The 0-100 → 0-1 conversion the two engines disagree about: mpv's
  /// `setVolume` is a percentage and `volume-max` is raised to 250 to match
  /// the HUD's slider, while Media3's player volume is a plain 0-1 float.
  void _requestVolume(double fraction) =>
      _engine?.setVolume(fraction) ?? _player.setVolume(fraction * 100.0);

  /// Picks an audio track by menu index.
  ///
  /// `aid` is how mpv is told, and the engine API has no equivalent: Media3
  /// selects by track id, so the same number is looked up in the list the
  /// engine published.
  void _requestAudioTrack(int index) {
    final ve.VideoEngine? engine = _engine;
    if (engine == null) {
      final matching = _player.state.tracks.audio.firstWhere(
        (AudioTrack t) => t.id == index.toString(),
        orElse: () => AudioTrack(index.toString(), null, null),
      );
      _player.setAudioTrack(matching);
      final dynamic platform = _player.platform as dynamic;
      platform?.setProperty('aid', index.toString());
      return;
    }
    final ve.EngineTrack? match = _audioTracksValue
        .where((ve.EngineTrack track) => track.id == index)
        .firstOrNull;
    engine.setAudioTrack(
      match ?? ve.EngineTrack(id: index, title: 'Audio $index'),
    );
  }

  /// Selects one of the container's own subtitle tracks.
  void _requestEmbeddedSubtitle(int index, {String? title, String? language}) {
    final ve.VideoEngine? engine = _engine;
    if (engine != null) {
      final ve.EngineTrack? match = _subtitleTracksValue
          .where((ve.EngineTrack track) => track.id == index)
          .firstOrNull;
      engine.setSubtitleTrack(
        match ??
            ve.EngineTrack(
              id: index,
              title: title ?? 'Subtitle $index',
              language: language,
            ),
      );
      return;
    }
    _player.setSubtitleTrack(SubtitleTrack(index.toString(), title, language));
  }

  /// Turns subtitles off.
  void _requestNoSubtitle() {
    final ve.VideoEngine? engine = _engine;
    if (engine == null) {
      _player.setSubtitleTrack(SubtitleTrack.no());
      return;
    }
    engine.setSubtitleTrack(null);
  }

  /// Attaches a downloaded sidecar subtitle file.
  ///
  /// mpv takes a file URI as a track. [ve.VideoEngine.setSubtitleTrack] can only
  /// select a track the container already advertised - there is no way to hand
  /// Media3 a sidecar file - so on that engine this says so rather than
  /// loading a file nothing would ever read.
  void _requestExternalSubtitle(String uri, {String? title}) {
    final ve.VideoEngine? engine = _engine;
    if (engine != null) {
      debugPrint(
        '[PlayerScreen] External subtitles are unavailable on ${engine.debugName}.',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'External subtitle files need the mpv engine. '
              'Pick an embedded track instead.',
            ),
            duration: Duration(seconds: 3),
          ),
        );
      }
      return;
    }
    _player.setSubtitleTrack(SubtitleTrack.uri(uri, title: title));
  }

  // ── State the UI reads, written through one path per field ────────────────
  //
  // mpv pushes each of these on its own stream and Media3 pushes one snapshot,
  // so both land in the same place. One writer per field means the two
  // engines cannot disagree about what the screen believes.

  void _setPlaying(bool playing) {
    if (playing) {
      _playbackStartedAt ??= DateTime.now();
    }
    if (mounted) {
      setState(() => _isPlaying = playing);
      _updateDiscordRpc(isPaused: !playing);
    }
  }

  void _setPosition(Duration pos) {
    if (!_sourceStarted &&
        (_isPlaying || _isPlayingValue) &&
        pos > _positionAtStreamOpen + const Duration(seconds: 1)) {
      _markSourceStarted();
    }
    _position = pos;
    _positionNotifier.value = pos;
    _seekBurst.positionAt(pos);
    _onPlaybackTick(pos);
  }

  void _setDuration(Duration dur) {
    if (mounted) {
      final bool firstKnown = durationFirstKnown(_duration, dur);
      setState(() => _duration = dur);
      if (!_clipDurationHandled && _durationLooksLikeClip(dur)) {
        _clipDurationHandled = true;
        _handleNoticeClip();
        return;
      }
      _updateDiscordRpc();
      if (firstKnown) {
        _loadMpvChapters();
        _rebuildChapters();
      }
    }
  }

  /// Reads the container's chapters from mpv. Media3 has none (see the 3d
  /// plan), so this is a no-op there. Any failure leaves the rail empty.
  Future<void> _loadMpvChapters() async {
    if (_engine != null) return;
    final int epoch = _chapterEpoch;
    final String? url = _activeStreamUrl;
    try {
      final dynamic platform = _player.platform;
      final reader = MpvChapterReader(
        (name) async => (await platform.getProperty(name)).toString(),
      );
      final raw = await reader.read();
      if (!mounted ||
          !chapterReadStillValid(epoch, url, _chapterEpoch, _activeStreamUrl)) {
        return;
      }
      _rawChapters = raw;
      _rebuildChapters();
    } catch (e) {
      debugPrint('[PlayerScreen] chapters unavailable: $e');
    }
  }

  /// Recomputes the rail ticks and chapter-derived skips from the raw chapters,
  /// the IntroDB segments and the duration. IntroDB always wins.
  void _rebuildChapters() {
    if (!mounted) return;
    try {
      final plan = buildChapterPlan(
        raw: _rawChapters,
        dbSegments: _dbSegments,
        duration: _duration,
        isLive: _currentSource.behaviorHints?['isLive'] == true,
      );
      final merged = [..._dbSegments, ...plan.derivedSegments]
        ..sort((a, b) => (a.startMs ?? 0).compareTo(b.startMs ?? 0));
      setState(() {
        _railChapters = plan.rail;
        _skipSegments = merged;
      });
    } catch (e) {
      debugPrint('[PlayerScreen] chapter rebuild failed: $e');
    }
  }

  void _setBuffered(Duration? buf) {
    _bufferNotifier.value = buf;
  }

  /// Latches a sustained `buffering` into the "not responding" overlay.
  ///
  /// Sustained buffering is the latched runtime signal for a stream that is
  /// not delivering data, and nothing else times it. The frame watchdog's
  /// conditions all require a missing first frame AND a zero video width, so
  /// a stream that latches buffering with a known width slips through every
  /// guard and sits there indefinitely. Time the false->true edge instead.
  void _onBufferingChanged(bool isBuffering) {
    if (_wasBuffering && !isBuffering) {
      try {
        // `video-sync` is a libmpv property, so the resync only happens on the
        // mpv path. Media3 keeps its own clock and has no knob to nudge.
        if (_engine == null) {
          final np = _player.platform as dynamic;
          np.setProperty('video-sync', 'audio');
        }
      } catch (_) {}
    }
    if (isBuffering && !_wasBuffering) {
      _bufferingStallTimer?.cancel();
      _bufferingStallTimer = Timer(_bufferingStallTimeout, () {
        if (!mounted || _hasReceivedFirstVideoFrame || _streamStalled) return;
        CrashBreadcrumbs.stream('buffering.stall', title: _currentTitle);
        setState(() {
          _isLoading = true;
          _streamStalled = true;
          _statusMessage =
              'This stream is not responding - the source may be expired.';
        });
      });
      if (widget.firstHitSearch != null &&
          _sourceStarted &&
          !_pausedByUser) {
        _stallSwapTimer?.cancel();
        _stallSwapTimer = Timer(
          SourceSwapPolicy.stallTimeout,
          _onStallSwapElapsed,
        );
      }
    } else if (!isBuffering && _wasBuffering) {
      _bufferingStallTimer?.cancel();
      _bufferingStallTimer = null;
      _stallSwapTimer?.cancel();
      _stallSwapTimer = null;
    }
    _wasBuffering = isBuffering;
  }

  /// The first decoded frame of a stream, from either engine.
  ///
  /// VideoController.waitUntilFirstFrameRendered is backed by a single
  /// Completer that is created once per controller and never reset, so after
  /// the first stream it is already complete: re-registering on it marked
  /// frames as received the instant a NEW stream started, which made every
  /// stall condition unsatisfiable and permanently disabled the watchdog for
  /// the second and later streams - exactly the path taken when the user
  /// follows the app's own "Choose another source" advice. The decoded frame
  /// size arrives per stream instead, and _initStream resets the flag each
  /// time.
  void _onDecodedFrameSize(int? width) {
    if (!mounted || _hasReceivedFirstVideoFrame) return;
    if (width != null && width > 0) {
      _markSourceStarted();
      _hasReceivedFirstVideoFrame = true;
      debugPrint(
        '[PlayerWatchdog] Video parameters received (${width}px wide).',
      );
      _clearStallOverlay();
      // The automatic search screen is gated on this flag, and nothing else
      // repaints once the player has left its loading state: without this
      // the screen would stay up over playing video.
      setState(() {});
    }
  }

  // ── Media3 lifecycle ──────────────────────────────────────────────────────

  /// Opens [request] and reports whether Media3 took it.
  ///
  /// The refusal path is why this is one function rather than a ternary at
  /// each of the four open sites: Media3 throws [EngineUnsupported] for a
  /// source it cannot handle, and mpv reopens the same URL in the same tick.
  /// A wrong first guess is a hiccup rather than a failure - but it is not
  /// the answer we want, so the session latches mpv and everything after it
  /// goes straight there.
  ///
  /// [applyPreOpen] is false only for the refused-seek reopen, which re-opens
  /// a stream that is already open and whose properties were already written.
  Future<bool> _openSource(
    ve.EngineRequest request, {
    bool applyPreOpen = true,
  }) async {
    if (_useExoPlayer) {
      final EngineChoice choice = _engineSelector.choose(request);
      if (choice.useExoPlayer) {
        try {
          final ExoPlayerEngine engine = ExoPlayerEngine();
          await _detachEngine();
          // Rebuild before the open: the surface this state mounts is the one
          // the frames are written into, so the platform view has to be on
          // screen before Media3 is asked to decode into it. `await` the frame
          // so the two really are in that order.
          _attachEngine(engine);
          await engine.open(request);
          CrashBreadcrumbs.stream(
            'engine',
            title: _currentTitle,
            addon: 'media3: ${choice.reason}',
          );
          return true;
        } on ve.EngineUnsupported catch (unsupported) {
          debugPrint(
            '[PlayerScreen] Media3 refused this source (${unsupported.reason}); '
            'mpv takes it from here.',
          );
          CrashBreadcrumbs.stream(
            'engine.fallback',
            title: _currentTitle,
            addon: unsupported.reason,
          );
          // Latched for the session, and the widget tree is rebuilt for it:
          // the surface has to come back down to the mpv texture, or the video
          // would be decoding into a platform view nothing is listening to.
          _useExoPlayer = false;
          await _detachEngine();
        }
      } else {
        debugPrint('[PlayerScreen] Staying on mpv: ${choice.reason}');
      }
    }
    await _openOnMpv(request, applyPreOpen: applyPreOpen);
    return false;
  }

  /// Makes [engine] the live one and rebuilds so the surface follows.
  ///
  /// The rebuild is awaited on the way in and dropped on the way out. Waiting
  /// for it is the whole reason the surface is mounted before the load: a
  /// `SurfaceView` that appears after the first frames are already queued is
  /// the black-screen deadlock the mpv side has the "always mounted" comment
  /// about. The fallback path must not wait - mpv is already playing into its
  /// own texture, and a second frame of latency there buys nothing.
  void _attachEngine(ExoPlayerEngine engine) {
    _engine = engine;
    _engineSubscription = engine.events.listen(_onEngineState);
    if (!mounted) return;
    setState(() {});
  }

  /// The mpv open, unchanged: the pre-open property writes, the native
  /// referrer/user-agent pair, and `open(play: true)`.
  Future<void> _openOnMpv(
    ve.EngineRequest request, {
    bool applyPreOpen = true,
  }) async {
    if (applyPreOpen) {
      await PlayerSettings.applyPreOpenProperties(
        _player,
        isLive: request.isLive,
        isTorrent: request.isTorrent,
      );
    }
    if (!request.isTorrent) {
      try {
        final dynamic platform = _player.platform;
        if (platform != null) {
          final referer =
              request.headers['Referer'] ?? request.headers['referer'];
          if (referer != null && referer.isNotEmpty) {
            await platform.setProperty('referrer', referer);
          }
          final ua =
              request.headers['User-Agent'] ?? request.headers['user-agent'];
          if (ua != null && ua.isNotEmpty) {
            await platform.setProperty('user-agent', ua);
          }
        }
      } catch (e) {
        debugPrint('[PlayerScreen] Warning setting native header properties: $e');
      }
    }
    await _player.open(
      Media(
        request.url,
        httpHeaders: request.headers.isEmpty ? null : request.headers,
        start: request.start == Duration.zero ? null : request.start,
      ),
      play: true,
    );
  }

  /// Mirrors a [ve.EngineState] onto the fields the mpv streams write, so
  /// nothing above this line knows which engine is live.
  void _onEngineState(ve.EngineState state) {
    if (!mounted) return;
    if (state.playing != _isPlaying) _setPlaying(state.playing);
    _setPosition(state.position);
    _setDuration(state.duration);
    _setBuffered(state.buffer);
    _onBufferingChanged(state.buffering);
    _onDecodedFrameSize(state.decodedWidth);
    // Media3 publishes no container parameters, so the decoded size is the
    // earliest honest reading of what the panel is being asked to scale.
    _maybeShowUpscaleAdvisory(
      state.decodedWidth ?? 0,
      state.decodedHeight ?? 0,
    );
    final ve.EngineTrack? activeAudio = state.activeAudioTrack;
    if (activeAudio != null && activeAudio.id != _selectedAudioTrackIndex) {
      setState(() => _selectedAudioTrackIndex = activeAudio.id);
    }
    if (!identical(state.audioTracks, _pushedAudioTracks) ||
        !identical(state.subtitleTracks, _pushedSubtitleTracks)) {
      _pushedAudioTracks = state.audioTracks;
      _pushedSubtitleTracks = state.subtitleTracks;
      _updateMediaTracksFromEngine(state);
    }
    if (state.ready == ve.EngineReadyState.ended) _savePlaybackProgress();
    if (state.ready == ve.EngineReadyState.error) _onEngineError();
  }

  /// The engine's track lists, in the shape the menus take.
  ///
  /// The same list-building the mpv path does, minus the channel count: no
  /// `EngineTrack` carries one, so those entries simply do not show "5.1" and
  /// nothing about the choice is lost.
  void _updateMediaTracksFromEngine(ve.EngineState state) {
    if (!mounted) return;
    final List<PlayerAudioTrack> audio = <PlayerAudioTrack>[
      for (final ve.EngineTrack track in state.audioTracks)
        PlayerAudioTrack(
          index: track.id,
          title: track.title,
          language: track.language,
        ),
    ];
    final List<PlayerEmbeddedSubtitle> subtitles = <PlayerEmbeddedSubtitle>[
      for (final ve.EngineTrack track in state.subtitleTracks)
        PlayerEmbeddedSubtitle(
          index: track.id,
          title: track.title,
          language: track.language,
        ),
    ];
    final int activeIdx =
        state.activeAudioTrack?.id ?? (audio.isEmpty ? 0 : audio.first.index);
    setState(() {
      _audioTracks = audio;
      _embeddedSubtitles = subtitles;
      if (_selectedAudioTrackIndex == 0 && audio.isNotEmpty) {
        _selectedAudioTrackIndex = activeIdx;
      }
    });
  }

  /// Media3 reports a failure as a ready state with no text, so none of the
  /// mpv classifiers below can say anything useful about it. It goes straight
  /// to the terminal handling instead of being silently swallowed.
  void _onEngineError() {
    if (!mounted) return;
    CrashBreadcrumbs.error(
      'Media3 reported a playback error',
      context: 'PlayerScreen.playback $_currentTitle',
    );
    _reportPlaybackFailure('Playback error on the Media3 engine');
  }

  /// Drops the Media3 engine and releases the native player behind it.
  ///
  /// The field is cleared and the tree rebuilt before the first await, so a
  /// synchronous [dispose] can call this and be done and a fallback can put
  /// the mpv texture back on screen immediately rather than after the native
  /// release has finished.
  /// [rebuild] is false only from [dispose], where the element is being torn
  /// down and a rebuild is the one thing that must not happen.
  Future<void> _detachEngine({bool rebuild = true}) async {
    final ExoPlayerEngine? engine = _exoEngine;
    if (engine == null) return;
    _engine = null;
    _pushedAudioTracks = null;
    _pushedSubtitleTracks = null;
    final StreamSubscription<ve.EngineState>? subscription =
        _engineSubscription;
    _engineSubscription = null;
    if (rebuild && mounted) setState(() {});
    await subscription?.cancel();
    await engine.dispose();
  }

  final ValueNotifier<Duration> _positionNotifier = ValueNotifier<Duration>(
    Duration.zero,
  );
  final ValueNotifier<Duration?> _bufferNotifier = ValueNotifier<Duration?>(
    null,
  );

  bool _isLoading = true;
  bool _isPlaying = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  // Error-clip safety net: set per opened stream, see [_durationLooksLikeClip].
  bool _clipDurationHandled = false;
  bool _streamIsLive = false;
  bool _streamIsLocal = false;
  bool _wasBuffering = false;
  String _statusMessage = 'Initializing...';
  bool _showControls = true;
  bool _isHoveringUI = false;

  /// A drag or tap on the seek rail is in progress; it holds the chrome up.
  bool _isScrubbing = false;

  /// The dock's laid-out height, read after each frame it builds in, so the
  /// skip button clears it at any text scale. Null until first measured.
  double? _dockHeight;

  /// Owns the player's shortcuts. [FocusNode.hasPrimaryFocus] on it means no HUD
  /// control holds focus, which is exactly when the shortcuts apply.
  ///
  /// On a television it is also marked [FocusNode.skipTraversal], because a node
  /// whose rect is the whole screen is a dead end for directional traversal: the
  /// search from it looks for a neighbour *outside* its own rectangle and every
  /// control is inside it, so the first arrow press did nothing and focus could
  /// fall back onto it from the transport with the same result. Marking it
  /// skipped keeps it out of the traversal order while still letting it hold
  /// focus and answer shortcuts. This is the same fix, for the same reason, as
  /// `lib/shell/skip_page_shell_focus.dart`.
  // A resting surface of the root D-pad layer: while it holds focus (no HUD control does) the
  // arrows are the player's own - seek, volume, raise the controls - and the layer neither moves
  // focus off it nor draws a ring on it.
  final FocusNode _pageFocusNode = DirectionalShortcutFocusNode(
    consumesDirectionalKeys: (_) => true,
    debugLabel: 'PlayerPage',
  );

  /// The control the HUD hands focus to, so opening the overlay lands on
  /// something a remote can act on. It is the play/pause button: the transport's
  /// primary control, and the one an arrow press from anywhere in the bar can
  /// reach.
  final FocusNode _hudEntryFocusNode = FocusNode(debugLabel: 'PlayerHudEntry');

  /// Anchors the transport bar so [_playerControlHasFocus] can ask whether focus
  /// is inside it.
  ///
  /// A `GlobalKey` rather than a `Focus` wrapper around the transport: wrapping
  /// it would re-indent that whole build for a question worth two lines, and
  /// this is the same answer - the element tree already knows which controls
  /// live under the bar.
  final GlobalKey _transportKey = GlobalKey(
    debugLabel: 'PlayerTransportAnchor',
  );

  /// Anchors the top header bar for the same question [_playerControlHasFocus]
  /// asks of the transport.
  ///
  /// It has to be asked: the remote contract stands its shortcuts down only
  /// while a HUD control holds focus, and the header's controls (Back, Episodes,
  /// Sources, copy-link) were not counted. With the ring on Back, the contract
  /// therefore answered the arrow itself and threw the ring back down to the
  /// transport, so RIGHT never walked the header at all - a series' Episodes and
  /// Sources chips were reachable only by the pointer.
  final GlobalKey _topBarKey = GlobalKey(debugLabel: 'PlayerTopBarAnchor');

  /// Anchors the subtitle style modal so [_playerControlHasFocus] can ask
  /// whether focus is inside it.
  final GlobalKey _activeMenuKey = GlobalKey(
    debugLabel: 'PlayerActiveMenuAnchor',
  );

  /// Anchors the side panel and the subtitle sync bar, for the same question
  /// [_playerControlHasFocus] asks of the transport.
  final GlobalKey _panelKey = GlobalKey(debugLabel: 'PlayerPanelAnchor');
  final GlobalKey _subSyncKey = GlobalKey(debugLabel: 'PlayerSubSyncAnchor');

  /// Anchors the loading/stall overlay so [_playerControlHasFocus] can ask
  /// whether its actions are the ones holding focus.
  final GlobalKey _loadingOverlayKey = GlobalKey(
    debugLabel: 'PlayerLoadingOverlayAnchor',
  );

  /// The action the stalled overlay hands focus to: "Choose another source",
  /// the one that keeps the viewer in the player.
  final FocusNode _stallActionFocusNode = FocusNode(
    debugLabel: 'PlayerStallChooseSource',
  );

  Timer? _hideTimer;
  Timer? _progressSaveTimer;
  DateTime? _lastPointerTimerReset;

  // Frame Watchdog & Automatic Black Screen Recovery State
  Timer? _frameWatchdogTimer;

  /// Guards the pre-open window. See [_startOpenWatchdog].
  Timer? _openWatchdogTimer;

  /// Times a sustained `player.stream.buffering == true`. See the listener in
  /// initState for why the frame watchdog cannot cover this case.
  Timer? _bufferingStallTimer;

  /// How long buffering may stay latched with no frames before it is treated as
  /// a stalled stream. Generous on purpose: a seek or a slow segment legitimately
  /// buffers for a while, and the overlay is cleared automatically the moment
  /// frames arrive.
  static const Duration _bufferingStallTimeout = Duration(seconds: 25);
  bool _hasReceivedFirstVideoFrame = false;

  /// Whether the no-video watchdog has already re-initialised the decoder for
  /// this stream. One decoder recovery per stream: the watchdog ticks every
  /// 500 ms, and a re-init per tick would be a loop.
  bool _decoderRecoveryApplied = false;

  /// Whether the watchdog has already told the viewer that a stream which is
  /// delivering nothing is being waited on. One notice per stream, for the same
  /// reason, and the stream stays in the watchdog's hands afterwards: a source
  /// that half-delivers can turn into the audio-ghosting condition later.
  bool _notDeliveringNoticeShown = false;

  /// Automatic recovery for a resume whose chosen source is dead.
  ///
  /// The resume path probes candidates before picking one, but the probe is
  /// only a heuristic: a provider that refuses range requests but streams fine
  /// over HLS is wrongly rejected, and one that passed minutes ago can be dead
  /// now. Instead of dead-ending on the source picker, a resume that was handed
  /// ranked alternatives walks them.
  Timer? _resumeAdvanceTimer;

  /// How long an auto-advanced attempt may deliver nothing before the chain
  /// moves on. Deliberately short: the resume already waited through a scrape
  /// and a probe, and [_bufferingStallTimeout] is tuned for a source the user
  /// picked themselves.
  static const Duration _resumeAdvanceTimeout = Duration(seconds: 9);

  /// Sources the chain may still open, ranked, the source the player started on
  /// excluded. Empty for every normal play, which is what keeps the chain off
  /// that path entirely.
  List<StreamSource> _resumeQueue = const [];

  /// Attempts made so far, the source the player was opened with included.
  int _resumeAttempts = 0;

  /// Attempts the chain allows, the first one included. Past this the existing
  /// stall overlay and its source panel remain the escape.
  static const int _resumeAdvanceMaxAttempts = 4;

  /// One notice for the whole chain: the user needs to know why the source
  /// changed, not a running commentary per attempt.
  bool _resumeAdvanceNoticeShown = false;

  /// Set once the user takes source choice back, so the search screen stops
  /// speaking for the chain even if an attempt is still settling. Presentation
  /// only: no chain decision reads it, and [_abandonResumeChain] owns it.
  bool _resumeChainAbandoned = false;

  // ── Quick-play fallback ───────────────────────────────────────────────────
  //
  // When the player was opened by quick play, the live [FirstHitSearch] behind
  // it stays owned here. [SourceSwapPolicy] decides whether a source that never
  // starts, stalls, or fails is swapped for the next candidate; everything in
  // this section only carries out those decisions.

  late final SourceSwapPolicy _swapPolicy = SourceSwapPolicy(
    debridKeyOf: _debridKeyForStream,
  );
  Timer? _startTimeoutTimer;
  Timer? _stallSwapTimer;

  /// Bumped on every automatic swap, every manual switch and every abandon, so
  /// an in-flight `search.next()` cannot override a newer decision.
  int _fallbackRun = 0;

  /// Whether the current source has actually delivered playback. Set by the
  /// first decoded frame or by a playhead moving past the open offset.
  bool _sourceStarted = false;

  /// Every source the search has reported so far, for giving up skipped Debrid
  /// streams when a key is found to be expired.
  List<StreamSource> _searchSources = const [];

  /// True once the current attempt's `open()` has settled, meaning it returned
  /// or threw. The chain waits for it: a hung open is [_startOpenWatchdog]'s
  /// case (30s), and advancing in the middle of one would cancel that watchdog
  /// while the second open queued behind the same non-reentrant lock the hung
  /// one still holds.
  bool _openSettled = false;

  /// Paused by the user, tracked separately from [_isPlaying] because a stream
  /// that delivers nothing also reports "not playing", and that one must be
  /// advanced past.
  bool _pausedByUser = false;

  /// Wall-clock instant playback first reported as playing for the current
  /// stream. Used to detect a stream that stalls before its first frame.
  DateTime? _playbackStartedAt;

  /// The title key and source last written to [LastSourceStore], so the
  /// periodic progress save writes it once per stream, not every tick.
  String? _rememberedSourceSig;
  String? _fallbackNoticeText;
  Timer? _fallbackNoticeTimer;

  /// The side panel: which tab is open, and the control to return focus to.
  final PlayerPanelController _panel = PlayerPanelController();

  /// The dock tools a tab can be opened from, so closing it lands back on the
  /// tool even when the opener is gone. Sources has no dock tool.
  final Map<PlayerPanelTab, FocusNode> _panelToolNodes = {
    for (final t in const [
      PlayerPanelTab.episodes,
      PlayerPanelTab.picture,
      PlayerPanelTab.speed,
      PlayerPanelTab.audio,
      PlayerPanelTab.subtitles,
    ])
      t: FocusNode(debugLabel: 'PlayerDockTool.${t.name}'),
  };

  /// The Subtitles pane's Style row; the style modal hands focus back to it.
  final FocusNode _styleRowFocusNode = FocusNode(debugLabel: 'PlayerStyleRow');

  /// The subtitle style modal, a separate overlay above the panel.
  bool _showStyleModal = false;
  DateTime? _styleModalClosedAt;
  bool _showSubSyncBar = false;
  bool _showTextSyncOverlay = false;

  // Platform helper
  /// Android or iOS, but never a television.
  ///
  /// This gates the lock button, and the lock is a tap target with a tap-only
  /// unlock: on a television, where the only input is a remote, pressing it
  /// would leave a screen with no way back. The television player draws its own
  /// lock in the top bar, which a remote can reach.
  bool get _isMobile =>
      !kIsWeb &&
      (Platform.isAndroid || Platform.isIOS) &&
      !FormFactorService.hasRemoteInput;

  // Mobile Lock State
  bool _isLocked = false;
  bool _showUnlockButton = false;
  Timer? _unlockButtonTimer;

  // Visual Brightness & Overlay State (0.0 = pitch black, 1.0 = default 100%, 1.5 = 150% boost)
  double _brightness = 1.0;

  /// The levels hold 1300 ms after a key or a drag movement, and the released
  /// gesture below extends that to 1400 ms so a value the viewer has just
  /// stopped changing does not vanish mid-read.
  final _brightnessHud = _TransientHud<bool>(
    life: const Duration(milliseconds: 1300),
  );

  // Touch & Drag Gesture State
  bool _isDraggingBrightness = false;
  bool _isDraggingVolume = false;
  double _dragStartY = 0.0;
  double _dragStartValue = 0.0;

  /// Whether the finger now moving across the video is adjusting the level, or
  /// only tapping. See [PlayerTouchGesture]: the drag recognizer wins the arena
  /// on a finger that rolls, which used to cost the viewer every tap.
  final PlayerTouchGesture _touch = PlayerTouchGesture();

  // Long-Press 2x Speed State
  bool _isFastForwarding = false;
  double _rateBeforeHold = 1.0;
  bool _wasPausedBeforeHold = false;

  Timer? _volumeSaveDebounceTimer;

  // Playback & Audio State
  late double _volume = PlayerSettings.savedVolume.value;
  double _lastVolumeBeforeMute = 1.0;
  bool _isMuted = false;

  /// Same 1300 ms as brightness, 1400 ms when the drag ends.
  final _volumeHud = _TransientHud<bool>(
    life: const Duration(milliseconds: 1300),
  );
  double _playbackRate = 1.0;
  BoxFit _videoFit = BoxFit.contain;
  List<PlayerAudioTrack> _audioTracks = [];
  int _selectedAudioTrackIndex = 0;
  double _audioDelaySec = 0.0;

  /// The two one-shot toasts hold longer than a level: they carry a name or a
  /// mode the viewer has to read, not a value they are still adjusting.
  final _audioHud = _TransientHud<String>(
    life: const Duration(milliseconds: 1600),
  );
  final _aspectHud = _TransientHud<String>(
    life: const Duration(milliseconds: 1600),
  );

  /// The source-resolution advisory, and the source it was raised for.
  ///
  /// Six seconds: the advisory is a sentence with two numbers in it, and the
  /// viewer reads it while playback continues. [_advisoryShownFor] latches the
  /// source it was raised for, so it appears once per title rather than on
  /// every rebuild, and is re-armed when a new source is opened.
  final _upscaleHud = _TransientHud<bool>(
    life: const Duration(seconds: 6),
  );
  String? _advisoryShownFor;

  /// Raises the advisory when the open source is one the selected mode should
  /// not touch. Called from the video-parameter listener, which is where the
  /// source dimensions first become known.
  void _maybeShowUpscaleAdvisory(int width, int height) {
    if (width <= 0 || height <= 0) return;
    final key = '$width x $height';
    if (_advisoryShownFor == key) return;
    if (_upscaleHud.current == null && _advisoryShownFor == null) {
      _advisoryShownFor = key;
    }
    final advisory = adviseForUpscaling(
      preset: PlayerSettings.anime4kPreset.value,
      sourceWidth: width,
      sourceHeight: height,
      displayWidth: VideoPanelMetrics.width,
      displayHeight: VideoPanelMetrics.height,
    );
    if (advisory != UpscaleAdvisory.notRecommended) return;
    if (_advisoryShownFor != key) return;
    if (!mounted) return;
    _upscaleHud.show(true);
  }

  // Subtitle State
  List<SubtitleLanguageGroup> _subtitleGroups = [];
  List<PlayerEmbeddedSubtitle> _embeddedSubtitles = [];
  int? _selectedEmbeddedSubtitleIndex;
  SubtitleVariant? _currentSubtitleVariant;
  bool _isSubtitleEnabled = false;
  String? _currentSubtitlePath;
  List<SubCue> _currentCues = [];
  SubFormat _currentSubFormat = SubFormat.srt;
  double _subtitleDelayMs = 0;
  final ValueNotifier<double> _subtitleDelayN = ValueNotifier(0);
  double _subtitleScale = 1.0;

  // Skip Segments State (IntroDB)
  List<MediaSkipSegment> _skipSegments = [];
  // IntroDB/service segments alone; _skipSegments is these plus chapter-derived.
  List<MediaSkipSegment> _dbSegments = [];
  List<EngineChapter> _rawChapters = [];
  List<PlayerChapter> _railChapters = [];
  int _chapterEpoch = 0;
  MediaSkipSegment? _activeSkipSegment;
  bool _showSkipButton = false;
  final Set<String> _dismissedSegmentKeys = {};

  // Episodes & Sources Side Panels State
  late StreamSource _currentSource;
  Video? _currentEpisode;
  late String _currentTitle;
  Video? _sourcesEpisode;
  String? _sourcesErrorMessage;

  /// True once the startup-stall detector gives up on the current source. Drives
  /// an actionable "choose another source" overlay instead of a bare spinner, so
  /// the user is never told to pick another source without the means to.
  bool _streamStalled = false;

  /// Whether the stalled overlay is probing the ranked alternatives right now.
  ///
  /// Not folded into [_streamStalled]: a stall is why the overlay is up, and a
  /// search that is cancelled or finds nothing has to leave it up. These two say
  /// what the panel's primary action is doing.
  bool _findingBestSource = false;

  /// The search's own status line (`Testing 4 of 12…`), null when it is not
  /// running.
  String? _findSourceProgress;

  /// Identifies the running search. Every new one bumps it, so a probe batch
  /// that settles after a cancel or a newer search can tell it is stale.
  int _findSourceRun = 0;
  final Map<String, List<StreamSource>> _cachedSourcesByEpisode = {};
  String? _activeStreamUrl;

  /// Headers the active network stream was opened with. The black-screen
  /// watchdog's recovery path must reuse these: several built-in providers
  /// gate their URLs on Referer/Origin and answer 403 without them.
  Map<String, String>? _activeHttpHeaders;

  /// Playback offset the current stream was opened at. The watchdog measures
  /// elapsed playback against this rather than the absolute position, because
  /// on a resume the position already exceeds its 2.5s threshold the instant
  /// playback starts - which fired the fallback before the decoder could
  /// deliver a first frame.
  Duration _positionAtStreamOpen = Duration.zero;

  /// Where the next open() should start. Seeded from the resume offset the
  /// caller passed in, then moved to the live position when the user switches
  /// source, so the new source continues from where the user actually was
  /// instead of re-issuing the original offset (the source that was just
  /// refused may refuse it again, and a mid-playback switch must not rewind).
  /// Null or zero means "open without a start position".
  Duration? _seekTarget;

  // --- Up next (stage 3c) ---------------------------------------------------
  /// The next episode while the card shows.
  Video? _upNext;

  /// Episode id the user cancelled (or that already started advancing).
  String? _upNextDismissedFor;

  /// Bumped by every manual pick, source switch and cancel, so a slower
  /// autoplay resolution cannot override what the user did meanwhile.
  int _nextRun = 0;

  /// Where focus was before the card took it.
  FocusNode? _upNextOpener;

  /// True for a moment after a Back cancelled the card: Android delivers one
  /// press twice, and the second must not pop the player.
  bool _upNextBackGuard = false;
  Timer? _upNextBackGuardTimer;

  Duration? get _creditsStart {
    for (final seg in _skipSegments) {
      if (seg.type.toLowerCase() == 'credits' && seg.startMs != null) {
        return seg.start;
      }
    }
    return null;
  }

  final FocusNode _upNextPlayNode = FocusNode(debugLabel: 'up-next-play');
  final FocusNode _upNextScope = FocusNode(
    debugLabel: 'up-next-scope',
    canRequestFocus: false,
    skipTraversal: true,
  );

  void _evaluateUpNext(Duration pos) {
    if (_isLocked) return;
    final Video? cur = _currentEpisode;
    final List<Video>? videos = widget.detail?.videos;
    final bool inWindow =
        cur != null &&
        upNextWindow(
          position: pos,
          duration: _durationValue,
          creditsStart: _creditsStart,
        );
    final Video? next = inWindow && videos != null
        ? nextEpisodeAfter(videos, cur)
        : null;
    final bool show = shouldShowUpNext(
      isSeries: cur != null && videos != null && videos.isNotEmpty,
      isLive: _currentSource.behaviorHints?['isLive'] == true,
      loading: _isLoading,
      stalled: _streamStalled,
      dismissed: cur != null && _upNextDismissedFor == cur.id,
      inWindow: inWindow,
      hasNext: next != null,
    );
    if (show) {
      if (_upNext == null && mounted) {
        _upNextOpener = FocusManager.instance.primaryFocus;
        setState(() => _upNext = next);
        // The first-focus path only fires while focus is provisional, so a
        // remote has to be handed the card.
        if (FormFactorService.hasRemoteInput && !_overlayIsOpen) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted &&
                _upNext != null &&
                !_overlayIsOpen &&
                _upNextPlayNode.canRequestFocus) {
              Dpad.giveFocus(_upNextPlayNode);
            }
          });
        }
      }
    } else if (_upNext != null && mounted) {
      _hideUpNext();
    }
  }

  bool get _upNextPaused => upNextPaused(
    playing: _isPlaying,
    remaining: _durationValue - _position,
    overlayOpen: _overlayIsOpen,
    loading: _isLoading,
  );

  /// The one way the card goes away. When it held focus, the ring returns to
  /// where it was before (the dock play key as fallback), whatever the cause.
  void _hideUpNext({bool restoreFocus = true}) {
    if (_upNext == null) return;
    final bool held = _upNextScope.hasFocus;
    final FocusNode? opener = _upNextOpener;
    _upNextOpener = null;
    setState(() => _upNext = null);
    if (restoreFocus && held) _restoreFocusAfterPanel(opener, null);
  }

  void _cancelUpNext() {
    if (_upNext == null) return;
    _nextRun++;
    _upNextDismissedFor = _currentEpisode?.id;
    _hideUpNext();
  }

  Future<void> _playNext() async {
    final Video? next = _upNext;
    if (next == null) return;
    final int run = ++_nextRun;
    _upNextDismissedFor = _currentEpisode?.id;
    _hideUpNext();
    _showNotice('Finding the next episode…', sticky: true);
    StreamSource? found;
    try {
      final List<StreamSource> candidates = <StreamSource>[
        ...?_cachedSourcesByEpisode[_sourceCacheKey(next)],
      ];
      if (candidates.length < 2) {
        candidates.addAll(await _scrapeSourcesFor(next));
      }
      if (!mounted || run != _nextRun) {
        _clearNextNotice();
        return;
      }
      final List<StreamSource> prepared = BestSourceFinder.prepare(
        candidates,
        exclude: _currentSource,
      );
      if (prepared.isNotEmpty) {
        found = await BestSourceFinder.find(
          prepared,
          isCancelled: () => !mounted || run != _nextRun,
        );
      }
    } catch (_) {
      found = null;
    }
    if (!mounted || run != _nextRun) {
      _clearNextNotice();
      return;
    }
    _clearNextNotice();
    if (found != null) {
      _playNewSource(found, next);
    } else {
      _onEpisodeChosen(next);
    }
  }

  /// One-shot latch for the reopen-without-seek recovery in
  /// [_recoverFromRefusedSeek], reset on every stream open. A source that
  /// refuses the start seek is retried exactly once, so the recovery can never
  /// loop and the user gets playback from the beginning at worst.
  bool _hasRetriedWithoutSeek = false;

  bool _wasFullscreenBeforeEntering = false;

  @override
  void initState() {
    super.initState();
    _panel.addListener(_onPanelChanged);
    CrashBreadcrumbs.stream('start', title: widget.title);
    // A television drives this screen with a D-pad, so the page node must not be
    // a traversal destination: it covers the whole body, and a search from a node
    // that covers everything finds nothing inside it. See [_pageFocusNode]. A
    // pointer device keeps the node in the order, where it is the focused node
    // that owns the arrow-key shortcuts and no ring is drawn.
    if (FormFactorService.hasRemoteInput) {
      _pageFocusNode.skipTraversal = true;
      // The HUD is open on entry, so hand focus to the transport as soon as the
      // transport is built. The node is not attached yet while the stream is
      // loading, and the request is deferred until it is.
      _focusHudEntry();
    }
    _wasFullscreenBeforeEntering = WindowService.instance.isFullscreen;
    _currentSource = widget.source;
    _currentEpisode = widget.episode;
    _currentTitle = widget.title;
    _seekTarget = widget.initialPosition;
    _volume = PlayerSettings.savedVolume.value;
    _isMuted = _volume == 0;

    // Any play that was handed ranked alternatives walks them once an attempt
    // fails, and every attempt the chain opens carries the original resume
    // offset forward. The watchdog stays a resume only tool, so a manual pick
    // that has not failed yet behaves exactly like a normal play.
    final alternatives = widget.alternatives;
    if (widget.firstHitSearch == null &&
        alternatives != null &&
        alternatives.length > 1) {
      _resumeQueue = _resumeAlternativesAfter(_currentSource, alternatives);
      _resumeAttempts = 1;
    }

    if (widget.initialSubtitles != null &&
        widget.initialSubtitles!.isNotEmpty) {
      _loadSourceSubtitles(widget.initialSubtitles!);
    }
    if (_currentSource.subtitles != null &&
        _currentSource.subtitles!.isNotEmpty) {
      _loadSourceSubtitles(_currentSource.subtitles!);
    }

    WakelockPlus.enable();

    PlayerSettings.changeNotifier.addListener(_onPlayerSettingsChanged);

    _subscriptions.addAll([
      _player.stream.playing.listen(_setPlaying),
      _player.stream.position.listen(_setPosition),
      _player.stream.duration.listen(_setDuration),
      _player.stream.buffer.listen(_setBuffered),
      _player.stream.buffering.listen(_onBufferingChanged),
      // The decoded frame size is the per-stream "video is flowing" signal, and
      // it is the one this file used to read straight off mpv's width stream.
      // See [_onDecodedFrameSize] for why the one-shot first-frame completer
      // cannot be used instead, and why _initStream resets the flag each time.
      _player.stream.width.listen(_onDecodedFrameSize),
      // The upscaling advisory needs the source dimensions on every stream,
      // not only the first: switching source can change resolution, and the
      // panel size is only known after layout, so the first reading can be
      // taken against an unmeasured panel.
      _player.stream.videoParams.listen((params) {
        _maybeShowUpscaleAdvisory(params.w ?? 0, params.h ?? 0);
      }),
      _player.stream.tracks.listen((tracks) {
        _updateMediaTracks(tracks);
      }),
      _player.stream.track.listen((track) {
        if (!mounted) return;
        final aid = track.audio.id;
        final idx = int.tryParse(aid);
        if (idx != null && _selectedAudioTrackIndex != idx) {
          setState(() => _selectedAudioTrackIndex = idx);
        }
      }),
      _player.stream.error.listen((error) {
        _onControllerError(error);
      }),
      _player.stream.completed.listen((completed) {
        if (completed && mounted) {
          _savePlaybackProgress();
        }
      }),
    ]);

    if (widget.firstHitSearch != null) {
      _subscriptions.add(widget.firstHitSearch!.all.listen(_onSearchSources));
    }

    _initStream();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  Future<void> _initStream() async {
    _decoderRecoveryApplied = false;
    _notDeliveringNoticeShown = false;
    _hasReceivedFirstVideoFrame = false;
    _hasRetriedWithoutSeek = false;
    _seekBurst.cancel();
    _openSettled = false;
    _pausedByUser = false;
    _playbackStartedAt = null;
    _startTimeoutTimer?.cancel();
    _startTimeoutTimer = null;
    _stallSwapTimer?.cancel();
    _stallSwapTimer = null;
    _sourceStarted = false;
    _clipDurationHandled = false;
    _streamIsLive = false;
    _streamIsLocal = false;
    if (widget.firstHitSearch != null) {
      _startTimeoutTimer = Timer(
        SourceSwapPolicy.startTimeout,
        _onStartTimeoutElapsed,
      );
    }
    _startOpenWatchdog();
    _armResumeAdvanceWatchdog();
    _bufferingStallTimer?.cancel();
    _bufferingStallTimer = null;
    String? streamUrl;

    if (kDebugMode) {
      debugPrint('[PlayerScreen] Initializing playback:');
      debugPrint('[PlayerScreen]   Title: $_currentTitle');
      debugPrint('[PlayerScreen]   Source Name: ${_currentSource.name}');
      debugPrint('[PlayerScreen]   Addon Name: ${_currentSource.addonName}');
      debugPrint('[PlayerScreen]   Source Title: ${_currentSource.title}');
      debugPrint('[PlayerScreen]   Raw URL: ${redactUrl(_currentSource.url)}');
    }

    try {
      final rawUrl = _currentSource.url;

      // A downloaded file stays on mpv whatever the engine preference says:
      // Media3 would be handed a local path with no headers and no manifest,
      // which is not the case it is on this device to be right about.
      if (rawUrl != null &&
          (File(rawUrl).existsSync() || _currentSource.name == 'Downloaded')) {
        if (kDebugMode) {
          debugPrint(
            '[PlayerScreen] Initializing offline local file playback: $rawUrl',
          );
        }
        _streamIsLocal = true;
        _activeStreamUrl = rawUrl;
        await _openOnMpv(ve.EngineRequest(url: rawUrl));
        await PlayerSettings.applyPostOpenProperties(_player);
        _setSubtitleScale(_subtitleScale);
        _applyVolume(_isMuted ? 0.0 : _volume);
        _startFrameWatchdog();
        if (mounted) setState(() => _isLoading = false);
        return;
      }

      final infoHash = _currentSource.infoHash;
      final isMagnetUrl = rawUrl != null && rawUrl.startsWith('magnet:');
      final isTorrent =
          (infoHash != null && infoHash.isNotEmpty) || isMagnetUrl;

      if (isTorrent) {
        String magnet;
        if (isMagnetUrl) {
          magnet = rawUrl;
        } else {
          magnet = 'magnet:?xt=urn:btih:$infoHash';
          if (_currentSource.sources != null) {
            for (final source in _currentSource.sources!) {
              if (source.startsWith('tracker:')) {
                final trackerUrl = source.replaceFirst('tracker:', '');
                magnet += '&tr=${Uri.encodeComponent(trackerUrl)}';
              }
            }
          }
        }

        final useDebrid = await DebridService().isDebridActiveForStreams();
        // Debrid fetches over HTTP; only the built-in engine shares with peers.
        if (!useDebrid && mounted) {
          unawaited(showTorrentFirstRunNotice(context));
        }
        final seasonNum = _currentEpisode?.season;
        final episodeNum = _currentEpisode?.episode;
        final epTitle = _currentEpisode?.title;

        if (useDebrid) {
          final activeService = await DebridService().getSelectedService();
          if (!mounted) return;
          setState(() => _statusMessage = 'Using $activeService for files...');

          final debridFiles = await DebridService().resolveMagnet(
            magnet: magnet,
            fileIndex: _currentSource.fileIdx,
            filename: _currentTitle,
            season: seasonNum,
            episode: episodeNum,
            episodeTitle: epTitle,
          );

          if (debridFiles.isEmpty || debridFiles.first.downloadUrl.isEmpty) {
            throw Exception('$activeService returned no direct stream links.');
          }

          streamUrl = debridFiles.first.downloadUrl;
          debugPrint(
            '[PlayerScreen] Debrid resolved stream URL: ${redactUrl(streamUrl)}',
          );
        } else {
          if (!mounted) return;
          setState(() => _statusMessage = 'Gathering metadata & peers...');

          streamUrl = await TorrentStreamService().streamTorrent(
            magnet,
            season: seasonNum,
            episode: episodeNum,
            episodeTitle: epTitle,
            fileIdx: _currentSource.fileIdx,
          );
        }
      } else if (rawUrl != null && rawUrl.isNotEmpty) {
        streamUrl = rawUrl;
      } else {
        throw Exception('No valid stream source found.');
      }

      if (streamUrl == null) throw Exception('Stream URL is null');
      // A debrid addon whose key or subscription has lapsed answers with its own
      // "Access denied" clip rather than an error; treat that as the account
      // failure it is, so the search moves on instead of playing the clip.
      final debridTagged = RegExp(
        r'\[(rd|tb|ad|pm|dl)(?=[+\]\s-])',
        caseSensitive: false,
      ).hasMatch('${_currentSource.name ?? ''} ${_currentSource.title ?? ''}');
      // Every other addon http stream gets the same one-request check, since
      // their error clips are not always tagged as debrid.
      final bool debridLike = _currentSource.isDebrid || debridTagged;
      if (debridLike || (!isTorrent && NoticeClip.shouldPreflight(_currentSource))) {
        final PreflightVerdict verdict = await DebridPreflight.check(
          streamUrl,
          headers: PlayerSettings.resolveStreamHeaders(
            streamUrl,
            _currentSource.headers,
          ),
        );
        if (verdict != PreflightVerdict.ok) {
          if (debridLike && verdict == PreflightVerdict.noticeClip) {
            AddonClipFlag.flag(_currentSource);
            throw DebridResolutionException.account(
              service: 'Debrid',
              message: 'Your debrid subscription has expired.',
              detail: 'addon answered with its access-denied clip',
            );
          }
          throw const NoticeClipException();
        }
      }

      final sanitizedUrlStr = streamUrl.contains('::')
          ? streamUrl.replaceAll('::', '%3A%3A')
          : streamUrl;

      // Automatically resolve complete CDN headers (Referer, Origin, User-Agent)
      final playerHeaders = PlayerSettings.resolveStreamHeaders(
        sanitizedUrlStr,
        _currentSource.headers,
      );

      // Also merge any proxyHeaders from behaviorHints if present
      final proxyReqHeaders =
          _currentSource.behaviorHints?['proxyHeaders']?['request'];
      if (proxyReqHeaders is Map) {
        playerHeaders.addAll(Map<String, String>.from(proxyReqHeaders));
      }

      final cleanUri = Uri.parse(sanitizedUrlStr);
      _activeStreamUrl = sanitizedUrlStr;
      debugPrint(
        '[PlayerScreen] Opening direct network stream URL: ${redactUrl(cleanUri.toString())} '
        '(headers: ${playerHeaders.keys})',
      );

      if (!mounted) return;
      final epLabel = _currentEpisode != null
          ? 'S${_currentEpisode!.season ?? 1}:E${_currentEpisode!.episode ?? 1} - ${_currentEpisode!.title.isNotEmpty ? _currentEpisode!.title : "Episode ${_currentEpisode!.episode ?? 1}"}'
          : (widget.detail?.name ?? _currentTitle);
      setState(() => _statusMessage = 'Buffering $epLabel...');

      final lowerClean = sanitizedUrlStr.toLowerCase();
      final bool isLive =
          _currentSource.behaviorHints?['isLive'] == true ||
          _currentSource.addonName.toLowerCase() == 'iptv' ||
          _currentSource.name?.toLowerCase() == 'iptv' ||
          lowerClean.contains('/live/') ||
          lowerClean.contains('/hls/live');

      _streamIsLive = isLive;

      final bool isTorrentStream =
          isTorrent ||
          sanitizedUrlStr.contains(':8090') ||
          sanitizedUrlStr.contains('/stream?link=') ||
          sanitizedUrlStr.contains('/stream?');

      _activeHttpHeaders = isTorrentStream
          ? null
          : Map<String, String>.from(playerHeaders);
      // A zero target opens without a `start` property at all, so a normal play
      // (no resume offset) is unaffected by any of this.
      final Duration? seekTarget =
          (_seekTarget != null && _seekTarget! > Duration.zero)
          ? _seekTarget
          : null;
      _positionAtStreamOpen = seekTarget ?? Duration.zero;

      // Breadcrumbs around open(): there was previously no stream event recorded
      // between "about to open" and playback, so an incident inside the player
      // left no trail at all - which is why a hung open looked like nothing
      // happened.
      CrashBreadcrumbs.stream('open.start', title: _currentTitle);
      final bool usedMedia3 = await _openSource(
        ve.EngineRequest(
          url: cleanUri.toString(),
          headers: isTorrentStream ? const <String, String>{} : playerHeaders,
          start: seekTarget ?? Duration.zero,
          isLive: isLive,
          isTorrent: isTorrentStream,
        ),
      );
      CrashBreadcrumbs.stream('open.ok', title: _currentTitle);
      _cancelOpenWatchdog();
      _openSettled = true;
      // The chain's window now starts from the moment the stream is actually
      // open, which is the baseline the playhead is compared against, so a slow
      // open does not spend the whole window on the scrape and the resolution.
      // _initStream arms it as well, for an open that throws instead.
      _armResumeAdvanceWatchdog();

      // The mpv-only post-open writes: libass styling and the property layer
      // behind it. Media3 renders subtitles itself, so there is nothing here
      // to apply and the engine's own `setSubtitleTrack` calls stand in for it.
      if (!usedMedia3) {
        await PlayerSettings.applyPostOpenProperties(_player);
        _setSubtitleScale(_subtitleScale);
      }

      debugPrint(
        '[PlayerScreen SUCCESS] Player opened media successfully for ${redactUrl(streamUrl)}',
      );

      if (!usedMedia3) _updateMediaTracks(_player.state.tracks);

      if (!mounted) return;
      setState(() {
        _isLoading = false;
      });

      _requestPlay();
      _startFrameWatchdog();
      _startHideControlsTimer();

      // Defer background services until after playback starts
      Future.microtask(() {
        if (!mounted) return;
        _fetchSkipSegments();
        _fetchInitialSubtitles();

        final detail = widget.detail;
        if (detail != null) {
          final isColl = detail.isCollection;
          final targetId =
              (_currentEpisode != null && _currentEpisode!.id.startsWith('tt'))
              ? _currentEpisode!.id
              : (detail.id.startsWith('tt')
                    ? detail.id
                    : (detail.tmdbId ?? detail.id));
          if (targetId.isNotEmpty) {
            final s = isColl ? null : _currentEpisode?.season;
            final e = isColl ? null : _currentEpisode?.episode;
            final initPos = _positionAtStreamOpen.inSeconds;
            final dur = _durationValue.inSeconds;
            final progress = (dur > 0 ? (initPos / dur) * 100.0 : 0.0).clamp(
              0.0,
              100.0,
            );

            TraktService.instance.isAuthenticated().then((authed) {
              if (authed) {
                TraktService.instance.scrobbleStart(
                  targetId,
                  progress,
                  season: s,
                  episode: e,
                );
              }
            });
            SimklService.instance.isAuthenticated().then((authed) {
              if (authed) {
                SimklService.instance.scrobbleStart(
                  targetId,
                  progress,
                  season: s,
                  episode: e,
                );
              }
            });
          }
        }
      });

      _progressSaveTimer?.cancel();
      _progressSaveTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        _savePlaybackProgress();
      });
    } catch (e, stackTrace) {
      _cancelOpenWatchdog();
      // The open is no longer in flight, so the auto-advance chain may judge
      // this attempt rather than leaving the user on its error.
      _openSettled = true;

      // A provider that classified its own failure has already answered whether
      // this source can ever play, so its raw status and body go to the
      // breadcrumbs and only its short message may reach the screen.
      if (e is DebridResolutionException) {
        _handleDebridFailure(e);
        return;
      }
      if (e is NoticeClipException) {
        _handleNoticeClip();
        return;
      }

      final redactedError = redactTextUrls('$e');
      final redactedStack = redactTextUrls('$stackTrace');
      CrashBreadcrumbs.error(
        redactedError,
        context: 'PlayerScreen.initStream $_currentTitle',
      );
      debugPrint(
        '[PlayerScreen ERROR] Failed to initialize stream URL: "${redactUrl(streamUrl)}"',
      );
      debugPrint('[PlayerScreen ERROR] Exception: $redactedError');
      debugPrint('[PlayerScreen ERROR] StackTrace:\n$redactedStack');

      if (!mounted) return;

      if (widget.firstHitSearch != null) {
        final SwapDecision decision = _swapPolicy.onFailure(
          _currentSource,
          currentHeight: _decodedHeight,
        );
        if (_beginSearchSwap(decision)) return;
      }

      // If we have an episode context (TV show), reopen the sources panel with error notice!
      if (_currentEpisode != null && widget.detail?.videos.isNotEmpty == true) {
        setState(() {
          _isLoading = false;
          _showControls = true;
          _sourcesEpisode = _currentEpisode;
          _sourcesErrorMessage =
              'Source failed to play. Please select another source below.';
        });
        _openSourcesForRecovery();
        return;
      }

      String displayMessage = 'Error: $e';
      if (e is PlatformException &&
          (e.message?.contains('invalid or unsupported media') ?? false)) {
        displayMessage =
            'Media Open Error: Stream server quota exceeded or invalid media format.\nPlease select another stream.';
      }

      setState(() {
        _statusMessage = displayMessage;
      });
    }
  }

  /// Reacts to a provider that classified its own failure, so a refusal can no
  /// longer reach the screen as a raw status and body.
  ///
  /// The account case stops: a bad key or a bad account fails every source the
  /// same way, so walking the chain would only hide the one thing the user has
  /// to fix. Every other kind is final for this source, so the chain takes the
  /// next ranked candidate now instead of waiting out a window that exists for a
  /// stream that is still trying. With nothing left to open, the message plus
  /// the source panel behind it are the escape.
  /// Whether [dur] is too short for the movie or episode being played, which
  /// makes the stream an addon's error clip.
  bool _durationLooksLikeClip(Duration dur) {
    final MovieDetail? detail = widget.detail;
    return NoticeClip.durationLooksLikeClip(
      duration: dur,
      isMovieOrEpisode:
          _currentEpisode != null || detail?.type.toLowerCase() == 'movie',
      isLive: _streamIsLive,
      isLocal: _streamIsLocal,
      isTrailer: NoticeClip.isTrailer(_currentSource),
      runtimeMinutes: NoticeClip.parseRuntimeMinutes(detail?.runtime),
    );
  }

  /// The current source turned out to be an addon's error clip: stop it, flag
  /// the addon, tell the user once and move to the next source.
  void _handleNoticeClip() {
    if (!mounted) return;
    _requestPause();
    final StreamSource failed = _currentSource;
    CrashBreadcrumbs.stream(
      'clip.detected',
      title: failed.displayTitle,
      addon: failed.addonName,
    );
    final bool fresh = AddonClipFlag.flag(failed);
    final String? notice = fresh
        ? AddonClipFlag.playerNotice(AddonClipFlag.displayName(failed))
        : null;
    if (widget.firstHitSearch != null) {
      final SwapDecision decision = _swapPolicy.onFailure(
        failed,
        currentHeight: _decodedHeight,
        wholeProvider: true,
        notice: notice,
      );
      _beginSearchSwap(decision);
      return;
    }
    _recordSourceFailure(failed);
    if (notice != null) _showNotice(notice);
    _resumeQueue = _resumeQueue
        .where((s) => AddonClipFlag.streamUsable(s))
        .toList();
    if (_advanceResumeChain(failedUrl: failed.url)) return;
    _showNoWorkingSource();
  }

  void _handleDebridFailure(DebridResolutionException e) {
    // The short message is what the screen may show. The raw status and body fit
    // in the breadcrumb context, which is where the detail belongs.
    CrashBreadcrumbs.error(
      redactTextUrls('$e'),
      context: '${e.service} ${e.kind.name} ${redactTextUrls(e.detail)}',
    );
    debugPrint(
      '[PlayerScreen] Debrid failure (${e.kind.name}) from ${e.service}: ${redactTextUrls(e.detail)}',
    );
    if (!mounted) return;

    final String? infoHash = _currentSource.infoHash;
    if (e.rememberUnusable && infoHash != null && infoHash.isNotEmpty) {
      unawaited(
        DebridRejectionStore.instance.remember(
          infoHash: infoHash,
          service: e.service,
          reason: _debridWording(e.kind).reason,
          permanent: true,
        ),
      );
    }

    if (e.kind == DebridFailureKind.account) {
      final String keyId = _reportDebridAuthFailure();
      final SwapDecision decision = _swapPolicy.onDebridAuthFailure(
        _currentSource,
        debridKey: keyId,
        currentHeight: _decodedHeight,
      );
      final FirstHitSearch? search = widget.firstHitSearch;
      if (search != null) {
        _giveUpSkippedDebrid(search);
        _beginSearchSwap(decision, noticeText: decision.notice);
        return;
      }
      _recordSourceFailure(_currentSource);
      if (decision.notice != null) _showNotice(decision.notice!);
      _resumeQueue = _resumeQueue.where((s) => !_swapPolicy.skips(s)).toList();
      final bool advanced = _advanceResumeChain(
        failedUrl: _currentSource.url,
      );
      if (advanced) return;
      _showNoWorkingSource(
        decision.notice ?? SourceSwapPolicy.noWorkingSourceMessage,
      );
      return;
    }

    CrashBreadcrumbs.stream(
      'debrid.rejected',
      title: _currentSource.displayTitle,
      addon: e.service,
    );

    if (widget.firstHitSearch != null) {
      final String notice =
          '${e.service} ${_debridWording(e.kind).notice} • Trying another';
      final SwapDecision decision = _swapPolicy.onFailure(
        _currentSource,
        currentHeight: _decodedHeight,
        notice: notice,
      );
      _beginSearchSwap(decision, noticeText: notice);
      return;
    }

    final bool advanced = _advanceResumeChain(
      failedUrl: _currentSource.url,
      noticeText:
          '${e.service} ${_debridWording(e.kind).notice} • Trying another',
    );
    if (advanced) return;

    _showDebridFailure(e.message);
  }

  /// Puts a terminal Debrid failure on the same overlay the stall detector uses,
  /// so the message is readable and the source panel stays one tap away.
  void _showDebridFailure(String message) {
    setState(() {
      _isLoading = true;
      _streamStalled = true;
      _statusMessage = message;
    });
  }

  /// Short wording per failure kind: [reason] is what the rejection memory
  /// stores, for the source list to badge, and [notice] completes a sentence
  /// that names the service in the one notice a chain shows.
  static ({String reason, String notice}) _debridWording(
    DebridFailureKind kind,
  ) {
    switch (kind) {
      case DebridFailureKind.sourceRejected:
        return (reason: 'Refused by provider', notice: 'refused this source');
      case DebridFailureKind.notCached:
        return (
          reason: 'Not ready yet',
          notice: 'does not have this source ready yet',
        );
      case DebridFailureKind.account:
        return (reason: 'Account rejected', notice: 'rejected the account');
      case DebridFailureKind.transient:
        return (
          reason: 'Temporarily unavailable',
          notice: 'could not serve this source',
        );
    }
  }

  /// A one-shot guard over the window between "about to open" and "opened".
  ///
  /// `_isLoading` renders the "Buffering <title>..." spinner and is cleared ONLY
  /// on the success path, after `await _player.open(...)` returns - and that call
  /// has no timeout. Every other watchdog in this class is started *after* open
  /// returns, so a hung `open()` used to leave the user on an infinite spinner
  /// with no timer running, no error and no way out. This timer is independent of
  /// that await, so it fires even when open() never completes, and it raises the
  /// same actionable overlay the stall detector uses (Choose another source /
  /// Go back) instead of a silent spin.
  void _startOpenWatchdog() {
    _openWatchdogTimer?.cancel();
    _openWatchdogTimer = Timer(const Duration(seconds: 30), () {
      if (!mounted || !_isLoading || _hasReceivedFirstVideoFrame) return;
      CrashBreadcrumbs.stream('open.timeout', title: _currentTitle);
      setState(() {
        // Keep the overlay up; _streamStalled swaps the spinner for the message
        // and the escape actions.
        _isLoading = true;
        _streamStalled = true;
        _statusMessage =
            'This stream is not responding - the source may be expired.';
      });
    });
  }

  void _cancelOpenWatchdog() {
    _openWatchdogTimer?.cancel();
    _openWatchdogTimer = null;
  }

  /// Puts the redacted diagnostic report on the clipboard from the stall
  /// overlay.
  ///
  /// The report is built locally and never sent anywhere; it exists so a
  /// viewer on a television - where there is no console to read - can hand over
  /// what the player saw. Failures are swallowed: the overlay's job is to get
  /// off a dead source, and a diagnostics error must not become a second one.
  Future<void> _copyDiagnosticReport() async {
    try {
      final text = await DiagnosticsExport.instance.copyText();
      await Clipboard.setData(ClipboardData(text: text));
    } catch (error) {
      debugPrint('[PlayerScreen] could not copy diagnostics: $error');
    }
  }

  /// Arms the auto-advance window for the current resume attempt.
  ///
  /// A no-op unless this play carries a resume offset: a slow source the user
  /// picked themselves belongs to the stall overlay rather than to a nine
  /// second swap, and the chain is over once the queue is drained or
  /// [_resumeAdvanceMaxAttempts] sources have been tried. Called when an attempt
  /// starts and again when its open settles, so each attempt gets its own window
  /// and that window measures the open stream rather than the scrape before it.
  void _armResumeAdvanceWatchdog() {
    _resumeAdvanceTimer?.cancel();
    _resumeAdvanceTimer = null;
    if (widget.firstHitSearch != null) return;
    if (_resumeQueue.isEmpty ||
        _resumeAttempts >= _resumeAdvanceMaxAttempts ||
        !_chainOwesFirstAttempt) {
      return;
    }
    _resumeAdvanceTimer = Timer(_resumeAdvanceTimeout, _onResumeAdvanceElapsed);
  }

  /// The ranked candidates that have not been tried yet.
  ///
  /// The source the player was opened with is the attempt already in flight, so
  /// only the ranking behind it is usable. Matching is by identity first (the
  /// resume path passes the very objects it chose from) and by URL second, so a
  /// list that was rebuilt before the push still resolves to a position instead
  /// of replaying sources that were already rejected.
  static List<StreamSource> _resumeAlternativesAfter(
    StreamSource current,
    List<StreamSource> ranked,
  ) {
    var index = ranked.indexWhere((source) => identical(source, current));
    if (index < 0) {
      index = ranked.indexWhere(
        (source) => source.url != null && source.url == current.url,
      );
    }
    if (index < 0) {
      return ranked
          .where((source) => source.url == null || source.url != current.url)
          .toList();
    }
    return ranked.sublist(index + 1);
  }

  /// Drops the chain. Used when the user takes over source selection: a source
  /// change of ours after that would be an interruption, not a recovery.
  void _abandonResumeChain() {
    _resumeAdvanceTimer?.cancel();
    _resumeAdvanceTimer = null;
    _startTimeoutTimer?.cancel();
    _startTimeoutTimer = null;
    _stallSwapTimer?.cancel();
    _stallSwapTimer = null;
    _fallbackRun++;
    _resumeQueue = const [];
    _resumeChainAbandoned = true;
  }

  /// True when this play carries a resume offset, which is the one play whose
  /// alternatives were handed over before it started.
  ///
  /// The search screen speaks for a chain from its first attempt when the user
  /// asked to continue watching, because the app picked that source for them. On
  /// a manual play it stays silent until the chain has actually replaced the
  /// source the user tapped: covering a pick that has not failed yet with the
  /// artwork is the poster flash the user already reported once.
  bool get _chainOwesFirstAttempt =>
      widget.initialPosition != null && widget.initialPosition! > Duration.zero;

  /// True while the automatic search has not delivered a picture yet, which is
  /// the window its own screen, not the player's chrome, is the message for.
  ///
  /// Unreachable for a normal play: [PlayerScreen.alternatives] is null there,
  /// and [_resumeAttempts] stays at 0 when a play was handed nothing to walk, so
  /// a single source never claims to be testing others. The threshold is what
  /// keeps a manual play that was handed alternatives quiet through its first
  /// attempt: attempts start at 1, so only a real advance can raise it past the
  /// 1 that a resume already starts above.
  bool get _searchOwnsMessage =>
      widget.firstHitSearch == null &&
      widget.alternatives != null &&
      _resumeAttempts > (_chainOwesFirstAttempt ? 0 : 1) &&
      !_resumeChainAbandoned &&
      !_hasReceivedFirstVideoFrame &&
      (_decodedWidth ?? 0) == 0 &&
      !_streamStalled;

  /// Whether the dedicated search screen is up, which is the chain either armed
  /// for another attempt or waiting on the open of the attempt it just started.
  ///
  /// Armed is the timer rather than a non-empty queue: the queue survives a
  /// source that played, so a later reopen of the same session (a refused-seek
  /// recovery, for one) would resurrect the screen over a stream the chain had
  /// already finished with. Once neither holds the chain is exhausted and the
  /// existing stall overlay and its source panel take over.
  ///
  /// The source panel stands the screen down while it is open: it is the
  /// message then, and its scrim is only 45% opaque, so the screen would show
  /// through it as clutter.
  bool get _isResumeSearchActive =>
      _searchOwnsMessage &&
      _panel.tab != PlayerPanelTab.sources &&
      (_resumeAdvanceTimer != null || !_openSettled);

  /// Fires when an auto-advanced resume attempt has delivered nothing for
  /// [_resumeAdvanceTimeout], and opens the next ranked candidate at the
  /// user's resume offset.
  ///
  /// "Delivered nothing" is narrow on purpose: the open has settled, no frame
  /// has rendered, the video width is still unknown, the playhead has not moved
  /// past the offset this attempt was opened at, and the user has not paused.
  /// Playback that is progressing in any way, a user pause, an exhausted chain
  /// and a user who took the source panel are all left alone.
  void _onResumeAdvanceElapsed() {
    _resumeAdvanceTimer = null;
    if (!mounted || _resumeQueue.isEmpty || _pausedByUser) return;
    if (!_openSettled || _hasReceivedFirstVideoFrame) return;
    if ((_decodedWidth ?? 0) > 0) return;
    if (_position > _positionAtStreamOpen) return;
    _advanceResumeChain(failedUrl: _activeStreamUrl);
  }

  /// Opens the next ranked candidate at the user's resume offset, dropping
  /// everything the abandoned attempt left running.
  ///
  /// One code path for both callers: the watchdog when a resume attempt has
  /// delivered nothing for a whole window, and [_handleDebridFailure] when a
  /// provider has already answered for the source, which needs no window because
  /// there is nothing left to wait for. [failedUrl] is the URL that just failed,
  /// so a duplicate queued behind it does not burn one of the attempts.
  /// [noticeText] names what happened where the default stall wording would be
  /// wrong. Returns false when there was no candidate left to open.
  bool _advanceResumeChain({String? failedUrl, String? noticeText}) {
    _resumeAdvanceTimer?.cancel();
    _resumeAdvanceTimer = null;
    if (!mounted || _resumeQueue.isEmpty) return false;

    final Video? target = _sourcesTarget;
    if (target == null) {
      // No Video to open a candidate with (no detail and no episode).
      _abandonResumeChain();
      return false;
    }

    // A candidate whose URL is the one that just failed has been tried already,
    // so it would only burn one of the four attempts.
    while (_resumeQueue.isNotEmpty &&
        failedUrl != null &&
        _resumeQueue.first.url == failedUrl) {
      _resumeQueue = _resumeQueue.sublist(1);
    }
    if (_resumeQueue.isEmpty) return false;

    final StreamSource nextSource = _resumeQueue.first;
    _resumeQueue = _resumeQueue.sublist(1);
    _resumeAttempts++;
    CrashBreadcrumbs.stream(
      'resume.advance',
      title: nextSource.displayTitle,
      addon:
          '${nextSource.addonName} ($_resumeAttempts/$_resumeAdvanceMaxAttempts)',
    );

    // Everything the abandoned attempt left running is dropped, the same way
    // the refused-seek recovery does it. The frame watchdog would otherwise run
    // the software-decode fallback against a stream that never delivered a
    // frame, and the buffering stall timer would raise the not-responding
    // overlay over the replacement.
    _frameWatchdogTimer?.cancel();
    _cancelOpenWatchdog();
    _bufferingStallTimer?.cancel();
    _bufferingStallTimer = null;
    if (_streamStalled) {
      setState(() => _streamStalled = false);
      _restoreFocusFromStallOverlay();
    }

    // The resume offset goes with every attempt, so a chain of dead sources
    // cannot move the user backwards: [_switchStream]'s own rule would read a
    // playhead that never moved, and for a movie a stand-in Video whose id never
    // matches [_currentEpisode].
    _switchStream(nextSource, target, resumeAt: widget.initialPosition);

    // After _switchStream, which clears the notice slot during its teardown.
    if (!_resumeAdvanceNoticeShown) {
      _resumeAdvanceNoticeShown = true;
      // A caller that knows what happened names it, because the search screen
      // does not. Otherwise the search screen speaks for the whole chain: it
      // already names the source being tried and the attempt count, so the toast
      // would only repeat it. Checked with _searchOwnsMessage rather than with
      // the screen test, because at this point _switchStream has not yet reset
      // _openSettled for the attempt it just started and the screen test would
      // read that as the chain being over.
      final String? notice =
          noticeText ??
          (_searchOwnsMessage
              ? null
              : 'This source is not responding • Trying another source');
      if (notice != null) _showNotice(notice);
    }
    return true;
  }

  // ── Quick-play fallback implementation ───────────────────────────────────

  void _onSearchSources(List<StreamSource> sources) {
    _searchSources = sources;
    final FirstHitSearch? search = widget.firstHitSearch;
    if (search == null) return;
    for (final s in sources) {
      if (_swapPolicy.skips(s) || !AddonClipFlag.streamUsable(s)) {
        search.giveUp(s);
      }
    }
  }

  /// The provider identity a stream belongs to. Matches what [FirstHitSearch]
  /// uses, so health records land on the same provider the search ranked.
  String _providerIdOf(StreamSource s) {
    final id = s.providerId?.trim() ?? '';
    return id.isNotEmpty ? id : s.addonName.trim();
  }

  /// The installed addon base URL a stream came from, if any.
  ///
  /// Mirrors `DebridKeyHealth._findAddonUrlForStream` so a stream's Debrid key
  /// resolves to the same addon entry the health checks look at.
  String? _addonBaseUrlForStream(StreamSource s) {
    final addonName = s.addonName.trim().toLowerCase();
    final providerId = s.providerId?.trim().toLowerCase() ?? '';
    try {
      for (final addon in AddonManager.instance.addons) {
        final id = addon.manifest.id.trim().toLowerCase();
        final name = addon.manifest.name.trim().toLowerCase();
        final matchesName =
            addonName.isNotEmpty && (name == addonName || id == addonName);
        final matchesProvider = providerId.isNotEmpty && id == providerId;
        if (!matchesName && !matchesProvider) continue;
        return addon.baseUrl;
      }
    } catch (_) {}
    return null;
  }

  /// The Debrid key identity for [s], or null when it does not use Debrid.
  ///
  /// An addon URL with its own embedded key identifies that key; everything
  /// else Debrid-dependent resolves to the app's key.
  String? _debridKeyForStream(StreamSource s) {
    if (!isDebridStream(s, debridReady: DebridService.isDebridReady.value)) {
      return null;
    }
    final addonUrl = _addonBaseUrlForStream(s);
    if (addonUrl != null &&
        DebridKeyHealth.addonKeyState(addonUrl) != DebridKeyState.none) {
      return addonUrl;
    }
    return SourceSwapPolicy.appDebridKey;
  }

  /// Marks the current source as actually playing: provider health success and
  /// the remembered last source follow, and the start timeout stands down.
  void _markSourceStarted() {
    if (_sourceStarted) return;
    _sourceStarted = true;
    _startTimeoutTimer?.cancel();
    _startTimeoutTimer = null;
    final providerId = _providerIdOf(_currentSource);
    if (providerId.isNotEmpty) {
      ProviderHealth.recordResult(
        providerId,
        foundStreams: true,
        playable: true,
      );
    }
    if (widget.detail != null) _rememberLastSource();
  }

  void _recordSourceFailure(StreamSource s) {
    final providerId = _providerIdOf(s);
    if (providerId.isNotEmpty) {
      ProviderHealth.recordResult(
        providerId,
        foundStreams: true,
        playable: false,
      );
    }
  }

  void _cancelSwapTimers() {
    _startTimeoutTimer?.cancel();
    _startTimeoutTimer = null;
    _stallSwapTimer?.cancel();
    _stallSwapTimer = null;
    _bufferingStallTimer?.cancel();
    _bufferingStallTimer = null;
    _cancelOpenWatchdog();
    _frameWatchdogTimer?.cancel();
    _frameWatchdogTimer = null;
    _resumeAdvanceTimer?.cancel();
    _resumeAdvanceTimer = null;
  }

  Duration? _resumeOffsetForSwap({required bool keepPosition}) {
    if (keepPosition) {
      final live = _positionValue > Duration.zero ? _positionValue : _position;
      if (live > Duration.zero) return live;
    }
    if (_seekTarget != null && _seekTarget! > Duration.zero) {
      return _seekTarget;
    }
    if (_positionAtStreamOpen > Duration.zero) return _positionAtStreamOpen;
    final initial = widget.initialPosition;
    if (initial != null && initial > Duration.zero) return initial;
    return null;
  }

  void _onStartTimeoutElapsed() {
    _startTimeoutTimer?.cancel();
    _startTimeoutTimer = null;
    if (!mounted ||
        widget.firstHitSearch == null ||
        _sourceStarted ||
        _hasReceivedFirstVideoFrame) {
      return;
    }
    final SwapDecision decision = _swapPolicy.onStartTimeout(
      _currentSource,
      currentHeight: _decodedHeight,
    );
    _beginSearchSwap(decision);
  }

  void _onStallSwapElapsed() {
    _stallSwapTimer?.cancel();
    _stallSwapTimer = null;
    if (!mounted ||
        widget.firstHitSearch == null ||
        _pausedByUser ||
        (!_sourceStarted && !_hasReceivedFirstVideoFrame)) {
      return;
    }
    final SwapDecision decision = _swapPolicy.onStall(
      _currentSource,
      currentHeight: _decodedHeight,
    );
    _beginSearchSwap(decision);
  }

  /// Carries out a [SourceSwapPolicy] decision against the live search.
  ///
  /// Returns false only when there is no search to ask, in which case the
  /// caller keeps its non-quick-play behaviour.
  bool _beginSearchSwap(
    SwapDecision decision, {
    Duration? resumeAt,
    String? noticeText,
  }) {
    final FirstHitSearch? search = widget.firstHitSearch;
    if (search == null) return false;
    _cancelSwapTimers();
    _recordSourceFailure(_currentSource);
    final String? notice = noticeText ?? decision.notice;
    if (decision.isStop) {
      if (notice != null) _showNotice(notice);
      _showNoWorkingSource(decision.stopMessage);
      return true;
    }
    if (notice != null) _showNotice(notice);
    unawaited(
      _performSearchSwap(
        search,
        decision,
        resumeAt:
            resumeAt ??
            _resumeOffsetForSwap(keepPosition: decision.keepPosition),
        noticeAfterSwitch: notice,
      ),
    );
    return true;
  }

  Future<void> _performSearchSwap(
    FirstHitSearch search,
    SwapDecision decision, {
    Duration? resumeAt,
    String? noticeAfterSwitch,
  }) async {
    final int run = ++_fallbackRun;
    final StreamSource failed = _currentSource;
    search.giveUp(failed, wholeProvider: decision.wholeProvider);
    if (decision.skipDebrid) _giveUpSkippedDebrid(search);
    if (mounted) {
      final bool wasStalled = _streamStalled;
      setState(() {
        _streamStalled = false;
        _isLoading = true;
        _statusMessage = SourceSwapPolicy.tryingAnotherNotice;
      });
      if (wasStalled) _restoreFocusFromStallOverlay();
    }

    final SearchHit? hit = await search.next(
      preferQuality: decision.preferQuality,
    );
    if (!mounted || run != _fallbackRun) return;
    if (hit == null) {
      _showNoWorkingSource();
      return;
    }
    if (_swapPolicy.skips(hit.source)) {
      search.giveUp(hit.source);
      _showNoWorkingSource();
      return;
    }
    final Video? target = _sourcesTarget;
    if (target == null) {
      _showNoWorkingSource();
      return;
    }
    CrashBreadcrumbs.stream(
      'fallback.swap',
      title: hit.source.displayTitle,
      addon:
          '${hit.source.addonName} (${_swapPolicy.swaps}/${_swapPolicy.maxSwaps})',
    );
    _switchStream(hit.source, target, resumeAt: resumeAt);
    if (noticeAfterSwitch != null) _showNotice(noticeAfterSwitch);
  }

  void _giveUpSkippedDebrid(FirstHitSearch search) {
    final Set<StreamSource> seen = <StreamSource>{};
    void giveUpIfSkipped(StreamSource s) {
      if (!seen.add(s)) return;
      if (_swapPolicy.skips(s)) search.giveUp(s);
    }

    for (final s in _searchSources) {
      giveUpIfSkipped(s);
    }
    final List<StreamSource>? alternatives = widget.alternatives;
    if (alternatives != null) {
      for (final s in alternatives) {
        giveUpIfSkipped(s);
      }
    }
    giveUpIfSkipped(_currentSource);
  }

  void _showNoWorkingSource([String? message]) {
    if (!mounted) return;
    _cancelSwapTimers();
    final text = (message == null || message.isEmpty)
        ? SourceSwapPolicy.noWorkingSourceMessage
        : message;
    setState(() {
      _isLoading = true;
      _streamStalled = true;
      _statusMessage = text;
    });
  }

  String _reportDebridAuthFailure() {
    final String? addonUrl = _addonBaseUrlForStream(_currentSource);
    final bool addonHasKey =
        addonUrl != null &&
        DebridKeyHealth.addonKeyState(addonUrl) != DebridKeyState.none;
    if (addonHasKey) {
      DebridKeyHealth.reportAuthFailure(addonBaseUrl: addonUrl);
      return addonUrl;
    }
    if (addonUrl != null) {
      // Placeholder URLs mark the app key; URLs without a key are a no-op.
      DebridKeyHealth.reportAuthFailure(addonBaseUrl: addonUrl);
    }
    if (DebridKeyHealth.appKey.value != DebridKeyState.expired) {
      DebridKeyHealth.reportAuthFailure();
    }
    return SourceSwapPolicy.appDebridKey;
  }

  void _startFrameWatchdog() {
    _frameWatchdogTimer?.cancel();
    if (!PlayerSettings.autoRecoverBlackScreen.value) return;

    // Listen to first frame rendered directly from VideoController
    // Deliberately NOT registering waitUntilFirstFrameRendered here. Its backing
    // Completer is one-shot per VideoController and never reset, so on the 2nd+
    // stream it completes instantly and falsely marks frames as received, which
    // disables every stall condition below. _hasReceivedFirstVideoFrame is fed
    // by the per-stream width subscription in initState instead.

    _frameWatchdogTimer = Timer.periodic(const Duration(milliseconds: 500), (
      timer,
    ) {
      if (!mounted) {
        timer.cancel();
        return;
      }

      // If video frames are verified or width/height are populated, we have frames!
      final int? decodedWidth = _decodedWidth;
      if (_hasReceivedFirstVideoFrame ||
          (decodedWidth != null && decodedWidth > 0)) {
        _hasReceivedFirstVideoFrame = true;
        _clearStallOverlay();
        if (decodedWidth != null && decodedWidth > 0) {
          timer.cancel();
          return;
        }
      }

      // Black screen watchdog condition:
      // Audio is actively playing past 2.5 seconds, but video width is null or 0 and no frame has rendered
      // Elapsed playback, not absolute position: on a resume the position is
      // already past 2.5s when playback starts, which would fire this before the
      // decoder has had a chance to deliver a first frame.
      final bool hasPlayedPastGrace =
          (_position - _positionAtStreamOpen) >
          const Duration(milliseconds: 2500);

      final bool isAudioGhosting =
          _isPlaying &&
          hasPlayedPastGrace &&
          !_hasReceivedFirstVideoFrame &&
          (decodedWidth == null || decodedWidth == 0);

      // A valid playlist that never delivers data leaves the player open with no
      // frames AND no progress at all, so the audio-ghosting check above can never
      // fire. Catch that separately: still no first frame and the position has not
      // moved at all some seconds after playback nominally started.
      final bool stalledAtStartup =
          _isPlaying &&
          _playbackStartedAt != null &&
          DateTime.now().difference(_playbackStartedAt!) >
              const Duration(seconds: 12) &&
          !_hasReceivedFirstVideoFrame &&
          (decodedWidth == null || decodedWidth == 0) &&
          (_position - _positionAtStreamOpen).abs() <
              const Duration(seconds: 1);

      if (isAudioGhosting) {
        // Audio is being fed and video parameters never arrive: the decoder is
        // the suspect, and re-initialising it is the remedy - in software only
        // where software is affordable for this frame size.
        timer.cancel();
        _recoverFromNoVideo(WatchdogSignal.audioWithoutVideo);
      } else if (stalledAtStartup) {
        // No frames AND no progress: the source is not delivering data, so this
        // is a network or torrent condition and not the decoder's to fix.
        // The timer is deliberately NOT cancelled: the stream is still open and
        // mpv may yet start delivering, and a source that half-delivers can turn
        // into the audio-ghosting condition above.
        _recoverFromNoVideo(WatchdogSignal.streamNotDeliveringData);
      }
    });
  }

  /// Clears the stall/loading overlay once frames actually render. The stall
  /// detector raises it optimistically, so leaving it up over playing video
  /// would tell the user the stream failed while they are watching it.
  void _clearStallOverlay() {
    _cancelOpenWatchdog();
    _bufferingStallTimer?.cancel();
    _bufferingStallTimer = null;
    _stallSwapTimer?.cancel();
    _stallSwapTimer = null;
    if (!mounted || !_isLoading) return;
    setState(() {
      _isLoading = false;
      _streamStalled = false;
      _statusMessage = '';
    });
    _restoreFocusFromStallOverlay();
  }

  /// Shows a brief, non-blocking notice in the recovery HUD. Used for playback
  /// fallbacks the user should know about but which are not errors, so playback
  /// is never interrupted to say them.
  /// A [sticky] notice stays up until it is cleared, for work that can outlast
  /// the usual few seconds.
  void _showNotice(String text, {bool sticky = false}) {
    if (!mounted) return;
    setState(() => _fallbackNoticeText = text);
    _fallbackNoticeTimer?.cancel();
    if (sticky) return;
    _fallbackNoticeTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _fallbackNoticeText = null);
    });
  }

  void _clearNextNotice() {
    if (!mounted || _fallbackNoticeText != 'Finding the next episode…') return;
    setState(() => _fallbackNoticeText = null);
  }

  /// The source height the no-video watchdog gates on, or 0 when neither the
  /// decoder nor the container has reported one.
  ///
  /// The condition being judged is that no frame has arrived, so the *decoded*
  /// frame height is precisely the value that is missing when the gate is most
  /// needed. Both engines' track lists carry the container's own `demux-h` for
  /// the video track, parsed from the file headers before any frame is decoded
  /// - mpv through `VideoTrack.h`, Media3 as `EngineTrack.height` - and
  /// [_containerVideoTracks] hands both over in one shape. The largest entry is
  /// taken because a file can carry more than one video track and the largest
  /// is the one whose software decode costs the most.
  int _watchdogSourceHeight() {
    final int decoded = _decodedHeight ?? 0;
    if (decoded > 0) return decoded;
    var container = 0;
    for (final ve.EngineTrack track in _containerVideoTracks) {
      final int height = track.height ?? 0;
      if (height > container) container = height;
    }
    return container;
  }

  /// The no-video watchdog's one recovery path, for all three conditions.
  ///
  /// A stream that is delivering nothing ends here with no property writes at
  /// all: software decoding cannot produce bytes the source has not sent, and
  /// re-opening the URL would throw away the demuxer cache mpv has already
  /// filled with the pieces that did arrive. Patience is the whole remedy, and
  /// the remedy already exists - [_bufferingStallTimer] latches 25 s of
  /// buffering into the "not responding" overlay with its way out, and the
  /// resume chain walks to the next source.
  ///
  /// The two decoder faults re-initialise the decoder: in software where
  /// [PlayerSettings.automaticSoftwareDecodeCeiling] allows it, on the hardware
  /// decoder it already had where it does not. The resolution is what decides,
  /// because software 4K is ~200-300 MB of reference frames on a device that
  /// was killed at ~815 MB RSS.
  Future<void> _recoverFromNoVideo(WatchdogSignal signal) async {
    // mpv only. Every remedy below is a libmpv property - `hwdec`,
    // `glsl-shaders`, `vid` - and Media3 owns its own renderers, so there is
    // nothing here that would survive reaching the other engine. A source that
    // delivers no frame is left to the same waiting the `waitForData` branch
    // below already describes, rather than being "recovered" by writes that
    // cannot mean anything.
    if (_engine != null) {
      debugPrint(
        '[PlayerWatchdog] ${signal.name} on ${_engine!.debugName}: '
        'no decoder remedy exists for this engine.',
      );
      return;
    }

    final bool notDelivering = signal == WatchdogSignal.streamNotDeliveringData;
    if (notDelivering) {
      if (_notDeliveringNoticeShown) return;
      _notDeliveringNoticeShown = true;
    } else {
      if (_decoderRecoveryApplied) return;
      _decoderRecoveryApplied = true;
    }

    // The stream this recovery belongs to. An auto-advance can replace it while
    // the decoder change and the verdict below are in flight (several seconds),
    // and reopening or reporting the abandoned URL would then race the
    // replacement's own open and describe a source that is no longer playing.
    final String? recoveryUrl = _activeStreamUrl;
    final int sourceHeight = _watchdogSourceHeight();

    final PlayerWatchdogAction action =
        await PlayerSettings.applyNoVideoRecovery(
          _player.platform,
          signal: signal,
          sourceHeight: sourceHeight,
          maxSoftwareDecodeHeight:
              PlayerSettings.automaticSoftwareDecodeCeiling,
          position: _position > Duration.zero ? _position : _positionValue,
          seek: _player.seek,
        );

    if (action == PlayerWatchdogAction.waitForData) {
      debugPrint(
        '[PlayerWatchdog] No decoder change for ${signal.name} '
        '(${sourceHeight}px): waiting for data.',
      );
      if (notDelivering) {
        _showNotice('⏳ Waiting for this source to deliver data');
      }
      return;
    }

    debugPrint(
      '[PlayerWatchdog] Applying ${action.name} '
      '(${signal.name}, source ${sourceHeight}px).',
    );

    // An auto-advance can replace the stream while the decoder change is in
    // flight; the notice and the re-open below both belong to the stream this
    // recovery was started for.
    if (_activeStreamUrl != recoveryUrl) return;

    _showNotice(
      action == PlayerWatchdogAction.softwareDecode
          ? '⚠️ Black screen detected • Switched to Software Mode'
          : '⚠️ Decoder failed at this resolution • Hardware decoding re-synced',
    );

    // The refresh above is best-effort and does not always re-init MediaCodec on
    // its own, so the stream is re-opened once at the position it is at - on the
    // decoder side the verdict chose. The software branch keeps `hwdec: no`; the
    // hardware branch must not write it, because at this frame size that write
    // is the 200-300 MB the device does not have.
    if (recoveryUrl != null && mounted) {
      try {
        final resumePos = _position > Duration.zero
            ? _position
            : _positionValue;
        final platform = _player.platform as dynamic;
        if (action == PlayerWatchdogAction.softwareDecode) {
          await platform?.setProperty('hwdec', 'no');
        }
        await platform?.setProperty('glsl-shaders', '');
        await platform?.setProperty('vid', 'auto');
        await _player.open(
          Media(recoveryUrl, httpHeaders: _activeHttpHeaders, start: resumePos),
          play: true,
        );
      } catch (e) {
        debugPrint('[PlayerWatchdog] Reload error during recovery: $e');
      }
    }

    // The recovery above is best-effort (a dead provider URL cannot be revived).
    // Never leave the user staring at a black screen with no explanation, and
    // never tell them to pick another source without giving them the means to.
    await Future<void>.delayed(const Duration(seconds: 8));
    if (mounted &&
        _activeStreamUrl == recoveryUrl &&
        (_decodedWidth == null || _decodedWidth == 0)) {
      setState(() {
        // _statusMessage is only drawn inside the `if (_isLoading)` overlay, and
        // _isLoading was cleared when the (valid but dataless) playlist opened.
        // Re-show that overlay so the message is actually visible to the user.
        _isLoading = true;
        _streamStalled = true;
        _statusMessage =
            'This stream is not responding - the source may be expired.';
      });
    }
  }

  /// Opens the canonical source picker for this title.
  ///
  /// Prefers the in-player [PlayerSourcesPanel] so a stalled stream can be
  /// swapped without leaving the player - it is provider-scoped, so the
  /// alternative sources of the same provider are right there. Movies are
  /// served too: the panel is handed a stand-in [Video] built from the detail.
  /// Only when no target exists (no detail and no episode) does this fall back
  /// to leaving the player for [WatchScreen], the app's full source-selection
  /// surface. Without this the user is told to pick another source with no way
  /// to do so, and the Continue Watching tile re-resumes the same dead source
  /// forever.
  void _openSourcePicker() {
    final detail = widget.detail;
    final target = _sourcesTarget;
    // Reachable from the stall overlay, which is the user saying the automatic
    // recovery did not work: do not race them with another source change.
    _abandonResumeChain();
    if (target != null) {
      setState(() {
        _isLoading = false;
        _streamStalled = false;
        _statusMessage = '';
        _sourcesEpisode = target;
        _sourcesErrorMessage =
            'This stream is not responding - the source may be expired. Pick another source below.';
        _showControls = true;
      });
      _restoreFocusFromStallOverlay();
      _openSourcesForRecovery();
      return;
    }
    if (detail == null) return;
    final position = _position > Duration.zero ? _position : _positionValue;
    _progressSaveTimer?.cancel();
    _frameWatchdogTimer?.cancel();
    _cancelOpenWatchdog();
    _bufferingStallTimer?.cancel();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => WatchScreen(
          detail: detail,
          selectedEpisode: _currentEpisode,
          type: detail.type,
          initialPosition: position,
        ),
      ),
    );
  }

  void _updateMediaTracks(Tracks tracks) {
    if (!mounted) return;

    // Ensure video track is active if present
    final videoTracks = tracks.video;
    if (videoTracks.isNotEmpty && _engine == null) {
      final activeVid = _player.state.track.video.id;
      if (activeVid == 'no') {
        debugPrint(
          '[PlayerScreen] Video track was disabled. Re-enabling video track auto...',
        );
        try {
          final dynamic platform = _player.platform;
          platform?.setProperty('vid', 'auto');
        } catch (_) {}
      }
    }

    final audioList = tracks.audio;
    final audioTracks = <PlayerAudioTrack>[];
    for (int i = 0; i < audioList.length; i++) {
      final t = audioList[i];
      if (t.id == 'no' || t.id == 'auto') continue;
      final lang = t.language;
      final title =
          t.title ?? (lang != null ? lang.toUpperCase() : 'Track ${i + 1}');
      final idx = int.tryParse(t.id) ?? (i + 1);
      audioTracks.add(
        PlayerAudioTrack(
          index: idx,
          title: title,
          language: lang,
          channels: int.tryParse(t.channels?.toString() ?? ''),
        ),
      );
    }

    final subList = tracks.subtitle;
    final embeddedSubs = <PlayerEmbeddedSubtitle>[];
    for (int i = 0; i < subList.length; i++) {
      final t = subList[i];
      if (t.id == 'no' || t.id == 'auto') continue;
      final lang = t.language;
      final title =
          t.title ?? (lang != null ? lang.toUpperCase() : 'Track ${i + 1}');
      final idx = int.tryParse(t.id) ?? (i + 1);
      embeddedSubs.add(
        PlayerEmbeddedSubtitle(index: idx, title: title, language: lang),
      );
    }

    int activeIdx = _selectedAudioTrackIndex;
    if (activeIdx == 0 && audioTracks.isNotEmpty) {
      final activeAid = _player.state.track.audio.id;
      activeIdx = int.tryParse(activeAid) ?? audioTracks.first.index;
    }

    setState(() {
      _audioTracks = audioTracks;
      _embeddedSubtitles = embeddedSubs;
      if (_selectedAudioTrackIndex == 0 && audioTracks.isNotEmpty) {
        _selectedAudioTrackIndex = activeIdx;
      }
    });
  }

  static String cleanMediaTitle(String raw) {
    var name = raw;
    name = name.replaceAll(
      RegExp(r'\.(mkv|mp4|avi|webm|ts|mov|m4v|srt|vtt)$', caseSensitive: false),
      '',
    );
    name = name.replaceAll(RegExp(r'[._]'), ' ');
    name = name.replaceAll(
      RegExp(
        r'\b(2160p|1080p|720p|480p|4k|uhd|ds4k|webrip|web-dl|bluray|brrip|h264|x264|h265|x265|hevc|10bit|ddp5\.1|dd5\.1|atmos|aac|ac3|dts|flac|remux|hdr|dv|proper|repack|hdtv)\b',
        caseSensitive: false,
      ),
      ' ',
    );
    name = name.replaceAll(RegExp(r'-[a-zA-Z0-9]+$'), '');
    return name.trim().replaceAll(RegExp(r'\s+'), ' ');
  }

  Future<void> _fetchInitialSubtitles() async {
    try {
      int? searchYear;
      if (widget.detail?.year != null && widget.detail!.year!.isNotEmpty) {
        final yMatch = RegExp(
          r'\b(19\d\d|20\d\d)\b',
        ).firstMatch(widget.detail!.year!);
        if (yMatch != null) searchYear = int.tryParse(yMatch.group(1)!);
      }
      final rawName = widget.detail?.name ?? widget.title;
      if (searchYear == null) {
        final yMatch = RegExp(r'\b(19\d\d|20\d\d)\b').firstMatch(rawName);
        if (yMatch != null) searchYear = int.tryParse(yMatch.group(1)!);
      }
      final isColl = widget.detail?.isCollection == true;
      final targetImdbId =
          (_currentEpisode != null && _currentEpisode!.id.startsWith('tt'))
          ? _currentEpisode!.id
          : widget.detail?.id;
      final targetName =
          (isColl &&
              _currentEpisode != null &&
              _currentEpisode!.title.isNotEmpty)
          ? _currentEpisode!.title
          : rawName;
      final targetYear =
          (isColl &&
              _currentEpisode?.released != null &&
              _currentEpisode!.released!.length >= 4)
          ? int.tryParse(_currentEpisode!.released!.substring(0, 4))
          : searchYear;
      final targetSeason = isColl ? null : _currentEpisode?.season;
      final targetEpisode = isColl ? null : _currentEpisode?.episode;
      final showName = cleanMediaTitle(targetName);

      if (kDebugMode) {
        debugPrint(
          '[PlayerScreen] Scraping initial subtitles for "$showName" (year: $targetYear, imdb: $targetImdbId)...',
        );
      }

      await for (final batch in SubtitleService().streamSubtitles(
        showName,
        imdbId: targetImdbId,
        season: targetSeason,
        episode: targetEpisode,
        year: targetYear,
      )) {
        if (!mounted || batch.isEmpty) continue;
        final newGroups = SubtitleService.groupVariantsByLanguage(batch);
        setState(
          () => _subtitleGroups = _mergeSubtitleGroups(
            _subtitleGroups,
            newGroups,
          ),
        );

        // Auto-load matching language subtitle for the new episode if subtitles were enabled and none loaded yet
        if (_isSubtitleEnabled &&
            _currentSubtitleVariant != null &&
            _currentSubtitlePath == null) {
          final previousLang = _currentSubtitleVariant!.language.toLowerCase();
          final matchingGroup = _subtitleGroups.firstWhere(
            (g) => g.language.toLowerCase() == previousLang,
            orElse: () => _subtitleGroups.firstWhere(
              (g) =>
                  g.language.toLowerCase().contains('english') ||
                  g.language.toLowerCase() == 'en',
              orElse: () => _subtitleGroups.first,
            ),
          );
          if (matchingGroup.variants.isNotEmpty) {
            _loadSubtitle(matchingGroup.variants.first);
          }
        }
      }
    } catch (e) {
      debugPrint('[PlayerScreen] Error loading subtitles: $e');
    }
  }

  void _loadSourceSubtitles(List<SubtitleVariant> subs) {
    if (subs.isEmpty) return;
    final Map<String, List<SubtitleVariant>> grouped = {};
    for (final s in subs) {
      grouped.putIfAbsent(s.language, () => []).add(s);
    }
    final sourceGroups = grouped.entries.map((e) {
      return SubtitleLanguageGroup(language: e.key, variants: e.value);
    }).toList();
    _subtitleGroups = _mergeSubtitleGroups(_subtitleGroups, sourceGroups);
    debugPrint(
      '[PlayerScreen] Loaded ${subs.length} direct stream subtitles across ${sourceGroups.length} language groups',
    );
  }

  static List<SubtitleLanguageGroup> _mergeSubtitleGroups(
    List<SubtitleLanguageGroup> existing,
    List<SubtitleLanguageGroup> incoming,
  ) {
    final Map<String, List<SubtitleVariant>> map = {};
    for (final g in existing) {
      map.putIfAbsent(g.language, () => []).addAll(g.variants);
    }
    for (final g in incoming) {
      final list = map.putIfAbsent(g.language, () => []);
      for (final v in g.variants) {
        if (!list.any((existingV) => existingV.downloadUrl == v.downloadUrl)) {
          list.add(v);
        }
      }
    }
    final sortedKeys = map.keys.toList()..sort((a, b) => a.compareTo(b));
    return sortedKeys
        .map(
          (lang) => SubtitleLanguageGroup(language: lang, variants: map[lang]!),
        )
        .toList();
  }

  void _startHideControlsTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted &&
          _isPlaying &&
          !_isHoveringUI &&
          !_isScrubbing &&
          // Any floating overlay keeps the HUD up: hiding it would drop focus
          // back to the page node and pull the ring out of whatever the user
          // just opened.
          !_overlayIsOpen) {
        setState(() => _showControls = false);
        // Hand focus back to the page node. While the HUD is up a control may
        // hold focus, and the shortcuts deliberately stand down then so the
        // arrows traverse those controls; if that focus lingered after the HUD
        // went away, the shortcuts would stay dead.
        _pageFocusNode.requestFocus();
      }
    });
  }

  /// Records the dock's laid-out height for the skip button's offset. Runs
  /// after a frame the dock built in; rebuilds only when the height moved.
  void _syncDockHeight() {
    if (!mounted) return;
    final h = _transportKey.currentContext?.size?.height;
    if (h == null || (h - (_dockHeight ?? 0)).abs() < 0.5) return;
    setState(() => _dockHeight = h);
  }

  /// Hands focus to the transport, so an open HUD lands on a control a remote can
  /// act on instead of on the page node, which nothing can be traversed out of.
  ///
  /// A no-op on a pointer device, where the page node deliberately keeps focus
  /// and the arrow keys are the player's own; and a no-op while the HUD is
  /// hidden, because an invisible control must not take focus.
  void _focusHudEntry() {
    if (!FormFactorService.hasRemoteInput || !_showControls) return;
    // After the frame: hidden chrome is excluded from focus, and the rebuild
    // that lifts the exclusion has not run yet when the HUD is just revealed.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_showControls) return;
      _hudEntryFocusNode.requestFocus();
    });
  }

  /// Whether one of the player's own controls holds focus.
  ///
  /// This is the question the remote contract's gate asks, and it is not the
  /// same as "does the page node hold focus": on a television the route's own
  /// focus is what the page node reports, so that question was false with the
  /// HUD up and nothing in it focused - the state a D-pad report describes as a
  /// player whose visible controls answer no key at all. Asking it of the
  /// controls themselves is true exactly when the shortcuts must stand down, and
  /// false whenever they should run.
  ///
  /// The floating menus, the two side panels and the sync bar are the case this
  /// overlay clause misses - measured on the television emulator: the aspect
  /// menu stood open with focus still on its trigger, and every arrow went to
  /// the transport or off it, so the menu could be seen but never entered. Each
  /// clause is gated on its overlay being open: a stale anchor from a menu that
  /// just closed must not answer for a control that replaced it.
  bool get _overlayHasFocus {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (_showStyleModal &&
        focusedElementIsUnder(
          focused: focused,
          ancestor: _activeMenuKey.currentContext,
        )) {
      return true;
    }
    if (_panel.isOpen &&
        focusedElementIsUnder(
          focused: focused,
          ancestor: _panelKey.currentContext,
        )) {
      return true;
    }
    if (_showSubSyncBar &&
        focusedElementIsUnder(
          focused: focused,
          ancestor: _subSyncKey.currentContext,
        )) {
      return true;
    }
    return false;
  }

  bool get _playerControlHasFocus =>
      _overlayHasFocus ||
      focusedElementIsUnder(
        focused: FocusManager.instance.primaryFocus?.context,
        ancestor: _transportKey.currentContext,
      ) ||
      focusedElementIsUnder(
        focused: FocusManager.instance.primaryFocus?.context,
        ancestor: _topBarKey.currentContext,
      ) ||
      focusedElementIsUnder(
        focused: FocusManager.instance.primaryFocus?.context,
        ancestor: _loadingOverlayKey.currentContext,
      );

  /// Hands focus back to the page node when the stalled overlay goes away.
  ///
  /// Its actions are the only controls on screen while it is up, so one of them
  /// holds focus; taking them away would otherwise drop focus to the route's
  /// scope, whose rect is the whole screen and whose key handler is not this
  /// page's - so every arrow would go dead, exactly as it did before
  /// [_focusHudEntry] existed. Called while the overlay is still in the tree, so
  /// the question below is asked of a node that is still attached.
  void _restoreFocusFromStallOverlay() {
    if (!_stallActionFocusNode.hasFocus) return;
    _pageFocusNode.requestFocus();
  }

  void _toggleControls() {
    if (_showTextSyncOverlay || _panel.isOpen || _showStyleModal) return;
    setState(() => _showControls = !_showControls);
    if (_showControls) {
      _startHideControlsTimer();
      _focusHudEntry();
    }
  }

  void _handlePointerActivity() {
    if (_isLoading) return;
    if (!_showControls) setState(() => _showControls = true);

    final now = DateTime.now();
    if (_lastPointerTimerReset == null ||
        now.difference(_lastPointerTimerReset!) >=
            const Duration(milliseconds: 250)) {
      _lastPointerTimerReset = now;
      _startHideControlsTimer();
    }
  }

  void _onPanelChanged() {
    if (mounted) setState(() {});
  }

  /// The entry every dock tool, top-strip item and pill calls. The open tab's
  /// own entry closes the panel; another tab's switches to it and keeps the
  /// control the panel was first opened from.
  void _togglePanel(PlayerPanelTab tab, {FocusNode? opener}) {
    if (_panel.tab == tab) {
      _closePanel();
      return;
    }
    // The user is choosing by hand: stop taking sources away from them.
    _abandonResumeChain();
    _showPanelTab(tab, opener: opener);
  }

  /// Opens the panel on [tab], or switches to it when already open. The panel
  /// puts the ring on its tab strip itself (Sources and Episodes on a row).
  void _showPanelTab(PlayerPanelTab tab, {FocusNode? opener}) {
    if (_panel.isOpen) {
      _panel.select(tab);
      return;
    }
    _hideTimer?.cancel();
    setState(() {
      _showStyleModal = false;
      _showSubSyncBar = false;
      _showTextSyncOverlay = false;
      _showControls = true;
    });
    _panel.open(tab, opener: opener);
  }

  /// Closes the panel and hands focus back to whatever opened it.
  ///
  /// The opener is claimed before the panel goes, so the panel does not try
  /// to return focus itself while the HUD is still outside the traversal.
  void _closePanel() {
    final tab = _panel.tab;
    if (tab == null) return;
    final opener = _panel.takeOpener();
    _panel.close();
    _startHideControlsTimer();
    _restoreFocusAfterPanel(opener, tab);
  }

  /// Closes the panel with no focus hand-back, for paths that move focus on
  /// themselves (a stream switch, the lock).
  void _dismissPanel() {
    _panel.takeOpener();
    _panel.close();
  }

  /// After the frame that re-includes the HUD, puts the ring on [opener], else
  /// on the dock tool for [tab], else on the play key.
  ///
  /// The 3a bug this answers: the focused row is disposed with the overlay, and
  /// the D-pad layer treats a plain `requestFocus` that follows as Flutter's
  /// fallback and moves the ring to the stop nearest the vanished row - the top
  /// strip. `Dpad.giveFocus` marks the choice as deliberate.
  void _restoreFocusAfterPanel(FocusNode? opener, PlayerPanelTab? tab) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _overlayIsOpen || !FormFactorService.hasRemoteInput) {
        return;
      }
      final target = firstFocusable([
        // The page node is never a place to stand on a television.
        if (!identical(opener, _pageFocusNode)) opener,
        _panelToolNodes[tab],
      ]);
      if (target != null) {
        Dpad.giveFocus(target);
      } else {
        _focusHudEntry();
      }
    });
  }

  /// Opens the Sources tab at once for a failed or stalled stream, whatever
  /// the chrome is doing. The control that asked (a stall action) goes away,
  /// so closing returns to the play key.
  void _openSourcesForRecovery() {
    _showPanelTab(PlayerPanelTab.sources, opener: _hudEntryFocusNode);
  }

  /// Hands the ring to [anchor]'s overlay on the next frame.
  ///
  /// A menu or panel does not exist in the tree yet at the moment its flag
  /// flips, so the walk has to wait for the frame that builds it.
  void _focusOverlayAfterFrame(GlobalKey anchor) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusOverlayEntry(anchor);
    });
  }

  /// Moves the ring to the first control inside the overlay under [anchor].
  ///
  /// The overlay is a plain subtree with no focus entry of its own, so the
  /// first focusable descendant in document order - the Close button row of a
  /// menu, the first row of a panel - is where a remote expects to stand on
  /// arrival. Document order, not the framework's first-focus heuristic,
  /// because the framework has none for a subtree that never asked.
  void _focusOverlayEntry(GlobalKey anchor) {
    final anchorElement = anchor.currentContext;
    if (anchorElement is! Element) return;
    // `Focus.maybeOf` answers with the nearest *ancestor* node as readily as a
    // descendant one, and the anchor's nearest ancestor is the page node - which
    // is focusable and laid out, so it would win the walk below and the ring
    // would never leave the bar. Only nodes whose element really sits inside the
    // overlay are candidates.
    bool insideAnchor(FocusNode node) {
      var found = false;
      node.context?.visitAncestorElements((ancestor) {
        if (identical(ancestor, anchorElement)) {
          found = true;
          return false;
        }
        return true;
      });
      return found;
    }

    // The panel's own extent. A control cannot be larger than the panel it
    // sits in, and the walk needs that to reject a node whose rect is not a
    // real box: an unconstrained one reports `100000x100000` from the corner
    // of the panel - measured on the television, where entering the subtitle
    // menu landed the ring on it and the first centre press did nothing.
    final anchorBox = anchorElement.renderObject;
    Rect? anchorRect;
    if (anchorBox is RenderBox && anchorBox.hasSize) {
      anchorRect = MatrixUtils.transformRect(
        anchorBox.getTransformTo(null),
        Offset.zero & anchorBox.size,
      );
    }

    // The walk goes over focus nodes, never over elements: `Focus.maybeOf`
    // registers its context as a dependent of the enclosing
    // `_FocusInheritedScope`, and a dependency made from a diagnostic is not a
    // dependency the element tree keeps - when the menu rebuilt, `notifyClients`
    // asserted that a dependent was no longer a descendant, Flutter replaced the
    // menu with a `RenderErrorBox` (`100000x100000`), and that box took the focus
    // request. Measured on the television: the header rendered, the body was an
    // error box, and every arrow press landed on the box.
    final rootScope = FocusManager.instance.rootScope;
    FocusNode? target;
    for (final node in rootScope.descendants) {
      if (!insideAnchor(node)) continue;
      if (!_isOverlayEntry(node, within: anchorRect)) continue;
      target = node;
      break;
    }
    if (target != null) Dpad.giveFocus(target);
  }

  /// A node the ring may be handed to: focusable, traversable, attached, and
  /// drawing a real box inside [within] when that is known.
  bool _isOverlayEntry(FocusNode node, {Rect? within}) {
    if (node.context == null || !node.canRequestFocus || node.skipTraversal) {
      return false;
    }
    final rect = node.rect;
    if (rect == Rect.zero || !rect.isFinite) return false;
    if (within == null) return true;
    // Half a pixel of slack: the panel's own border and the ring's outset are
    // not part of the control's box.
    final slack = within.inflate(0.5);
    return slack.contains(rect.topLeft) &&
        slack.contains(rect.bottomRight - const Offset(0.01, 0.01));
  }

  /// Whether any floating overlay is open: a menu, a side panel, or a bar.
  ///
  /// Also the gate on HUD focus. The panels paint over a scrim while the HUD
  /// behind it stays mounted, and `IgnorePointer` makes that HUD untappable
  /// but not untraversable - measured on the television, DOWN from the
  /// episodes panel's last row put the ring on the volume slider behind the
  /// scrim. The HUD leaves the focus tree while this is true.
  bool get _overlayIsOpen =>
      _panel.isOpen ||
      _showStyleModal ||
      _showSubSyncBar ||
      _showTextSyncOverlay;

  /// BACK and `escape` on a remote: close what the ring is in, one level per
  /// press - the style modal (back to its Style row), the sync bar or text
  /// sync (back to the Subtitles tool), then the panel (back to its opener).
  ///
  /// The player answers that here rather than in each overlay, because only
  /// the screen knows which overlays are open and which control to hand back to.
  void _closeOverlaysAndRefocus() {
    final sinceModal = _styleModalClosedAt == null
        ? null
        : DateTime.now().difference(_styleModalClosedAt!);
    // One BACK press reaches here twice on Android (the key and the back
    // gesture commit). The first closes the style modal; the second must not
    // go on to close the panel under it.
    if (sinceModal != null && sinceModal < const Duration(milliseconds: 400)) {
      return;
    }
    if (_showStyleModal) {
      // The modal hands focus back to the Style row as it goes.
      _styleModalClosedAt = DateTime.now();
      setState(() => _showStyleModal = false);
      return;
    }
    if (_showSubSyncBar || _showTextSyncOverlay) {
      setState(() {
        _showSubSyncBar = false;
        _showTextSyncOverlay = false;
      });
      _restoreFocusAfterPanel(null, PlayerPanelTab.subtitles);
      return;
    }
    if (_panel.handleBack()) return;
    _closePanel();
  }

  void _selectEmbeddedSubtitle(PlayerEmbeddedSubtitle embedded) {
    SubtitleService().deleteSubtitleFile(_currentSubtitlePath);
    _clearTimingKey();
    setState(() {
      _selectedEmbeddedSubtitleIndex = embedded.index;
      _currentSubtitleVariant = SubtitleVariant(
        providerName: 'Embedded',
        language: embedded.language ?? 'Embedded',
        title: embedded.title,
        downloadUrl: '',
        format: 'ass',
      );
      _isSubtitleEnabled = true;
      _currentSubtitlePath = null;
      _currentCues = [];
    });

    _requestEmbeddedSubtitle(
      embedded.index,
      title: embedded.title,
      language: embedded.language,
    );
    _setSubtitleScale(_subtitleScale);
    _applyMpvSubtitleStyling();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Switched to embedded subtitle: ${embedded.title}'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _disableSubtitles() {
    SubtitleService().deleteSubtitleFile(_currentSubtitlePath);
    _clearTimingKey();
    setState(() {
      _isSubtitleEnabled = false;
      _currentSubtitleVariant = null;
      _selectedEmbeddedSubtitleIndex = null;
      _currentSubtitlePath = null;
      _currentCues = [];
    });
    _requestNoSubtitle();
  }

  // ── Subtitle timing memory ────────────────────────────────────────────────
  //
  // The delay a viewer settles on (a nudge, a cue-sync pick, a speech-sync save) is kept per
  // title, episode and subtitle file, and put back when that file loads for that title again.

  /// The memory key of the external subtitle being shown, or null (none, or an embedded one).
  String? _timingKey;
  Timer? _timingTimer;

  String _timingKeyFor(SubtitleVariant v) => SubtitleTimingMemory.keyFor(
    title: widget.detail?.id ?? widget.title,
    season: _currentEpisode?.season,
    episode: _currentEpisode?.episode,
    subtitleId: SubtitleTimingMemory.subtitleId(v),
  );

  /// Writes a delay still waiting out its pause, then stops watching the subtitle.
  void _clearTimingKey() {
    _flushTiming();
    _timingKey = null;
  }

  void _flushTiming() {
    final key = _timingKey;
    if (_timingTimer == null || key == null) return;
    _timingTimer!.cancel();
    _timingTimer = null;
    unawaited(SubtitleTimingMemory.remember(key, _subtitleDelayMs / 1000.0));
  }

  /// The delay moved by the viewer: remembered once it has been still for a moment.
  void _scheduleTimingMemory() {
    if (_timingKey == null) return;
    _timingTimer?.cancel();
    _timingTimer = Timer(const Duration(seconds: 1), _flushTiming);
  }

  /// Puts back the delay remembered for [variant], if any, and says so with an Undo.
  Future<void> _restoreRememberedTiming(SubtitleVariant variant, String key) async {
    final saved = await SubtitleTimingMemory.recall(key);
    if (saved == null || !mounted || !identical(_currentSubtitleVariant, variant)) return;
    final before = _subtitleDelayMs / 1000.0;
    if ((saved - before).abs() < 0.05) return;
    await _applyLiveDelay(saved, remember: false);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Subtitle timing restored (${saved > 0 ? '+' : ''}${saved.toStringAsFixed(1)}s)'),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            if (!mounted || !identical(_currentSubtitleVariant, variant)) return;
            unawaited(_applyLiveDelay(before, remember: false));
            unawaited(SubtitleTimingMemory.forget(key));
          },
        ),
      ),
    );
  }

  Future<void> _loadSubtitle(SubtitleVariant variant) async {
    SubtitleService().deleteSubtitleFile(_currentSubtitlePath);
    _clearTimingKey();
    _currentSubtitleVariant = variant;
    _selectedEmbeddedSubtitleIndex = null;
    _isSubtitleEnabled = true;
    _requestNoSubtitle();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Downloading ${variant.language} subtitle...'),
          duration: const Duration(seconds: 2),
        ),
      );
    }

    final path = await SubtitleService().downloadSubtitle(variant);
    if (path == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to download subtitle')),
        );
      }
      return;
    }

    try {
      final file = File(path);
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        final content = SubtitleParser.decodeBytesWithFallback(bytes);
        final parseResult = SubtitleParser.parse(content);
        _currentCues = parseResult.cues;
        _currentSubFormat = parseResult.format;
      }
    } catch (e) {
      debugPrint('[PlayerScreen] Subtitle cues parse error: $e');
    }

    _currentSubtitlePath = path;
    final resolvedUri = _resolveSubtitleUri(path);
    _requestExternalSubtitle(resolvedUri, title: variant.language);
    _setSubtitleScale(_subtitleScale);
    _applyMpvSubtitleStyling();

    if (_subtitleDelayMs != 0) {
      await _applyLiveDelay(_subtitleDelayMs / 1000.0, remember: false);
    }

    final timingKey = _timingKeyFor(variant);
    _timingKey = timingKey;
    unawaited(_restoreRememberedTiming(variant, timingKey));

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${variant.language} subtitle loaded (${_currentCues.length} lines)',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  String _resolveSubtitleUri(String pathOrUrl) {
    if (pathOrUrl.startsWith('http://') || pathOrUrl.startsWith('https://')) {
      return pathOrUrl;
    }
    try {
      final file = File(pathOrUrl);
      if (file.existsSync()) {
        final canonicalPath = file.resolveSymbolicLinksSync();
        return Uri.file(canonicalPath).toString();
      }
    } catch (_) {}

    final uri = Uri.tryParse(pathOrUrl);
    if (uri != null &&
        uri.hasScheme &&
        !(Platform.isWindows &&
            RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(pathOrUrl))) {
      return pathOrUrl;
    }
    return Uri.file(pathOrUrl).toString();
  }

  void _setSubtitleScale(double scale) {
    final clamped = scale.clamp(0.5, 3.0);
    setState(() => _subtitleScale = clamped);
    // The persisted value is written either way: the slider is a setting, and
    // it has to be waiting when mpv opens the next stream. Only the live apply
    // is mpv's, because it is `sub-scale` on libmpv.
    PlayerSettings.setSubScale(
      clamped,
      player: _engine == null ? _player : null,
    );
  }

  /// Live-applies the libmpv subtitle styling to a running player.
  ///
  /// mpv only, and not just because the properties do not exist elsewhere:
  /// Media3's renderer draws subtitles itself, so a styling change made while it
  /// is driving is stored and visibly ignored. The settings screen is the place
  /// that has to ask before offering the choice; here the write is simply
  /// skipped.
  void _applyMpvSubtitleStyling() {
    if (_engine != null) return;
    PlayerSettings.applySubtitleStyling(_player);
  }

  /// Shifts the subtitle track in time, live.
  ///
  /// `sub-delay` is libmpv's, so on Media3 this is a no-op rather than a
  /// silently wrong offset: the app's own sync bar bakes the shift into the
  /// cues instead, which is the only route that survives an engine change.
  ///
  /// [remember] is false for a delay the app puts back itself rather than one the viewer set.
  Future<void> _applyLiveDelay(double delaySec, {bool remember = true}) async {
    _subtitleDelayMs = delaySec * 1000.0;
    if (remember) _scheduleTimingMemory();
    _subtitleDelayN.value = delaySec;
    if (mounted) setState(() {});
    if (_engine != null) return;
    final np = _player.platform as dynamic;
    try {
      np.setProperty('sub-delay', delaySec.toString());
    } catch (e) {
      debugPrint('[PlayerScreen] applyLiveDelay error: $e');
    }
  }

  Future<void> _saveTextSyncedCues(
    List<SubCue> syncedCues,
    double offsetSec,
  ) async {
    final shift = SubtitleTimingMemory.uniformShift(_currentCues, syncedCues);
    final timingKey = _timingKey;
    if (shift != null && timingKey != null) {
      _timingTimer?.cancel();
      _timingTimer = null;
      unawaited(SubtitleTimingMemory.remember(timingKey, shift));
    }
    _currentCues = syncedCues;
    _subtitleDelayN.value = 0;
    _subtitleDelayMs =
        0.0; // Reset live delay since timestamps are now permanently baked into cues
    if (_currentSubtitlePath != null) {
      final content = _currentSubFormat == SubFormat.vtt
          ? SubtitleParser.toVtt(syncedCues)
          : SubtitleParser.toSrt(syncedCues);
      final ext = _currentSubFormat == SubFormat.vtt ? 'vtt' : 'srt';
      final cleanBase = _currentSubtitlePath!.replaceAll(
        RegExp(r'(_delayed.*|_synced.*)?\.(srt|vtt)$', caseSensitive: false),
        '',
      );
      final newPath =
          '${cleanBase}_synced_${DateTime.now().millisecondsSinceEpoch}.$ext';
      final oldPath = _currentSubtitlePath;
      await File(newPath).writeAsString(content, flush: true);
      _currentSubtitlePath = newPath;
      _requestExternalSubtitle(_resolveSubtitleUri(newPath));
      if (oldPath != null && oldPath != newPath) {
        SubtitleService().deleteSubtitleFile(oldPath);
      }
      _setSubtitleScale(_subtitleScale);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Subtitle timing synchronized and saved!'),
          ),
        );
      }
    }
  }

  void _onControllerError(dynamic err) {
    if (!mounted) return;
    final errorMsg = err.toString();
    final lower = errorMsg.toLowerCase();

    // 0. Hardware decoder / shader pipeline error detection & recovery.
    // A decoder fault, so a different decoder is the remedy - at a frame size
    // that can afford one (see PlayerWatchdogPolicy). Every classifier below
    // reads libmpv and FFmpeg error *text*, so none of them can say anything
    // useful about a Media3 failure; the engine reports its own errors as a
    // ready state and they arrive through [_onEngineError] instead.
    if (_engine == null &&
        PlayerSettings.isHardwareDecoderError(err) &&
        !_decoderRecoveryApplied &&
        PlayerSettings.autoRecoverBlackScreen.value) {
      debugPrint(
        '[PlayerScreen] Hardware decoder error detected in error stream: $errorMsg',
      );
      _recoverFromNoVideo(WatchdogSignal.hardwareDecoderError);
      return;
    }

    // 1. Subtitle track loading errors - non-fatal, notify user briefly without interrupting playback
    if (lower.contains('can not open external file') ||
        lower.contains('subtitle') ||
        lower.contains('sub-add') ||
        lower.contains('.srt') ||
        lower.contains('.vtt') ||
        lower.contains('.ass')) {
      debugPrint(
        '[PlayerScreen] Ignored non-fatal subtitle warning: $errorMsg',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not load subtitle.'),
            duration: Duration(seconds: 3),
          ),
        );
      }
      return;
    }

    // 2. Ignore non-fatal MPV/FFmpeg network and demuxer warnings (e.g. "tcp: ffurl_read returned 0xffffff99")
    if (_engine == null && PlayerSettings.isNonFatalError(err)) {
      debugPrint('[PlayerScreen] Ignored non-fatal player warning: $errorMsg');
      return;
    }

    // 3. Active playback protection:
    // Only routine non-fatal hiccups during ongoing playback (where media has actively loaded and progressed)
    // should be suppressed. Startup errors where media has not loaded must trigger error handling.
    final bool hasActivelyProgressed =
        _duration > Duration.zero &&
        (_position > Duration.zero || _positionValue > Duration.zero) &&
        (_isPlaying || _isPlayingValue);

    final bool isFatalOpenFailure =
        lower.contains('failed to open') ||
        lower.contains('cannot open') ||
        lower.contains('could not open') ||
        lower.contains('failed to recognize file format') ||
        lower.contains('unsupported file format') ||
        lower.contains('server returned 4') ||
        lower.contains('server returned 5') ||
        lower.contains('failed to resolve') ||
        lower.contains('no such host');

    if (hasActivelyProgressed && !isFatalOpenFailure) {
      debugPrint(
        '[PlayerScreen WARNING] Ignored player warning during active playback: $errorMsg',
      );
      return;
    }

    // 4. A refused start time seek is not a dead stream: mpv opened the media
    // and only the position could not be honoured (provider VOD URLs do not
    // advertise seekability). Recover once by reopening without the seek so the
    // user still gets playback, and never let it reach the fatal branch below,
    // which is what made a resume against a non-seekable source feel permanent.
    // Deliberately placed after the active playback guard: when the stream has
    // already progressed that guard returns first, and a refusal that late needs
    // no recovery at all.
    if (_engine == null && PlayerSettings.isSeekRefusedError(err)) {
      debugPrint(
        '[PlayerScreen] Start position seek refused by the stream: $errorMsg',
      );
      CrashBreadcrumbs.stream('seek.refused', title: _currentTitle);
      unawaited(_recoverFromRefusedSeek());
      return;
    }

    // 5. Critical error on dead stream
    CrashBreadcrumbs.error(
      redactTextUrls(errorMsg),
      context: 'PlayerScreen.playback $_currentTitle',
    );
    debugPrint(
      '[PlayerScreen ERROR] Critical player error on dead stream: ${redactTextUrls(errorMsg)}',
    );

    _reportPlaybackFailure('Playback error: $errorMsg');
  }

  /// Puts a dead stream on the actionable failure state: the source panel on an
  /// episode, because there is more than one source to pick from, and the
  /// plain message otherwise.
  ///
  /// Both callers are terminal - the mpv error classifier and the Media3 ready
  /// state - and both used to write this out separately, which is how the two
  /// could drift.
  void _reportPlaybackFailure(String message) {
    if (!mounted) return;
    if (widget.firstHitSearch != null) {
      final SwapDecision decision = _swapPolicy.onFailure(
        _currentSource,
        currentHeight: _decodedHeight,
        keepPosition: _sourceStarted,
      );
      if (_beginSearchSwap(decision)) return;
    }
    if (_currentEpisode != null && widget.detail?.videos.isNotEmpty == true) {
      setState(() {
        _isLoading = false;
        _showControls = true;
        _sourcesEpisode = _currentEpisode;
        _sourcesErrorMessage = '$message Please select another source below.';
      });
      _openSourcesForRecovery();
      return;
    }

    setState(() {
      _isLoading = false;
      _statusMessage = message;
    });
  }

  /// Reopens the current stream without a start position after mpv refused the
  /// seek that a resume asked for.
  ///
  /// A source that cannot seek must still play, so the fallback is "from the
  /// beginning, with a one line notice", never the choose-another-source state
  /// the refusal used to reach. Runs at most once per stream
  /// ([_hasRetriedWithoutSeek], reset by [_initStream]) and only when a resume
  /// offset was actually requested, so it cannot loop.
  ///
  /// Every watchdog is re-armed for this new open on purpose. The abandoned open
  /// left [_positionAtStreamOpen] at the resume offset while the playhead is
  /// back at zero, and the frame watchdog measures elapsed playback against that
  /// baseline: with the stale value its grace window can never be reached, so
  /// the stream would get no black-screen or startup-stall recovery at all. The
  /// buffering stall timer is dropped because a buffer latch raised by the
  /// abandoned load would otherwise fire the "not responding" overlay over the
  /// new one, and the open watchdog is restarted because this is a real open()
  /// that can hang like any other.
  Future<void> _recoverFromRefusedSeek() async {
    if (_hasRetriedWithoutSeek) return;
    final Duration? requested = _seekTarget;
    final String? url = _activeStreamUrl;
    if (url == null || requested == null || requested <= Duration.zero) return;
    _hasRetriedWithoutSeek = true;
    // Never ask this stream for a position again, so the refusal cannot repeat.
    _seekTarget = Duration.zero;

    debugPrint(
      '[PlayerScreen] Reopening $_currentTitle without a start position so playback can begin',
    );
    CrashBreadcrumbs.stream('seek.refused.reopen', title: _currentTitle);
    _showNotice('This source cannot seek • Starting from the beginning');

    _frameWatchdogTimer?.cancel();
    _cancelOpenWatchdog();
    _bufferingStallTimer?.cancel();
    _bufferingStallTimer = null;
    _startOpenWatchdog();
    _decoderRecoveryApplied = false;
    _notDeliveringNoticeShown = false;
    _hasReceivedFirstVideoFrame = false;
    // Re-arm the source-resolution advisory: a new stream can be a different
    // resolution, and the previous stream's verdict says nothing about it.
    _upscaleHud.hide();
    _advisoryShownFor = null;
    _playbackStartedAt = null;
    _positionAtStreamOpen = Duration.zero;

    try {
      await _openSource(
        ve.EngineRequest(
          url: url,
          headers: _activeHttpHeaders ?? const <String, String>{},
        ),
        applyPreOpen: false,
      );
      _cancelOpenWatchdog();
      // The attempt's stream is open again, so the auto-advance chain may judge
      // it: this reopen resets _positionAtStreamOpen to zero, which is exactly
      // the baseline the chain compares the playhead against.
      _openSettled = true;
      if (_engine == null) {
        await PlayerSettings.applyPostOpenProperties(_player);
        _setSubtitleScale(_subtitleScale);
      }
      _applyVolume(_isMuted ? 0.0 : _volume);
      _requestPlay();
      _startFrameWatchdog();
      _clearStallOverlay();
    } catch (e) {
      // A failed reopen means the source itself is gone. Leave the stall
      // detection armed (open watchdog plus frame watchdog) so the user gets the
      // recovery overlay with its escape actions instead of a silent spinner,
      // and never report this as a seek problem.
      debugPrint(
        '[PlayerScreen] Reopen without a start position failed: ${redactTextUrls('$e')}',
      );
      CrashBreadcrumbs.error(
        redactTextUrls('$e'),
        context: 'PlayerScreen.recoverFromRefusedSeek $_currentTitle',
      );
      _startFrameWatchdog();
    }
  }

  void _applyVolume(double vol, {bool showHud = false}) {
    final clamped = ((vol * 100).round() / 100.0).clamp(
      0.0,
      PlayerVolumeControl.maxVolume,
    );
    setState(() {
      _volume = clamped;
      _isMuted = clamped == 0;
    });

    if (showHud) _volumeHud.show(true);

    _requestVolume(clamped);

    _volumeSaveDebounceTimer?.cancel();
    _volumeSaveDebounceTimer = Timer(const Duration(milliseconds: 350), () {
      PlayerSettings.setSavedVolume(clamped);
    });
  }

  void _applyBrightness(double val, {bool showHud = false}) {
    final clamped = ((val * 100).round() / 100.0).clamp(0.0, 1.5);
    setState(() {
      _brightness = clamped;
    });

    if (showHud) _brightnessHud.show(true);

    // `brightness` is an mpv video filter. The scrim above the video - which is
    // what the user sees - is a Flutter overlay and still applies on either
    // engine, so the screen darkens as it always did; only the write is
    // mpv's, and skipping it rather than writing into a void is the point.
    if (_engine != null) return;
    try {
      final np = _player.platform as dynamic;
      final mpvBrightness = ((clamped - 1.0) * 100).round().clamp(-100, 100);
      np.setProperty('brightness', mpvBrightness.toString());
    } catch (_) {}
  }

  void _toggleMute({bool showHud = false}) {
    if (_volume > 0 && !_isMuted) {
      _lastVolumeBeforeMute = _volume;
      setState(() {
        _isMuted = true;
      });
      _requestVolume(0);
    } else {
      final restore = _lastVolumeBeforeMute > 0 ? _lastVolumeBeforeMute : 1.0;
      setState(() {
        _volume = restore;
        _isMuted = false;
      });
      _requestVolume(restore);
    }

    if (showHud) _volumeHud.show(true);
  }

  void _togglePlayPause() {
    // The auto-advance chain reads this: a stream the user paused is not a
    // stream that failed to deliver.
    _pausedByUser = _isPlaying;
    if (_pausedByUser) {
      _stallSwapTimer?.cancel();
      _stallSwapTimer = null;
    } else if (widget.firstHitSearch != null &&
        _wasBuffering &&
        _sourceStarted) {
      _stallSwapTimer?.cancel();
      _stallSwapTimer = Timer(
        SourceSwapPolicy.stallTimeout,
        _onStallSwapElapsed,
      );
    }
    _requestPlayOrPause();
    _startHideControlsTimer();
  }

  void _seekRelative(Duration offset) {
    // From where a run of skips is heading, so held or repeated presses add up.
    final cur = _seekBurst.target ?? _positionValue;
    final dur = _durationValue;
    final target = cur + offset;
    final clamped = target < Duration.zero
        ? Duration.zero
        : (dur > Duration.zero && target > dur ? dur : target);
    _requestSeek(clamped);
    _startHideControlsTimer();
  }

  /// The [Video] the sources panel scrapes for. Movies have no episode, so a
  /// stand-in is built from the detail - the panel only needs its id/title.
  Video? get _sourcesTarget {
    if (_currentEpisode != null) return _currentEpisode;
    final detail = widget.detail;
    if (detail != null) {
      return Video(id: detail.id, title: detail.name);
    }
    return Video(id: _currentTitle, title: _currentTitle);
  }

  void _openSourcesPanel() {
    if (_panel.tab == PlayerPanelTab.sources) {
      _closePanel();
      return;
    }
    final target =
        _sourcesTarget ?? Video(id: _currentTitle, title: _currentTitle);
    // The user is choosing a source by hand: stop taking sources away from them.
    _abandonResumeChain();
    setState(() {
      _sourcesEpisode = target;
      _sourcesErrorMessage = null;
    });
    _showPanelTab(PlayerPanelTab.sources);
  }

  /// The provider/quality/addon line the stalled panel shows under its body.
  ///
  /// Built from the source that failed, because "which source" is the one thing
  /// the viewer cannot recover from a panel that only says the stream died.
  /// Identical parts are dropped once: a ZPlayHTTP source often reports the
  /// provider as its addon too, and `Provider · Provider · 1080p` reads as a bug.
  String? get _sourceContext {
    final List<String> parts = <String>[];
    void add(String? value) {
      final String trimmed = value?.trim() ?? '';
      if (trimmed.isEmpty || parts.contains(trimmed)) return;
      parts.add(trimmed);
    }

    final StreamSource source = _currentSource;
    final String provider = source.providerLabel;
    add(provider);
    add(source.quality);
    // A built-in ZPlayHTTP source is already labelled `ZPlayHTTP · <name>`, so
    // adding the addon again would print the provider twice in one line.
    if (!provider.toLowerCase().contains(source.addonName.toLowerCase())) {
      add(source.addonName);
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// [Video]s are cached per episode, under the key the sources panel uses.
  String _sourceCacheKey(Video target) =>
      '${target.season ?? 1}:${target.episode ?? 1}';

  /// Probes the ranked alternatives and opens the first one that answers.
  ///
  /// This is the stalled overlay's primary action. A viewer on this panel has
  /// already lived through the automatic recovery, so the honest answer is not
  /// "pick another source yourself" - it is to walk the ranking the provider
  /// already gave us. Rank order is preserved ([BestSourceFinder]), so the
  /// source that opens is the best remaining one that works, not merely a live
  /// one.
  Future<void> _findBestSource() async {
    if (_findingBestSource) return;
    final Video? target = _sourcesTarget;
    if (target == null) return;
    // The automatic chain and this search would otherwise race each other onto
    // the same player.
    _abandonResumeChain();

    final int run = ++_findSourceRun;
    setState(() {
      _findingBestSource = true;
      _findSourceProgress = 'Looking for sources…';
      _streamStalled = true;
      _isLoading = true;
    });

    try {
      final List<StreamSource> candidates = <StreamSource>[
        ...?widget.alternatives,
      ];
      final List<StreamSource>? cached =
          _cachedSourcesByEpisode[_sourceCacheKey(target)];
      if (cached != null) candidates.addAll(cached);
      // Only pay for a scrape when what was handed over is too thin to search.
      if (candidates.length < 2) {
        candidates.addAll(await _scrapeSourcesFor(target));
      }
      // A stall that ended while the scrape ran (a frame arrived, the viewer
      // left, another source opened) makes this answer irrelevant.
      if (!mounted || run != _findSourceRun || !_streamStalled) return;

      final List<StreamSource> prepared = BestSourceFinder.prepare(
        candidates,
        exclude: _currentSource,
      );
      if (prepared.isEmpty) {
        setState(() => _statusMessage = 'No sources found for this title.');
        return;
      }

      final StreamSource? found = await BestSourceFinder.find(
        prepared,
        // A stall is why this search exists; the moment the stall is gone (a
        // frame arrived, the user left, another source opened) the answer is
        // worthless.
        isCancelled: () => !mounted || !_streamStalled || run != _findSourceRun,
        onProgress: (checked, total) {
          if (!mounted || run != _findSourceRun || !_findingBestSource) return;
          setState(() => _findSourceProgress = 'Testing $checked of $total…');
        },
      );

      if (!mounted || run != _findSourceRun || !_streamStalled) return;

      if (found != null) {
        setState(() {
          _streamStalled = false;
          _findingBestSource = false;
          _findSourceProgress = null;
          _isLoading = true;
          _statusMessage = 'Opening ${found.providerLabel}…';
        });
        // The panel's action is about to be replaced by the loading branch,
        // which has nothing to focus: hand the remote back to the page rather
        // than leave it on a node that no longer exists.
        _restoreFocusFromStallOverlay();
        _switchStream(found, target);
      } else {
        setState(() {
          _findingBestSource = false;
          _findSourceProgress = null;
          _isLoading = true;
          _streamStalled = true;
          _statusMessage =
              'No working source found - every provider refused to open.';
        });
      }
    } finally {
      // Every exit - found, nothing found, cancelled, threw - has to take this
      // run's flag down, or the panel keeps a spinner for a search that ended.
      if (mounted && run == _findSourceRun && _findingBestSource) {
        setState(() {
          _findingBestSource = false;
          _findSourceProgress = null;
        });
      }
    }
  }

  /// Stops the search without touching the stall.
  ///
  /// The overlay stays up on purpose: the stream is still dead, and only the
  /// walking stopped. The bumped run makes the batch already in flight a no-op
  /// when it settles.
  void _cancelFindBestSource() {
    if (!_findingBestSource) return;
    _findSourceRun++;
    setState(() {
      _findingBestSource = false;
      _findSourceProgress = null;
    });
  }

  /// One fresh scrape for [target], with the sources panel's own arguments.
  ///
  /// Asked for only when the ranking handed over is too thin to search, because
  /// a scrape costs seconds. The 12 s cap is part of the search rather than a
  /// separate watchdog: a provider that never closes its stream would otherwise
  /// hold the panel on "Looking for sources…" indefinitely.
  Future<List<StreamSource>> _scrapeSourcesFor(Video target) async {
    final MovieDetail? detail = widget.detail;
    final List<StreamSource> collected = <StreamSource>[];
    StreamSubscription<StreamSource>? subscription;
    try {
      subscription = StreamService.fetchStreamsForTargetAddon(
        targetAddonName: _currentSource.addonName,
        type: detail?.type ?? 'tv',
        id: target.id.isNotEmpty
            ? target.id
            : '${detail?.id ?? ''}:${target.season ?? 1}:${target.episode ?? 1}',
        title: detail?.name ?? target.title,
        year: int.tryParse(detail?.year ?? ''),
        season: target.season,
        episode: target.episode,
        genres: detail?.genres,
        // Same fan-out the sources panel asks for: the point is alternatives to
        // the source that just died, its own provider included.
        allProviders: true,
      ).listen(collected.add);
      await subscription.asFuture<void>().timeout(const Duration(seconds: 12));
    } catch (_) {
      // A scrape that fails or times out contributes what it delivered: a
      // partial list is still a ranking worth searching.
    } finally {
      await subscription?.cancel();
    }
    return collected;
  }

  void _onEpisodeChosen(Video episode) {
    // Opens the sources tab for another episode: hand source choice back. The
    // Sources pane lands the ring on its first source as it slides in.
    _abandonResumeChain();
    _nextRun++;
    setState(() {
      _sourcesEpisode = episode;
      _sourcesErrorMessage = null;
    });
    _showPanelTab(PlayerPanelTab.sources);
  }

  void _onBackToEpisodes() {
    setState(() => _sourcesErrorMessage = null);
    _showPanelTab(PlayerPanelTab.episodes);
  }

  void _playNewSource(StreamSource newSource, Video episode) {
    // The user picked a source: the recovery chain is over.
    _abandonResumeChain();
    _nextRun++;
    _dismissPanel();
    setState(() => _sourcesErrorMessage = null);
    _switchStream(newSource, episode);
  }

  /// [resumeAt] forces the open offset instead of deriving it from the live
  /// playhead. Only the auto-advance chain passes it: a movie resume carries a
  /// stand-in [Video] whose id never matches [_currentEpisode], and a dead
  /// attempt leaves no playhead to fall back on, so both would otherwise open
  /// at zero and lose the user's place.
  void _switchStream(
    StreamSource newSource,
    Video newEpisode, {
    Duration? resumeAt,
  }) async {
    CrashBreadcrumbs.stream('switch', title: newEpisode.title);
    _startTimeoutTimer?.cancel();
    _startTimeoutTimer = null;
    _stallSwapTimer?.cancel();
    _stallSwapTimer = null;
    _fallbackRun++;
    // Continue from where the user actually is. Re-sending the original resume
    // offset would jump backwards, and it is the offset the rejected source may
    // have refused to seek to in the first place. A different episode starts
    // from the beginning instead: the previous episode's position means nothing
    // there. A movie has no episode of its own, so its identity comes from the
    // detail, which is also the stand-in the sources panel switches with.
    final String? currentId = _currentEpisode?.id ?? widget.detail?.id;
    _seekTarget =
        resumeAt ??
        (newEpisode.id == currentId
            ? (_position > Duration.zero ? _position : _positionValue)
            : null);
    _progressSaveTimer?.cancel();
    _frameWatchdogTimer?.cancel();
    _cancelOpenWatchdog();
    _bufferingStallTimer?.cancel();
    _resumeAdvanceTimer?.cancel();
    _fallbackNoticeTimer?.cancel();
    _fallbackNoticeText = null;
    _hideUpNext();
    _savePlaybackProgress();
    _sendFinalScrobble();

    final prevVariant = _currentSubtitleVariant;
    final wasSubEnabled = _isSubtitleEnabled;
    SubtitleService().deleteSubtitleFile(_currentSubtitlePath);
    _cachedSourcesByEpisode.clear();
    try {
      // Bounded so a hung open cannot trap a start-timeout swap behind the
      // same non-reentrant lock _handleBack already guards against.
      await _requestStop().timeout(const Duration(seconds: 3));
    } catch (_) {}

    _dismissPanel();
    setState(() {
      _currentSource = newSource;
      if (newEpisode.id != _currentEpisode?.id) _upNextDismissedFor = null;
      _upNext = null;
      _upNextOpener = null;
      _currentEpisode = newEpisode;
      final showName = widget.detail?.name ?? widget.title;
      _isLoading = true;
      if (newEpisode.season == null && newEpisode.episode == null) {
        // A movie has no episode numbering to build a label from.
        _currentTitle = showName;
        _statusMessage = 'Buffering ${newSource.displayTitle}...';
      } else {
        final epNum = newEpisode.episode ?? 1;
        final sNum = newEpisode.season ?? 1;
        _currentTitle = '$showName - S${sNum}E$epNum ${newEpisode.title}';
        _statusMessage =
            'Buffering S$sNum:E$epNum - ${newEpisode.title.isNotEmpty ? newEpisode.title : "Episode $epNum"}...';
      }
      _showStyleModal = false;
      _showSubSyncBar = false;
      _showTextSyncOverlay = false;
      _showSkipButton = false;
      _activeSkipSegment = null;
      _skipSegments = [];
      _dbSegments = [];
      _rawChapters = [];
      _railChapters = [];
      _chapterEpoch++;
      _duration = Duration.zero;
      _subtitleGroups = [];
      _currentSubtitlePath = null;
      _clearTimingKey();
      _activeStreamUrl = null;
      _currentCues = [];
      _currentSubtitleVariant = prevVariant;
      _isSubtitleEnabled = wasSubEnabled;
    });

    if (newSource.subtitles != null && newSource.subtitles!.isNotEmpty) {
      _loadSourceSubtitles(newSource.subtitles!);
    }

    // Cleanup previous torrent engine if was P2P
    TorrentStreamService().cleanup();

    _initStream();
  }

  void _fetchSkipSegments() async {
    final int epoch = _chapterEpoch;
    try {
      final detail = widget.detail;
      final showName = widget.detail?.name ?? widget.title;
      final skipData = await SkipSegmentsService.instance.fetchSkipSegments(
        tmdbId: detail?.tmdbId,
        imdbId: (detail != null && detail.id.startsWith('tt'))
            ? detail.id
            : null,
        title: showName,
        year: int.tryParse(detail?.year ?? ''),
        type: detail?.type ?? (_currentEpisode != null ? 'tv' : 'movie'),
        season: _currentEpisode?.season,
        episode: _currentEpisode?.episode,
        durationMs: _durationValue.inMilliseconds,
      );

      if (skipData != null && mounted && epoch == _chapterEpoch) {
        setState(() {
          _dbSegments = skipData.segments;
          _skipSegments = skipData.segments;
        });
        _rebuildChapters();
      }
    } catch (e) {
      debugPrint('[PlayerScreen] Error loading skip segments: $e');
    }
  }

  void _onPlaybackTick(Duration pos) {
    _evaluateUpNext(pos);
    if (_skipSegments.isEmpty) return;

    final dur = _durationValue;

    MediaSkipSegment? matched;
    for (final seg in _skipSegments) {
      if (seg.contains(pos, dur)) {
        matched = seg;
        break;
      }
    }

    if (matched != null) {
      if (!_dismissedSegmentKeys.contains(matched.uniqueKey)) {
        if (_activeSkipSegment?.uniqueKey != matched.uniqueKey) {
          setState(() {
            _activeSkipSegment = matched;
            _showSkipButton = true;
          });
        }
      }
    } else {
      if (_activeSkipSegment != null) {
        setState(() {
          _activeSkipSegment = null;
          _showSkipButton = false;
        });
      }
    }
  }

  void _handleSkipSegment(MediaSkipSegment seg) {
    _dismissedSegmentKeys.add(seg.uniqueKey);
    final target = seg.endMs != null
        ? Duration(milliseconds: seg.endMs!)
        : _durationValue;

    _requestSeek(target + const Duration(milliseconds: 300));

    setState(() {
      _showSkipButton = false;
      _activeSkipSegment = null;
    });
  }

  void _handleDismissSkipSegment(MediaSkipSegment seg) {
    _dismissedSegmentKeys.add(seg.uniqueKey);
    setState(() {
      _showSkipButton = false;
      _activeSkipSegment = null;
    });
  }

  void _savePlaybackProgress() {
    if (widget.detail == null) return;

    final pos = _positionValue.inSeconds;
    final dur = _durationValue.inSeconds;
    if (dur <= 0) return;

    ContinueWatchingService.saveProgress(
      detail: widget.detail!,
      episode: _currentEpisode,
      source: _currentSource,
      positionSeconds: pos,
      totalDurationSeconds: dur,
    );
    _rememberLastSource();
  }

  /// Notes the stream that is actually playing, for resuming on it later.
  void _rememberLastSource() {
    final record = LastSource.fromStream(_currentSource);
    final key = LastSource.keyFor(
      widget.detail!.id,
      season: _currentEpisode?.season,
      episode: _currentEpisode?.episode,
    );
    final sig = '$key|${record.toJson()}';
    if (sig == _rememberedSourceSig) return;
    _rememberedSourceSig = sig;
    unawaited(LastSourceStore.remember(key, record).catchError((_) {}));
  }

  void _updateDiscordRpc({bool? isPaused}) {
    final paused = isPaused ?? !_isPlaying;
    final detail = widget.detail;
    final episode = _currentEpisode;
    final title = detail?.name ?? _currentTitle;
    final poster = widget.backdropUrl ?? detail?.poster ?? detail?.background;

    final type = (detail?.type ?? '').toLowerCase();
    final isAnime =
        type == 'anime' ||
        (detail == null &&
            _currentTitle.toLowerCase().contains('episode') &&
            episode != null);
    final isSeries =
        type == 'series' || type == 'tv' || (!isAnime && episode != null);

    if (isAnime) {
      DiscordRpcService.instance.setWatchingAnime(
        title: title,
        season: episode?.season,
        episode: episode?.episode,
        episodeTitle: episode?.title,
        posterUrl: poster,
        position: _position,
        duration: _duration,
        isPaused: paused,
      );
    } else if (isSeries) {
      DiscordRpcService.instance.setWatchingSeries(
        title: title,
        season: episode?.season,
        episode: episode?.episode,
        episodeTitle: episode?.title,
        posterUrl: poster,
        position: _position,
        duration: _duration,
        isPaused: paused,
      );
    } else {
      DiscordRpcService.instance.setWatchingMovie(
        title: title,
        year: detail?.year,
        posterUrl: poster,
        position: _position,
        duration: _duration,
        isPaused: paused,
      );
    }
  }

  void _sendFinalScrobble() {
    try {
      final detail = widget.detail;
      if (detail == null) return;
      final isColl = detail.isCollection;
      final targetId =
          (_currentEpisode != null && _currentEpisode!.id.startsWith('tt'))
          ? _currentEpisode!.id
          : (detail.id.startsWith('tt')
                ? detail.id
                : (detail.tmdbId ?? detail.id));
      if (targetId.isEmpty) return;
      final s = isColl ? null : _currentEpisode?.season;
      final e = isColl ? null : _currentEpisode?.episode;
      final pos = _positionValue.inSeconds.toDouble();
      final dur = _durationValue.inSeconds.toDouble();
      final progress = (dur > 0 ? (pos / dur) * 100.0 : 0.0).clamp(0.0, 100.0);
      TraktService.instance.isAuthenticated().then((authed) {
        if (authed) {
          TraktService.instance.scrobbleStop(
            targetId,
            progress,
            season: s,
            episode: e,
          );
        }
      });
      SimklService.instance.isAuthenticated().then((authed) {
        if (authed) {
          SimklService.instance.scrobbleStop(
            targetId,
            progress,
            season: s,
            episode: e,
          );
        }
      });
    } catch (_) {}
  }

  Future<void> _stopPlaybackForPop() async {
    _sendFinalScrobble();
    try {
      await _requestStop();
    } catch (_) {}
    try {
      await TorrentStreamService().cleanup();
    } catch (_) {}
  }

  Future<void> _handleBack() async {
    // Bounded on purpose. _stopPlaybackForPop awaits media_kit's process-wide,
    // non-reentrant lock - the same lock a hung open() holds for its whole body -
    // so an unbounded await here could trap the user on a stalled player with the
    // back button as their only escape. Leaving the screen matters more than a
    // tidy stop, so give it a deadline and pop regardless.
    await _stopPlaybackForPop().timeout(
      const Duration(seconds: 3),
      onTimeout: () {},
    );
    if (!mounted) return;
    if (!_wasFullscreenBeforeEntering && WindowService.instance.isFullscreen) {
      WindowService.instance.exitFullscreen();
    }
    Navigator.pop(context);
  }

  @override
  void dispose() {
    CrashBreadcrumbs.stream('stop', title: _currentTitle);
    _seekBurst.cancel();
    _flushTiming();
    for (final s in _subscriptions) {
      s.cancel();
    }
    widget.firstHitSearch?.dispose();
    _progressSaveTimer?.cancel();
    _frameWatchdogTimer?.cancel();
    _cancelOpenWatchdog();
    _bufferingStallTimer?.cancel();
    _resumeAdvanceTimer?.cancel();
    _startTimeoutTimer?.cancel();
    _startTimeoutTimer = null;
    _stallSwapTimer?.cancel();
    _stallSwapTimer = null;
    _fallbackNoticeTimer?.cancel();
    _brightnessHud.dispose();
    _unlockButtonTimer?.cancel();
    _upNextBackGuardTimer?.cancel();
    _upNextPlayNode.dispose();
    _upNextScope.dispose();
    _volumeSaveDebounceTimer?.cancel();
    _volumeHud.dispose();
    _audioHud.dispose();
    _aspectHud.dispose();
    _upscaleHud.dispose();
    _savePlaybackProgress();
    _sendFinalScrobble();
    WakelockPlus.disable();
    _hideTimer?.cancel();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    PlayerSettings.changeNotifier.removeListener(_onPlayerSettingsChanged);
    _positionNotifier.dispose();
    _subtitleDelayN.dispose();
    _bufferNotifier.dispose();
    _pageFocusNode.dispose();
    _hudEntryFocusNode.dispose();
    _stallActionFocusNode.dispose();
    _panel.removeListener(_onPanelChanged);
    _panel.dispose();
    for (final n in _panelToolNodes.values) {
      n.dispose();
    }
    _styleRowFocusNode.dispose();
    // No VideoController.dispose in pinned media_kit_video
    // (video_controller.dart:56-172); Player.dispose owns the texture.
    // Releasing the Media3 engine first: it owns a native player that has to
    // hand its Surface back before the platform view goes away with this
    // state. The await is deliberately not awaited - dispose is synchronous and
    // the field is already null, so nothing here can re-enter.
    unawaited(_detachEngine(rebuild: false));
    try {
      _player.stop().catchError((_) {});
    } catch (_) {}
    _player.dispose();
    SubtitleService().deleteSubtitleFile(_currentSubtitlePath);
    _cachedSourcesByEpisode.clear();
    TorrentStreamService().cleanup();
    if (!_wasFullscreenBeforeEntering && WindowService.instance.isFullscreen) {
      WindowService.instance.exitFullscreen();
    }
    DiscordRpcService.instance.clearToIdle();
    super.dispose();
  }

  void _onPlayerSettingsChanged() {
    // mpv only. Every property in `applyToPlayer` is a libmpv name, and Media3
    // owns its own renderers - so on that engine a settings change is a stored
    // value, and the settings screen is where it has to be gated on the engine's
    // capabilities rather than quietly dropped here.
    if (_engine != null) return;
    PlayerSettings.applyToPlayer(_player);
  }

  void _lockPlayer() {
    setState(() {
      _isLocked = true;
      _showControls = false;
      _showStyleModal = false;
      _showSubSyncBar = false;
      _showTextSyncOverlay = false;
      _showUnlockButton = true;
    });
    _dismissPanel();
    HapticFeedback.mediumImpact();
    _startUnlockButtonTimer();
  }

  void _unlockPlayer() {
    _unlockButtonTimer?.cancel();
    setState(() {
      _isLocked = false;
      _showUnlockButton = false;
      _showControls = true;
    });
    HapticFeedback.mediumImpact();
    _startHideControlsTimer();
  }

  void _startUnlockButtonTimer() {
    _unlockButtonTimer?.cancel();
    _unlockButtonTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _isLocked) {
        setState(() => _showUnlockButton = false);
      }
    });
  }

  void _handleLongPressStart(LongPressStartDetails details) {
    if (_isLocked || _isLoading) return;
    if (_panel.isOpen || _showStyleModal) return;

    _rateBeforeHold = _rateValue > 0 ? _rateValue : 1.0;
    _wasPausedBeforeHold = !_isPlayingValue;
    _isFastForwarding = true;
    _requestSetRate(2.0);
    if (_wasPausedBeforeHold) {
      _requestPlay();
    }
    HapticFeedback.mediumImpact();
    setState(() {});
  }

  void _handleLongPressEnd(LongPressEndDetails details) {
    if (!_isFastForwarding) return;
    _isFastForwarding = false;
    _requestSetRate(_rateBeforeHold);
    if (_wasPausedBeforeHold) {
      _requestPause();
    }
    HapticFeedback.lightImpact();
    setState(() {});
  }

  void _handleLongPressCancel() {
    if (!_isFastForwarding) return;
    _isFastForwarding = false;
    _requestSetRate(_rateBeforeHold);
    if (_wasPausedBeforeHold) {
      _requestPause();
    }
    setState(() {});
  }

  void _handleVerticalDragStart(DragStartDetails details) {
    if (_isLocked || _isLoading) return;
    if (_panel.isOpen || _showStyleModal) return;

    final screenWidth = MediaQuery.sizeOf(context).width;
    _dragStartY = details.globalPosition.dy;
    _touch.reset();

    if (details.globalPosition.dx < screenWidth / 2) {
      // Left side: Brightness. The readout is deliberately not shown yet: until
      // the finger has travelled, this gesture may still turn out to be a tap,
      // and a tap must not flash a brightness change it never made.
      _isDraggingBrightness = true;
      _isDraggingVolume = false;
      _dragStartValue = _brightness;
      _brightnessHud.hold();
    } else {
      // Right side: Volume
      _isDraggingBrightness = false;
      _isDraggingVolume = true;
      _dragStartValue = _volume;
      _volumeHud.hold();
    }
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    if (_isLocked || _isLoading) return;
    // Below the slop this is still a tap, and a tap changes nothing: no level
    // moves and no readout appears, which is what the report's phone needed.
    if (!_touch.update(details.delta.dy)) return;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final double deltaDy = _dragStartY - details.globalPosition.dy;
    final double sensitivity = 1.3 / (screenHeight * 0.65);
    final double deltaValue = deltaDy * sensitivity;

    if (_isDraggingBrightness) {
      final newBrightness = (_dragStartValue + deltaValue).clamp(0.0, 1.5);
      _applyBrightness(newBrightness, showHud: true);
    } else if (_isDraggingVolume) {
      final newVolume = (_dragStartValue + deltaValue).clamp(
        0.0,
        PlayerVolumeControl.maxVolume,
      );
      _applyVolume(newVolume, showHud: true);
    }
  }

  void _handleVerticalDragEnd(DragEndDetails details) {
    _isDraggingBrightness = false;
    _isDraggingVolume = false;

    // A gesture that never travelled past the slop was a tap, whatever the
    // arena decided. `onTap` was cancelled the moment the drag recognizer won,
    // so this is the only place left that can answer it - and it answers the way
    // a clean tap does, because a viewer touching the video is asking for the
    // HUD back.
    if (_touch.isTap) _handleScreenTap();
    _touch.reset();

    // The finger's last movement already put the level up; only the countdown
    // is restarted, and it is longer than the drag's own 1300 ms so a value the
    // viewer has just settled on stays readable.
    _brightnessHud.linger(life: const Duration(milliseconds: 1400));
    _volumeHud.linger(life: const Duration(milliseconds: 1400));
  }

  void _handleVerticalDragCancel() {
    _isDraggingBrightness = false;
    _isDraggingVolume = false;
    _touch.reset();
    _brightnessHud.hide();
    _volumeHud.hide();
  }

  DateTime? _lastScreenTapTime;

  void _handleScreenTap() {
    if (_isLocked) {
      setState(() {
        _showUnlockButton = !_showUnlockButton;
      });
      if (_showUnlockButton) {
        _startUnlockButtonTimer();
      }
      return;
    }

    final now = DateTime.now();
    if (_lastScreenTapTime != null &&
        now.difference(_lastScreenTapTime!) <
            const Duration(milliseconds: 280)) {
      _lastScreenTapTime = null;
      WindowService.instance.toggleFullscreen();
    } else {
      _lastScreenTapTime = now;
      _toggleControls();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    // Read once per build rather than per key press, and from the one classifier
    // the shell owns. On a television the arrows belong to the focus system.
    final isTelevision = FormFactorService.of(context) == FormFactor.television;
    // Escape is the one key this wrapper still answers. Space and K belong to
    // the remote contract, below on the page's `Focus` node: it sees every key
    // event first and returns `handled`, so a binding here would only shadow
    // it. (When a HUD control holds focus the contract stands down, and the
    // framework's own space-to-activate binding reaches that control.)
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.escape): _PlayerDismissIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _PlayerDismissIntent: CallbackAction<_PlayerDismissIntent>(
            onInvoke: (_) {
              if (WindowService.instance.isFullscreen) {
                WindowService.instance.exitFullscreen();
              } else {
                Navigator.of(context).maybePop();
              }
              return null;
            },
          ),
        },
        child: PopScope(
          // BACK inside a floating overlay closes that overlay; the player
          // itself only sees the press once nothing is open.
          canPop:
              !_isLocked &&
              !_overlayIsOpen &&
              (_upNext == null || _isLocked) &&
              !_upNextBackGuard,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) {
              if (!_wasFullscreenBeforeEntering &&
                  WindowService.instance.isFullscreen) {
                WindowService.instance.exitFullscreen();
              }
            } else if (_overlayIsOpen) {
              _closeOverlaysAndRefocus();
            } else if (_upNext != null && !_isLocked) {
              _upNextBackGuard = true;
              _upNextBackGuardTimer?.cancel();
              _upNextBackGuardTimer = Timer(
                const Duration(milliseconds: 400),
                () {
                  if (mounted) setState(() => _upNextBackGuard = false);
                },
              );
              _cancelUpNext();
            } else if (_upNextBackGuard) {
              // The second delivery of the press that just cancelled the card.
            } else if (_isLocked) {
              setState(() => _showUnlockButton = true);
              _startUnlockButtonTimer();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: const Text(
                    'Screen is locked. Tap the lock icon to unlock.',
                  ),
                  duration: const Duration(seconds: 2),
                  backgroundColor: tokens.surfaceOverlay,
                ),
              );
            }
          },
          child: Scaffold(
            backgroundColor: tokens.bg,
            body: Focus(
              focusNode: _pageFocusNode,
              autofocus: true,
              onKeyEvent: (node, event) {
                // `escape` means "leave what I am in", and this handler is its
                // only owner: it is a hardware key that never becomes a route
                // pop, and `WidgetsApp` binds it to `DismissIntent`, which a
                // focused control would otherwise answer for itself.
                //
                // **BACK is deliberately not here.** It arrives by two routes
                // on Android - this key path, and the `popRoute` message that
                // `PopScope` answers - and claiming it in both made one press
                // run the close twice, the second time against state the first
                // had already cleared (so a locked player showed the unlock
                // prompt for a press that had only meant to close a menu). The
                // `PopScope` above owns it, reads the same `_overlayIsOpen`, and
                // is the only one of the two that also handles the press which
                // should leave the player.
                if (event is KeyDownEvent &&
                    _overlayIsOpen &&
                    event.logicalKey == LogicalKeyboardKey.escape) {
                  _closeOverlaysAndRefocus();
                  return KeyEventResult.handled;
                }
                // The key-*up* of BACK is answered even though the down is not.
                // An up nobody answered is re-dispatched to Android, where it
                // becomes a second `popRoute` for the same physical press - and
                // by then the down has closed the overlay, so that second press
                // finds nothing open and pops the player. Consuming the up is
                // what keeps a press on a menu from also being a press on the
                // screen behind it.
                if (event is KeyUpEvent &&
                    event.logicalKey == LogicalKeyboardKey.goBack) {
                  return KeyEventResult.handled;
                }
                // Never intercept key events when typing or searching in text inputs or overlay
                if (_showTextSyncOverlay) {
                  return KeyEventResult.ignored;
                }
                final primaryFocus = FocusManager.instance.primaryFocus;
                if (primaryFocus != null && primaryFocus.context != null) {
                  final focusedWidget = primaryFocus.context!.widget;
                  if (focusedWidget is EditableText) {
                    return KeyEventResult.ignored;
                  }
                }

                // The HUD is a remote's only way to reach a control, so a countdown
                // that expires mid-navigation hides the controls out from under the
                // focus ring. Every remote key press restarts it, exactly as pointer
                // activity does on a pointer device.
                if (isTelevision && _showControls && event is KeyDownEvent) {
                  _startHideControlsTimer();
                }

                // The remote contract itself lives in `player_remote_keys.dart`, so
                // it can be driven by a widget test; this is only the wiring from it
                // to the screen's own state and player.
                //
                // `node.hasPrimaryFocus` is what tells the contract whether a HUD
                // control holds focus: while one does, the shortcuts stand down so
                // the arrows traverse and `select` activates the control.
                return handlePlayerRemoteKey(
                  event,
                  isTelevision: isTelevision,
                  hudHasFocus: _playerControlHasFocus,
                  controlsVisible: _showControls,
                  escapeExitsFullscreen: WindowService.instance.isFullscreen,
                  onShowControls: () {
                    setState(() => _showControls = true);
                    _startHideControlsTimer();
                  },
                  onFocusControls: _focusHudEntry,
                  onTogglePlayPause: _togglePlayPause,
                  onToggleMute: () => _toggleMute(showHud: true),
                  onToggleFullscreen: () =>
                      WindowService.instance.toggleFullscreen(),
                  onExitFullscreen: () =>
                      WindowService.instance.exitFullscreen(),
                  onCycleVideoFit: _cycleVideoFit,
                  onAdjustVolume: (delta) => _applyVolume(
                    (_volume + delta).clamp(0.0, PlayerVolumeControl.maxVolume),
                    showHud: true,
                  ),
                  onSeekRelative: _seekRelative,
                );
              },
              child: Listener(
                onPointerSignal: (pointerSignal) {
                  if (pointerSignal is PointerScrollEvent) {
                    // Register on the resolver instead of acting here: a Scrollable under the pointer
                    // claims the event first and scrolling it must not also change the volume.
                    GestureBinding.instance.pointerSignalResolver.register(
                      pointerSignal,
                      (_) {
                        final delta = pointerSignal.scrollDelta.dy < 0
                            ? 0.05
                            : -0.05;
                        final next = (_volume + delta).clamp(
                          0.0,
                          PlayerVolumeControl.maxVolume,
                        );
                        _applyVolume(
                          (next * 100).round() / 100.0,
                          showHud: true,
                        );
                      },
                    );
                  }
                },
                child: MouseRegion(
                  cursor:
                      (_showControls ||
                          _isLoading ||
                          _panel.isOpen ||
                          _isResumeSearchActive)
                      ? SystemMouseCursors.basic
                      : SystemMouseCursors.none,
                  onHover: (_) => _handlePointerActivity(),
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: _handleScreenTap,
                    onLongPressStart: _handleLongPressStart,
                    onLongPressEnd: _handleLongPressEnd,
                    onLongPressCancel: _handleLongPressCancel,
                    onVerticalDragStart: _handleVerticalDragStart,
                    onVerticalDragUpdate: _handleVerticalDragUpdate,
                    onVerticalDragEnd: _handleVerticalDragEnd,
                    onVerticalDragCancel: _handleVerticalDragCancel,
                    child: _buildPlayerBody(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBackgroundStack() {
    return Stack(
      fit: StackFit.expand,
      children: [
        // 1. Video Player Surface is ALWAYS mounted in the render tree to guarantee
        // texture / Android surface initialization and eliminate black screen deadlocks.
        // Measured rather than inferred from the window: the advisory compares
        // the source against the box the video is actually fitted into, and
        // MediaQuery would hand it the full surface including letterbox bars.
        //
        // ── The Media3 branch below is a platform view ──────────────────────
        //
        // `ExoPlayerBridge` hosts Media3 on a real `SurfaceView`, which gets its
        // own compositor layer, so this view is drawn above the window Flutter
        // paints into. A view that accepts focus takes the D-pad away from the
        // transport, and one that accepts clicks takes every tap, because both
        // are delivered to the focused view before Flutter's tree sees them.
        // That is exactly what a player on this engine did: the HUD was drawn,
        // visible, and answered nothing - no ring moved for a remote, no tap
        // raised the transport - which is the state a phone and a television
        // both reported as being trapped in the player. The surface now
        // declines focus and clicks, so both fall through to the Flutter view
        // the player's gesture detector and focus tree live in.
        //
        // Still unverified on hardware: whether that layer covers the HUD once
        // frames are rendering. The runs that exercised the D-pad here had no
        // decodable source (an emulator has no hardware decoder for these
        // streams), so the HUD was drawing over an idle surface. mpv has no
        // such question: a Flutter texture composites in order, like any other
        // widget.
        //
        // Nothing about the HUD's own code is conditional on the engine, so it
        // is structurally reachable either way.
        SizedBox.expand(
          key: VideoPanelMetrics.panelKey,
          child: ValueListenableBuilder<int>(
            valueListenable: PlayerSettings.changeNotifier,
            builder: (context, _, __) {
              final ExoPlayerEngine? exo = _exoEngine;
              if (exo != null) {
                return RepaintBoundary(child: exo.buildVideoSurface());
              }
              return RepaintBoundary(
                child: mk.Video(
                  controller: _videoController,
                  fit: _videoFit,
                  controls: mk.NoVideoControls,
                  subtitleViewConfiguration:
                      PlayerSettings.getSubtitleViewConfiguration(),
                ),
              );
            },
          ),
        ),

        // Automatic source search screen. A full window state over the video and
        // under the controls layer, faded in with the shared motion constants.
        // The switcher keeps one child while the chain walks, so the status line
        // updates in place instead of the screen being rebuilt per attempt.
        Positioned.fill(
          child: AnimatedSwitcher(
            duration: ZplayMotion.slow,
            switchInCurve: ZplayMotion.decelerate,
            switchOutCurve: ZplayMotion.accelerate,
            child: _isResumeSearchActive
                ? _buildResumeSearchScreen()
                : const SizedBox.shrink(),
          ),
        ),

        // Visual Brightness Overlay:
        // Down to 0 makes the screen completely pitch black.
        // Above 1.0 up to 1.5 boosts highlights and brightness.
        if (_brightness < 1.0)
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                color: Colors.black.withValues(
                  alpha: (1.0 - _brightness).clamp(0.0, 1.0),
                ),
              ),
            ),
          )
        else if (_brightness > 1.0)
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                color: Colors.white.withValues(
                  alpha: ((_brightness - 1.0) * 0.40).clamp(0.0, 0.35),
                ),
              ),
            ),
          ),

        // 2. Loading / Buffering Overlay (rendered over the video during loading)
        //
        // Held back while the search screen is up, which covers the same window
        // with its own status line: rebuilding this overlay per attempt is what
        // made a walking chain read as the poster flashing. The stalled branch
        // below still renders, since a stalled stream ends the search.
        //
        // Its own widget, because its two escape actions and the focus they take
        // as it appears are the part of this screen that matters to a remote and
        // the part no test can reach while it lives inside a `media_kit` player.
        if (_isLoading && !_isResumeSearchActive)
          Positioned.fill(
            child: PlayerLoadingOverlay(
              key: _loadingOverlayKey,
              backdropUrl: widget.backdropUrl,
              logoUrl: widget.logoUrl,
              message: _statusMessage,
              stalled: _streamStalled,
              entryFocusNode: _stallActionFocusNode,
              onChooseSource: _openSourcePicker,
              onGoBack: () => Navigator.of(context).maybePop(),
              onCopyDiagnostic: _copyDiagnosticReport,
              sourceContext: _sourceContext,
              onFindSource: _findBestSource,
              onCancelFindSource: _cancelFindBestSource,
              findingSource: _findingBestSource,
              findSourceProgress: _findSourceProgress,
            ),
          ),
      ],
    );
  }

  /// The single screen the automatic source search shows, from the moment the
  /// resume chain starts until a source delivers a picture or the chain gives
  /// up.
  ///
  /// One steady state for the whole walk is the point: the per attempt loading
  /// overlay underneath built the poster again on every source change, which is
  /// what read as the player flashing the artwork.
  Widget _buildResumeSearchScreen() {
    final tokens = context.tokens;
    final String? logoUrl = widget.logoUrl ?? widget.detail?.logo;
    final String? backdropUrl = widget.backdropUrl;
    // Artwork ladder, best first: the player's own logo, the metadata's logo,
    // then the backdrop dimmed to texture with the title standing in for it. A
    // resume can arrive with a bare detail, so the last rung is what keeps a
    // title without logo art from looking empty.
    final bool showBackdrop =
        (logoUrl == null || logoUrl.isEmpty) &&
        backdropUrl != null &&
        backdropUrl.isNotEmpty;
    final String sourceName = _currentSource.displayTitle;

    return TweenAnimationBuilder<double>(
      // AnimatedSwitcher does not animate its first child, and this screen is
      // usually the first thing a resume paints, so the entrance fade of the
      // whole screen is explicit: the backdrop and the artwork arrive together
      // instead of popping over the black the player starts on.
      key: const ValueKey<String>('resumeSourceSearch'),
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: ZplayMotion.slow,
      curve: ZplayMotion.decelerate,
      builder: (context, opacity, child) =>
          Opacity(opacity: opacity, child: child),
      child: Container(
        color: tokens.bg,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (showBackdrop)
              Opacity(
                opacity: 0.22,
                child: CachedNetworkImage(
                  imageUrl: backdropUrl,
                  cacheManager: AppImageCache.manager,
                  memCacheWidth: 1280,
                  fit: BoxFit.cover,
                  errorWidget: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: ZplaySpacing.s32,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // One announcement for the whole state, with the visuals it
                    // describes excluded so a screen reader is not read the same
                    // sentence twice. The action below keeps its own semantics.
                    Semantics(
                      container: true,
                      label:
                          'Testing other sources for you. '
                          'Trying $sourceName. '
                          'Attempt $_resumeAttempts of $_resumeAdvanceMaxAttempts.',
                      child: ExcludeSemantics(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Same art and the same size as the loading overlay's,
                            // so swapping between the two does not jump.
                            if (logoUrl != null && logoUrl.isNotEmpty)
                              CachedNetworkImage(
                                imageUrl: logoUrl,
                                cacheManager: AppImageCache.manager,
                                memCacheHeight: 300,
                                height: 100,
                                fit: BoxFit.contain,
                                errorWidget: (_, __, ___) => Text(
                                  widget.title,
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: ZplayType.display.toStyle(
                                    color: tokens.textPrimary,
                                  ),
                                ),
                              )
                            else
                              Text(
                                widget.title,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: ZplayType.display.toStyle(
                                  color: tokens.textPrimary,
                                ),
                              ),
                            const SizedBox(height: ZplaySpacing.s32),
                            Text(
                              'Testing other sources for you',
                              textAlign: TextAlign.center,
                              style: ZplayType.title.toStyle(
                                color: tokens.textPrimary,
                              ),
                            ),
                            const SizedBox(height: ZplaySpacing.s8),
                            Text(
                              '$sourceName • Attempt $_resumeAttempts of $_resumeAdvanceMaxAttempts',
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: ZplayType.body.toStyle(
                                color: tokens.textSecondary,
                              ),
                            ),
                            const SizedBox(height: ZplaySpacing.s24),
                            // A hairline of accent over a 12% track: the player's
                            // own vocabulary instead of the Material progress
                            // defaults, gliding with the attempt count rather than
                            // restarting on every attempt.
                            Container(
                              width: 220,
                              height: 3,
                              alignment: Alignment.centerLeft,
                              decoration: BoxDecoration(
                                color: tokens.textPrimary.withValues(
                                  alpha: ZplayOpacity.borderStrong,
                                ),
                                borderRadius: ZplayRadius.fullAll,
                              ),
                              child: AnimatedContainer(
                                duration: ZplayMotion.slow,
                                curve: ZplayMotion.standard,
                                width:
                                    220 *
                                    (_resumeAttempts /
                                        _resumeAdvanceMaxAttempts),
                                height: 3,
                                decoration: BoxDecoration(
                                  color: PlayerTheme.accent,
                                  borderRadius: ZplayRadius.fullAll,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: ZplaySpacing.s32),
                    TextButton.icon(
                      // The escape the stall overlay already offers, so a user who
                      // does not want to wait the chain out keeps it. Nothing to
                      // open when the resume handed over neither a detail nor an
                      // episode, which is also when the stall overlay cannot.
                      onPressed:
                          (_sourcesTarget == null && widget.detail == null)
                          ? null
                          : _openSourcePicker,
                      icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                      label: Text(
                        'Choose a source myself',
                        style: ZplayType.label
                            .copyWith(weight: FontWeight.w600)
                            .toStyle(),
                      ),
                      style: TextButton.styleFrom(
                        foregroundColor: tokens.textEmphasis,
                        disabledForegroundColor: tokens.textDisabled,
                        backgroundColor: tokens.fill,
                        padding: const EdgeInsets.symmetric(
                          horizontal: ZplaySpacing.s16,
                          vertical: ZplaySpacing.s12,
                        ),
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.all(
                            Radius.circular(ZplayLookRadius.control),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleDownloadMedia() async {
    final mediaId = widget.detail?.id ?? _currentTitle;
    final season = _currentEpisode?.season;
    final episode = _currentEpisode?.episode;

    final existing = DownloadService.instance.tasksNotifier.value.where((t) {
      if (t.mediaId == mediaId && t.season == season && t.episode == episode) {
        return true;
      }
      return false;
    }).firstOrNull;

    if (existing != null) {
      if (existing.status == DownloadStatus.downloading) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Download already in progress in background.'),
          ),
        );
        return;
      } else if (existing.status == DownloadStatus.completed) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This media is already downloaded.')),
        );
        return;
      }
    }

    try {
      String? customDir;
      if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
        customDir = await DownloadPathHelper.pickDownloadsDirectory();
        if (customDir == null) {
          // User canceled folder selection
          return;
        }
      }

      await DownloadService.instance.startDownload(
        title: widget.detail?.name ?? _currentTitle,
        mediaId: mediaId,
        type:
            widget.detail?.type ??
            (widget.detail?.videos.isNotEmpty == true ? 'series' : 'movie'),
        season: season,
        episode: episode,
        episodeTitle: _currentEpisode?.title,
        posterUrl: widget.detail?.poster,
        backdropUrl: widget.detail?.background,
        year: widget.detail?.year,
        source: _currentSource,
        customDownloadDir: customDir,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Download started in background. Track progress in Downloads tab.',
            ),
            duration: Duration(seconds: 3),
          ),
        );
      }
    } catch (e) {
      debugPrint('[PlayerScreen] Download failed to start: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Download failed to start.')),
        );
      }
    }
  }

  void _handleCopyStreamUrl() {
    final tokens = context.tokens;
    final url = _activeStreamUrl ?? _currentSource.url;
    if (url != null && url.isNotEmpty) {
      Clipboard.setData(ClipboardData(text: url));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                Icon(Icons.link_rounded, color: tokens.success, size: 18),
                const SizedBox(width: ZplaySpacing.s8),
                Text(
                  'Stream URL copied to clipboard',
                  style: ZplayType.label.toStyle(color: tokens.textPrimary),
                ),
              ],
            ),
            backgroundColor: tokens.surfaceOverlay,
            behavior: SnackBarBehavior.floating,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(
                Radius.circular(ZplayLookRadius.control),
              ),
            ),
            duration: const Duration(seconds: 2),
            margin: const EdgeInsets.only(
              bottom: ZplaySpacing.s24,
              left: ZplaySpacing.s24,
              right: ZplaySpacing.s24,
            ),
          ),
        );
      }
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No active stream URL available to copy.'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  /// One centred HUD slot.
  ///
  /// Each of the player's five overlays occupies the same place - the whole
  /// video box - and is pointer-transparent, so a tap still reaches the screen
  /// behind it. The slot only exists while the player is unlocked; it builds
  /// nothing at all while its [_TransientHud] holds nothing.
  Widget _hud<T>(_TransientHud<T> hud, Widget Function(T value) build) {
    return Positioned.fill(
      child: IgnorePointer(
        child: ValueListenableBuilder<T?>(
          valueListenable: hud.value,
          builder: (context, value, _) =>
              value == null ? const SizedBox.shrink() : build(value),
        ),
      ),
    );
  }

  /// A dock tool's entry: the tool is the opener focus returns to.
  void _toggleDockTab(PlayerPanelTab tab) =>
      _togglePanel(tab, opener: _panelToolNodes[tab]);

  /// The panel's tabs. While a stream loads only Sources makes sense (the
  /// stall overlay's way out); Episodes needs a title with videos.
  Set<PlayerPanelTab> get _panelTabs => _isLoading
      ? const {PlayerPanelTab.sources}
      : {
          PlayerPanelTab.speed,
          PlayerPanelTab.audio,
          PlayerPanelTab.subtitles,
          PlayerPanelTab.sources,
          if (widget.detail?.videos.isNotEmpty == true) PlayerPanelTab.episodes,
          PlayerPanelTab.picture,
        };

  /// On a phone held upright the panel runs edge to edge above the dock, so
  /// the dock stays visible under it; everywhere else it is full height.
  double _panelBottomInset() {
    final size = MediaQuery.sizeOf(context);
    if (size.width >= 640 || size.height <= size.width) return 0;
    if (_isLoading || _isResumeSearchActive) return 0;
    return MediaQuery.paddingOf(context).bottom +
        math.max(
          PlayerTransport.reservedHeight(compact: size.width < 680),
          _dockHeight ?? 0,
        );
  }

  /// One tab's pane. Speed, Audio and Picture picks keep the panel open so a
  /// viewer can compare; a subtitle, source or episode pick closes or moves on.
  Widget _buildPanelPane(BuildContext context, PlayerPanelTab tab) {
    switch (tab) {
      case PlayerPanelTab.speed:
        return PlayerSpeedMenu(
          currentRate: _playbackRate,
          onRateSelected: (rate) {
            setState(() => _playbackRate = rate);
            _requestSetRate(rate);
          },
          onClose: _closePanel,
        );
      case PlayerPanelTab.audio:
        return PlayerAudioMenu(
          audioTracks: _audioTracks,
          selectedIndex: _selectedAudioTrackIndex,
          delaySec: _audioDelaySec,
          onTrackSelected: (idx) {
            setState(() => _selectedAudioTrackIndex = idx);
            _requestAudioTrack(idx);
            final match = _audioTracks.where((t) => t.index == idx).firstOrNull;
            _showAudioHudToast(match?.title ?? 'Track $idx');
          },
          onDelayChanged: (sec) {
            setState(() => _audioDelaySec = sec);
            // `audio-delay` is libmpv's, and Media3's contract has no
            // audio-delay method at all. The toast still fires so the
            // menu answers, but the offset is not applied - a silent
            // no-op on a control the user just moved is the worse of the
            // two, so the gap is named here rather than faked with a
            // seek that would desync the video instead.
            if (_engine == null) {
              try {
                final np = _player.platform as dynamic;
                np.setProperty('audio-delay', sec.toString());
              } catch (_) {}
            }
            _showAudioHudToast(
              'AUDIO SYNC: ${sec > 0 ? "+" : ""}${sec.toStringAsFixed(2)}s',
            );
          },
          onClose: _closePanel,
        );
      case PlayerPanelTab.subtitles:
        return PlayerSubtitleMenu(
          groups: _subtitleGroups,
          embeddedSubtitles: _embeddedSubtitles,
          selectedEmbeddedIndex: _selectedEmbeddedSubtitleIndex,
          selectedVariant: _currentSubtitleVariant,
          isSubtitleEnabled: _isSubtitleEnabled,
          movieTitle: widget.detail?.name ?? widget.title,
          imdbId: widget.detail?.id,
          season: _currentEpisode?.season,
          episode: _currentEpisode?.episode,
          year: widget.detail?.year != null
              ? int.tryParse(widget.detail!.year!)
              : null,
          delaySec: _subtitleDelayMs / 1000.0,
          onSelectVariant: (v) {
            if (v != null) _loadSubtitle(v);
          },
          onSelectEmbedded: (emb) => _selectEmbeddedSubtitle(emb),
          onToggleOff: _disableSubtitles,
          // The pane closes the panel first; the sync bar then takes the ring.
          onOpenSyncBar: () {
            if (_selectedEmbeddedSubtitleIndex != null) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Subtitle sync is not supported for embedded subtitles.',
                  ),
                  duration: Duration(seconds: 2),
                ),
              );
              return;
            }
            setState(() => _showSubSyncBar = true);
            _focusOverlayAfterFrame(_subSyncKey);
          },
          // Media3 never attaches the sidecar file (see _requestExternalSubtitle), so
          // shifting its cues would change nothing on screen: no cues, no row.
          cues: _engine != null ? const [] : _currentCues,
          positionListenable: _positionNotifier,
          onDelayChanged: _applyLiveDelay,
          delayListenable: _subtitleDelayN,
          panelController: _panel,
          onOpenStyleBar: _openStyleModal,
          onOpenStyleInPlace: _openStyleModal,
          styleRowFocusNode: _styleRowFocusNode,
          onOpenTextSync: () {
            if (_selectedEmbeddedSubtitleIndex != null ||
                _currentSubtitlePath == null ||
                _currentCues.isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Speech sync requires an external subtitle file.',
                  ),
                  duration: Duration(seconds: 2),
                ),
              );
              return;
            }
            setState(() => _showTextSyncOverlay = true);
          },
          onClose: _closePanel,
        );
      case PlayerPanelTab.sources:
        final episode = _sourcesEpisode ?? _sourcesTarget!;
        final cacheKey = '${episode.season ?? 1}:${episode.episode ?? 1}';
        final hasVideos = widget.detail?.videos.isNotEmpty == true;
        return PlayerSourcesPanel(
          episode: episode,
          detail: widget.detail,
          currentAddonName: _currentSource.addonName,
          errorMessage: _sourcesErrorMessage,
          cachedSources: _cachedSourcesByEpisode[cacheKey],
          onSourcesLoaded: (sources) {
            _cachedSourcesByEpisode[cacheKey] = sources;
          },
          onPlaySource: _playNewSource,
          showBackToEpisodes: hasVideos,
          onBackToEpisodes: hasVideos ? _onBackToEpisodes : _closePanel,
          onClose: _closePanel,
        );
      case PlayerPanelTab.episodes:
        return PlayerEpisodesPanel(
          videos: widget.detail?.videos ?? const [],
          currentEpisode: _currentEpisode,
          initialSeason: _panel.episodesSeason,
          onSeasonChanged: (s) => _panel.episodesSeason = s,
          onEpisodeSelected: _onEpisodeChosen,
          onClose: _closePanel,
        );
      case PlayerPanelTab.picture:
        return PlayerAspectMenu(
          hosted: true,
          currentFit: _videoFit,
          subtitleScale: _subtitleScale,
          onFitSelected: (fit) => setState(() => _videoFit = fit),
          onSubtitleScaleChanged: _setSubtitleScale,
          onClose: _closePanel,
        );
    }
  }

  /// The style modal opens over the panel, which stays mounted under it.
  void _openStyleModal() {
    setState(() => _showStyleModal = true);
    _focusOverlayAfterFrame(_activeMenuKey);
  }

  Widget _buildControlsOverlay() {
    final tokens = context.tokens;

    final isColl = widget.detail?.isCollection == true;
    final episodeTitle = _currentEpisode?.title;
    final episodeSubtitle = _currentEpisode != null
        ? (isColl
              ? 'Part ${_currentEpisode!.episode ?? 1}${episodeTitle != null && episodeTitle.isNotEmpty ? " • $episodeTitle" : ""}'
              : 'S${_currentEpisode!.season ?? 1}:E${_currentEpisode!.episode ?? 1}${episodeTitle != null && episodeTitle.isNotEmpty ? " • $episodeTitle" : ""}')
        : widget.detail?.year;

    final isOfflineFile = _currentSource.name == 'Downloaded';
    final transportVisible =
        (_showControls || _panel.isOpen) &&
        !_showTextSyncOverlay &&
        !_isLocked;

    return Stack(
      children: [
        // The side panel's scrim: under the chrome, so the dock and the strip
        // stay tappable with a pointer; a tap anywhere else closes the panel.
        if (_panel.isOpen)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _closePanel,
              child: ColoredBox(color: tokens.bg.withValues(alpha: 0.30)),
            ),
          ),

        // Transient player notice HUD: automatic fallback / black screen
        // recovery, and the resume fallback when a source cannot seek.
        if (_fallbackNoticeText != null)
          Positioned(
            top: 70,
            left: 24,
            right: 24,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: ZplaySpacing.s16,
                  vertical: ZplaySpacing.s8,
                ),
                decoration: BoxDecoration(
                  color: tokens.surfaceOverlay.withValues(alpha: 0.95),
                  borderRadius: BorderRadius.circular(ZplayLookRadius.control),
                  border: Border.all(
                    color: tokens.warning.withValues(alpha: 0.7),
                    width: 1.5,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.shield_rounded, color: tokens.warning, size: 18),
                    const SizedBox(width: ZplaySpacing.s8),
                    Flexible(
                      child: Text(
                        _fallbackNoticeText!,
                        style: ZplayType.label
                            .copyWith(weight: FontWeight.w600)
                            .toStyle(color: tokens.textPrimary),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

        // Top Header Bar
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          // `IgnorePointer` stops taps, not traversal: with a panel's scrim up
          // the bar behind it stayed a legal arrow target, and DOWN from the
          // panel's last row landed on the volume slider behind the scrim.
          child: ExcludeFocus(
            excluding: _overlayIsOpen || (!_showControls && !_isLoading),
            child: PlayerChromeFade(
              edge: PlayerChromeEdge.top,
              visible:
                  (_showControls || _isLoading) &&
                  !_showSubSyncBar &&
                  !_showTextSyncOverlay &&
                  !_isLocked &&
                  !_isResumeSearchActive,
                child: MouseRegion(
                  onEnter: (_) {
                    _isHoveringUI = true;
                    _hideTimer?.cancel();
                  },
                  onExit: (_) {
                    _isHoveringUI = false;
                    _startHideControlsTimer();
                  },
                  child: ValueListenableBuilder<List<DownloadTask>>(
                    valueListenable: DownloadService.instance.tasksNotifier,
                    builder: (context, tasks, _) {
                      final mediaId = widget.detail?.id ?? _currentTitle;
                      final season = _currentEpisode?.season;
                      final episode = _currentEpisode?.episode;
                      final isDownloading = tasks.any(
                        (t) =>
                            t.mediaId == mediaId &&
                            t.season == season &&
                            t.episode == episode &&
                            t.status == DownloadStatus.downloading,
                      );

                      return PlayerTopBar(
                        key: _topBarKey,
                        title: widget.detail?.name ?? _currentTitle,
                        subtitle: episodeSubtitle,
                        sourceLabel: _currentSource.providerLabel,
                        source: _currentSource,
                        onDownload: (_isLoading || isOfflineFile)
                            ? null
                            : _handleDownloadMedia,
                        isDownloading: isDownloading,
                        onCopyStreamUrl: _isLoading
                            ? null
                            : _handleCopyStreamUrl,
                        onLock: _isMobile ? _lockPlayer : null,
                        onToggleEpisodes:
                            (!_isLoading &&
                                widget.detail?.videos.isNotEmpty == true)
                            ? () => _togglePanel(PlayerPanelTab.episodes)
                            : null,
                        isEpisodesActive:
                            _panel.tab == PlayerPanelTab.episodes,
                        onShowSources: (!_isLoading && _sourcesTarget != null)
                            ? _openSourcesPanel
                            : null,
                        isSourcesActive: _panel.tab == PlayerPanelTab.sources,
                        onBack: () {
                          _handleBack();
                        },
                      );
                    },
                  ),
                ),
            ),
          ),
        ),

        // Bottom Transport Bar
        if (!_isLoading && !_isResumeSearchActive)
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            // Same reason as the header above: the transport bar must not be
            // reachable by arrows while a modal panel owns the screen.
            child: ExcludeFocus(
              excluding: _overlayIsOpen || !_showControls,
              child: PlayerChromeFade(
                edge: PlayerChromeEdge.bottom,
                visible: transportVisible,
                  child: MouseRegion(
                    onEnter: (_) {
                      _isHoveringUI = true;
                      _hideTimer?.cancel();
                    },
                    onExit: (_) {
                      _isHoveringUI = false;
                      _startHideControlsTimer();
                    },
                    child: ValueListenableBuilder<bool>(
                      valueListenable:
                          WindowService.instance.isFullscreenNotifier,
                      builder: (context, isFs, _) {
                        WidgetsBinding.instance.addPostFrameCallback(
                          (_) => _syncDockHeight(),
                        );
                        return PlayerTransport(
                          key: _transportKey,
                          ticking: transportVisible,
                          chapters: _railChapters,
                          onScrubbingChanged: (s) {
                            // The bar also reports false when it is torn
                            // down mid-drag (a load replaces the dock), so
                            // auto-hide cannot stay off.
                            _isScrubbing = s;
                            if (!s && mounted) _startHideControlsTimer();
                          },
                          isPlaying: _isPlaying,
                          positionListenable: _positionNotifier,
                          duration: _duration,
                          bufferedListenable: _bufferNotifier,
                          skipSegments: _skipSegments,
                          volume: _volume,
                          isMuted: _isMuted || _volume == 0,
                          playbackRate: _playbackRate,
                          isSubtitlesActive:
                              _isSubtitleEnabled &&
                              _currentSubtitleVariant != null,
                          isSubSyncActive:
                              _selectedEmbeddedSubtitleIndex == null &&
                              (_showSubSyncBar || _subtitleDelayMs != 0),
                          isAudioActive: _selectedAudioTrackIndex > 0,
                          isEpisodesActive:
                              _panel.tab == PlayerPanelTab.episodes ||
                              _panel.tab == PlayerPanelTab.sources,
                          isFullscreen: isFs,
                          entryFocusNode: _hudEntryFocusNode,
                          episodesFocusNode:
                              _panelToolNodes[PlayerPanelTab.episodes],
                          aspectFocusNode:
                              _panelToolNodes[PlayerPanelTab.picture],
                          speedFocusNode: _panelToolNodes[PlayerPanelTab.speed],
                          audioFocusNode: _panelToolNodes[PlayerPanelTab.audio],
                          subtitlesFocusNode:
                              _panelToolNodes[PlayerPanelTab.subtitles],
                          onToggleEpisodes:
                              (widget.detail?.videos.isNotEmpty == true)
                              ? () => _toggleDockTab(PlayerPanelTab.episodes)
                              : null,
                          onPlayPause: () {
                            _togglePlayPause();
                          },
                          onSeek: _requestSeek,
                          onSeekBack10: () {
                            _seekRelative(const Duration(seconds: -10));
                          },
                          onSeekForward10: () {
                            _seekRelative(const Duration(seconds: 10));
                          },
                          onVolumeChanged: (vol) => _applyVolume(vol),
                          onToggleMute: () => _toggleMute(),
                          onToggleAspectMenu: () =>
                              _toggleDockTab(PlayerPanelTab.picture),
                          onToggleSpeedMenu: () =>
                              _toggleDockTab(PlayerPanelTab.speed),
                          onToggleAudioMenu: () =>
                              _toggleDockTab(PlayerPanelTab.audio),
                          onToggleSubtitleMenu: () =>
                              _toggleDockTab(PlayerPanelTab.subtitles),
                          onToggleSubSync: () {
                            if (_selectedEmbeddedSubtitleIndex != null) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Subtitle sync is not supported for embedded subtitles. Please select an external subtitle.',
                                  ),
                                  duration: Duration(seconds: 2),
                                ),
                              );
                              return;
                            }
                            if (_currentSubtitlePath == null ||
                                _currentSubtitleVariant == null) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Please load an external subtitle to use subtitle sync.',
                                  ),
                                  duration: Duration(seconds: 2),
                                ),
                              );
                              return;
                            }
                            _dismissPanel();
                            setState(() {
                              _showSubSyncBar = !_showSubSyncBar;
                              _showStyleModal = false;
                            });
                          },
                          onToggleFullscreen: () =>
                              WindowService.instance.toggleFullscreen(),
                        );
                      },
                    ),
                  ),
              ),
            ),
          ),

        // Top Floating Live SubSyncBar
        if (_showSubSyncBar &&
            !_isLoading &&
            _selectedEmbeddedSubtitleIndex == null)
          Positioned(
            top: MediaQuery.paddingOf(context).top + 16,
            left: 0,
            right: 0,
            child: KeyedSubtree(
              key: _subSyncKey,
              child: SubSyncBar(
                delaySec: _subtitleDelayMs / 1000.0,
                isTextSyncAvailable:
                    _selectedEmbeddedSubtitleIndex == null &&
                    _currentSubtitlePath != null &&
                    _currentCues.isNotEmpty,
                onDelayChanged: (sec) => _applyLiveDelay(sec),
                onEnterTextSync: () {
                  setState(() {
                    _showSubSyncBar = false;
                    _showTextSyncOverlay = true;
                  });
                },
                onClose: () {
                  setState(() => _showSubSyncBar = false);
                  _startHideControlsTimer();
                  _restoreFocusAfterPanel(null, PlayerPanelTab.subtitles);
                },
              ),
            ),
          ),
        // The side panel: every tab (speed, audio, subtitles, sources,
        // episodes, picture) in one right-edge panel over the picture. On a
        // phone held upright it sits above the dock. Out of the traversal while
        // the style modal is over it, so the modal owns the ring.
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          bottom: _panelBottomInset(),
          child: KeyedSubtree(
            key: _panelKey,
            child: ExcludeFocus(
              excluding: _showStyleModal,
              child: PlayerPanel(
                controller: _panel,
                tabs: _panelTabs,
                heading: widget.detail?.name ?? _currentTitle,
                subheading: episodeSubtitle,
                paneBuilder: _buildPanelPane,
                onClose: _closePanel,
              ),
            ),
          ),
        ),

        // The subtitle style modal, over the panel it was opened from.
        if (_showStyleModal && !_isLoading)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _showStyleModal = false),
              child: Container(
                color: tokens.bg.withValues(alpha: 0.54),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(
                  horizontal: ZplaySpacing.s16,
                ),
                child: GestureDetector(
                  onTap: () {}, // Prevent tap through
                  child: KeyedSubtree(
                    key: _activeMenuKey,
                    child: PlayerSubStyleModal(
                      player: _player,
                      returnFocus: _styleRowFocusNode,
                      onClose: () => setState(() => _showStyleModal = false),
                    ),
                  ),
                ),
              ),
            ),
          ),

        // Right Drawer Text Sync
        if (_showTextSyncOverlay &&
            !_isLoading &&
            _currentCues.isNotEmpty &&
            _selectedEmbeddedSubtitleIndex == null)
          Positioned.fill(
            child: TextSyncOverlay(
              player: _player,
              initialCues: _currentCues,
              baseOffsetSec: _subtitleDelayMs / 1000.0,
              onClose: () {
                setState(() => _showTextSyncOverlay = false);
                _startHideControlsTimer();
                _restoreFocusAfterPanel(null, PlayerPanelTab.subtitles);
              },
              onSave: _saveTextSyncedCues,
            ),
          ),

        // Floating Skip Button (Skip Intro, Skip Recap, Skip Credits, Skip Preview)
        if (_showSkipButton &&
            _activeSkipSegment != null &&
            _upNext == null &&
            !_isLoading &&
            !_showTextSyncOverlay &&
            _panel.tab != PlayerPanelTab.episodes &&
            _panel.tab != PlayerPanelTab.sources &&
            !_isLocked &&
            !_isResumeSearchActive)
          Positioned(
            bottom: (_showControls || _panel.isOpen)
                ? (MediaQuery.paddingOf(context).bottom +
                      math.max(
                        PlayerTransport.reservedHeight(
                          compact: MediaQuery.sizeOf(context).width < 680,
                        ),
                        _dockHeight ?? 0,
                      ) +
                      12)
                : (MediaQuery.paddingOf(context).bottom +
                      (MediaQuery.sizeOf(context).width < 680 ? 22 : 36)),
            right: MediaQuery.sizeOf(context).width < 680 ? 16 : 28,
            child: AnimatedOpacity(
              opacity: _showSkipButton ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 250),
              child: PlayerSkipButton(
                segment: _activeSkipSegment!,
                onSkip: () => _handleSkipSegment(_activeSkipSegment!),
                onDismiss: () => _handleDismissSkipSegment(_activeSkipSegment!),
              ),
            ),
          ),

        // Up next card: outside the chrome fade, so it shows with the HUD hidden.
        if (_upNext != null && !_isLocked)
          Positioned(
            bottom:
                MediaQuery.paddingOf(context).bottom +
                ((_showControls || _panel.isOpen)
                    ? math.max(
                            PlayerTransport.reservedHeight(
                              compact: MediaQuery.sizeOf(context).width < 680,
                            ),
                            _dockHeight ?? 0,
                          ) +
                          12
                    : (MediaQuery.sizeOf(context).width < 680 ? 22 : 36)),
            right: MediaQuery.sizeOf(context).width < 680 ? 16 : 28,
            child: Focus(
              focusNode: _upNextScope,
              child: UpNextCard(
              key: ValueKey('up-next-${_upNext!.id}'),
              episode: _upNext!,
              auto: AutoplaySettings.enabled.value,
              paused: _upNextPaused,
              countdown: kUpNextCountdown,
              playFocusNode: _upNextPlayNode,
              autofocusPlay: FormFactorService.hasRemoteInput,
              onPlay: _playNext,
              onCancel: _cancelUpNext,
            ),
            ),
          ),

        // Center Heads-Up Volume Display (HUD)
        if (!_isLocked) _hud(_volumeHud, (_) => _buildVolumeHud()),

        // Center Heads-Up Brightness Display (HUD)
        if (!_isLocked) _hud(_brightnessHud, (_) => _buildBrightnessHud()),

        // 2X Fast-Forward Indicator (HUD)
        if (_isFastForwarding && !_isLocked) _buildFastForwardHud(),

        // Left Mobile Lock Button
        if (_isMobile &&
            !_isLocked &&
            _showControls &&
            !_isLoading &&
            !_isResumeSearchActive)
          _buildMobileLeftLockButton(),

        // Mobile Unlock Button
        if (_isLocked) _buildMobileUnlockButton(),

        // Center Heads-Up Audio Display (HUD)
        if (!_isLocked) _hud(_audioHud, _buildAudioHud),

        // Center Heads-Up Aspect Ratio / Crop Display (HUD)
        if (!_isLocked) _hud(_aspectHud, _buildAspectHud),

        // Source-resolution advisory for the selected upscaling mode. Passive
        // and self-dismissing: it informs, it does not block playback.
        if (!_isLocked) _hud(_upscaleHud, (_) => _buildUpscaleAdvisory()),
      ],
    );
  }

  Widget _buildVolumeHud() {
    final tokens = context.tokens;
    final effectiveVol = _isMuted ? 0.0 : _volume;
    final isBoosting = !_isMuted && _volume > 1.001;
    final pct = (effectiveVol * 100).round();
    final boostColor = _volume > 1.75
        ? tokens.danger
        : (_volume > 1.0 ? tokens.warning : tokens.textPrimary);

    IconData volIcon;
    if (_isMuted || _volume == 0) {
      volIcon = Icons.volume_off_rounded;
    } else if (_volume > 1.0) {
      volIcon = Icons.volume_up_rounded;
    } else if (_volume < 0.5) {
      volIcon = Icons.volume_down_rounded;
    } else {
      volIcon = Icons.volume_up_rounded;
    }

    return _GaugeHud(
      icon: volIcon,
      label: _isMuted ? 'Muted' : '$pct%',
      fraction: effectiveVol / PlayerVolumeControl.maxVolume,
      accent: boostColor,
      boosting: isBoosting,
      chipLabel: _volume > 1.75 ? 'MAX BOOST' : 'BOOST',
      gradient: [
        tokens.textPrimary,
        tokens.warning,
        if (_volume > 1.75) tokens.danger,
      ],
    );
  }

  Widget _buildBrightnessHud() {
    final tokens = context.tokens;
    final pct = (_brightness * 100).round();
    final isBoosting = _brightness > 1.001;
    final boostColor = _brightness > 1.35 ? tokens.warning : tokens.info;

    IconData bIcon;
    if (_brightness <= 0.05) {
      bIcon = Icons.brightness_2_rounded;
    } else if (_brightness < 0.6) {
      bIcon = Icons.brightness_medium_rounded;
    } else {
      bIcon = Icons.brightness_high_rounded;
    }

    return _GaugeHud(
      icon: bIcon,
      label: '$pct%',
      fraction: _brightness / 1.5,
      accent: boostColor,
      boosting: isBoosting,
      chipLabel: 'BOOST',
      gradient: [
        tokens.textPrimary,
        tokens.info,
        if (_brightness > 1.35) tokens.warning,
      ],
    );
  }

  Widget _buildFastForwardHud() {
    final tokens = context.tokens;
    return Positioned(
      top: 54,
      left: 0,
      right: 0,
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: ZplaySpacing.s20,
            vertical: 9,
          ),
          decoration: BoxDecoration(
            color: tokens.surfaceOverlay.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(ZplayLookRadius.control),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.fast_forward_rounded, color: tokens.info, size: 22),
              const SizedBox(width: ZplaySpacing.s8),
              Text(
                '2X Speed',
                style: ZplayType.subtitle
                    .copyWith(weight: FontWeight.w700, letterSpacing: 0.6)
                    .toStyle(color: tokens.textPrimary),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMobileLeftLockButton() {
    final tokens = context.tokens;
    return Positioned(
      left: 28,
      top: 0,
      bottom: 0,
      child: Center(
        child: IgnorePointer(
          ignoring: !_showControls || _isLoading,
          child: AnimatedOpacity(
            opacity: _showControls && !_isLoading ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 200),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: _lockPlayer,
                borderRadius: ZplayRadius.fullAll,
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: tokens.surfaceOverlay.withValues(alpha: 0.80),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.lock_outline_rounded,
                    color: tokens.textPrimary,
                    size: 22,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMobileUnlockButton() {
    final tokens = context.tokens;
    return Positioned(
      left: 28,
      top: 0,
      bottom: 0,
      child: Center(
        child: AnimatedOpacity(
          opacity: _showUnlockButton ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 220),
          child: IgnorePointer(
            ignoring: !_showUnlockButton,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: _unlockPlayer,
                borderRadius: BorderRadius.circular(ZplayLookRadius.control),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: ZplaySpacing.s20,
                    vertical: ZplaySpacing.s12,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.surfaceOverlay.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(
                      ZplayLookRadius.control,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.lock_open_rounded,
                        color: tokens.info,
                        size: 22,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'Unlock',
                        style: ZplayType.subtitle
                            .copyWith(
                              weight: FontWeight.w700,
                              letterSpacing: 0.4,
                            )
                            .toStyle(color: tokens.textPrimary),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showAudioHudToast(String text) => _audioHud.show(text);

  Widget _buildAudioHud(String text) {
    final tokens = context.tokens;
    return _ToastHud(
      icon: Icons.audiotrack_rounded,
      iconColor: tokens.info,
      text: text,
      accent: tokens.accent,
    );
  }

  void _cycleVideoFit() {
    setState(() {
      if (_videoFit == BoxFit.contain) {
        _videoFit = BoxFit.cover;
        _showAspectHudToast('ASPECT: FILL / CROP (ZOOM)');
      } else if (_videoFit == BoxFit.cover) {
        _videoFit = BoxFit.fill;
        _showAspectHudToast('ASPECT: STRETCH TO FILL');
      } else {
        _videoFit = BoxFit.contain;
        _showAspectHudToast('ASPECT: FIT TO SCREEN');
      }
    });
  }

  void _showAspectHudToast(String text) => _aspectHud.show(text);

  Widget _buildAspectHud(String text) {
    final tokens = context.tokens;
    return _ToastHud(
      icon: Icons.aspect_ratio_rounded,
      iconColor: tokens.warning,
      text: text,
      accent: tokens.warning,
    );
  }

  /// Warns when the selected upscaling mode is unlikely to help this source.
  ///
  /// It reads the source from the decoder and the panel from a measurement of
  /// the video box, so the comparison is the real fitted scale rather than a
  /// window-size guess. Shown once per source: re-appearing on every rebuild
  /// would be noise, and the point is that a user who did not notice it before
  /// choosing should see it in Settings where the choice is made.
  Widget _buildUpscaleAdvisory() {
    final advisory = adviseForUpscaling(
      preset: PlayerSettings.anime4kPreset.value,
      sourceWidth: _decodedWidth ?? 0,
      sourceHeight: _decodedHeight ?? 0,
      displayWidth: VideoPanelMetrics.width,
      displayHeight: VideoPanelMetrics.height,
    );
    if (advisory != UpscaleAdvisory.notRecommended) {
      return const SizedBox.shrink();
    }

    final tokens = context.tokens;
    final text = describeUpscaleAdvisory(
      advisory,
      _decodedWidth ?? 0,
      _decodedHeight ?? 0,
    );
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.only(top: 96),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 24),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            color: tokens.surfaceOverlay.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(ZplayLookRadius.control),
            border: Border.all(
              color: tokens.warning.withValues(alpha: 0.5),
              width: 1.2,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.warning_amber_rounded,
                color: tokens.warning,
                size: 20,
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  text,
                  style: ZplayType.bodySmall.toStyle(color: tokens.textPrimary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPlayerBody() {
    return ValueListenableBuilder<bool>(
      valueListenable: GlassSettings.enabled,
      builder: (context, enabled, _) {
        if (enabled) {
          return LiquidGlassView(
            realTimeCapture: _showControls && !_isLoading,
            useSync: true,
            pixelRatio: 0.85,
            refreshRate: LiquidGlassRefreshRate.deviceRefreshRate,
            regionCapture: true,
            backgroundWidget: _buildBackgroundStack(),
            child: _buildControlsOverlay(),
          );
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(child: _buildBackgroundStack()),
            RepaintBoundary(child: _buildControlsOverlay()),
          ],
        );
      },
    );
  }
}

/// A value the player shows for a while and then takes away.
///
/// All five HUDs are the same shape - a value appears, a countdown runs, and
/// the HUD goes away when it expires - so the flag, the text, the timer and
/// the `setState` live here once instead of five times. The lifetimes stay
/// with the instances because they differ on purpose: a level still under a
/// finger holds 1300 ms, the released drag 1400 ms, the one-shot track and
/// aspect toasts 1600 ms, and the upscale advisory 6 s.
///
/// `null` means "not on screen"; [show] puts a value up and restarts the clock.
class _TransientHud<T> {
  _TransientHud({required this.life});

  /// How long a value stays up after the last [show], unless the caller
  /// overrides it for one appearance.
  final Duration life;

  /// The value the HUD paints, or null while it is not on screen. The overlay
  /// listens to this rather than rebuilding the whole player.
  final ValueNotifier<T?> value = ValueNotifier<T?>(null);

  Timer? _timer;
  bool _disposed = false;

  /// What is on screen right now, or null.
  T? get current => value.value;

  /// Puts [next] up and restarts the countdown.
  void show(T next, {Duration? life}) {
    if (_disposed) return;
    value.value = next;
    _timer?.cancel();
    _timer = Timer(life ?? this.life, () => value.value = null);
  }

  /// Restarts the countdown of a value that is already up, and does nothing
  /// when there is none.
  ///
  /// The end of a drag uses this: the finger's last movement already showed
  /// the level, and a drag that never travelled past the slop must not flash a
  /// readout for a level it never changed.
  void linger({Duration? life}) {
    if (_disposed || value.value == null) return;
    _timer?.cancel();
    _timer = Timer(life ?? this.life, () => value.value = null);
  }

  /// Stops the countdown without hiding, so a finger still dragging keeps the
  /// readout up until [linger] restarts it.
  void hold() => _timer?.cancel();

  /// Takes it down now, e.g. the gesture was cancelled.
  void hide() {
    if (_disposed) return;
    _timer?.cancel();
    _timer = null;
    value.value = null;
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    value.dispose();
  }
}

/// The centred level gauge shared by the volume and brightness HUDs.
///
/// Both are the same box - icon, readout, optional boost chip, 140 dp track -
/// and differ only in what they read and how they colour it. The chip's word
/// and the track's gradient are parameters rather than one shared choice:
/// volume has three steps (`BOOST` from 100 % to 175 %, `MAX BOOST` above) and
/// brightness tops out at 150 % with a single word, so a unified chip would
/// have reworded one of them.
class _GaugeHud extends StatelessWidget {
  const _GaugeHud({
    required this.icon,
    required this.label,
    required this.fraction,
    required this.accent,
    required this.boosting,
    required this.chipLabel,
    required this.gradient,
  });

  final IconData icon;
  final String label;

  /// Fill of the track, 0..1; the caller divides by its own maximum.
  final double fraction;

  /// The colour the box, chip and track take while boosting.
  final Color accent;
  final bool boosting;
  final String chipLabel;
  final List<Color> gradient;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final chrome = boosting ? accent : tokens.textPrimary;
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: ZplaySpacing.s24,
          vertical: ZplaySpacing.s16,
        ),
        decoration: BoxDecoration(
          color: tokens.surfaceOverlay.withValues(alpha: 0.88),
          borderRadius: BorderRadius.circular(ZplayLookRadius.panel),
          border: boosting
              ? Border.all(color: accent.withValues(alpha: 0.45), width: 1.2)
              : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: chrome, size: 28),
                const SizedBox(width: ZplaySpacing.s12),
                Text(label, style: ZplayType.titleLarge.toStyle(color: chrome)),
                if (boosting) ...[
                  const SizedBox(width: ZplaySpacing.s8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: ZplaySpacing.s8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(ZplayLookRadius.tag),
                      border: Border.all(
                        color: accent.withValues(alpha: 0.4),
                        width: 0.8,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.bolt_rounded, size: 13, color: accent),
                        const SizedBox(width: ZplaySpacing.s2),
                        Text(
                          chipLabel,
                          style: ZplayType.caption
                              .copyWith(
                                weight: FontWeight.w700,
                                letterSpacing: 0.5,
                              )
                              .toStyle(color: accent),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: ZplaySpacing.s12),
            SizedBox(
              width: 140,
              height: 6,
              child: ClipRRect(
                borderRadius: ZplayRadius.fullAll,
                child: Stack(
                  children: [
                    Container(color: tokens.fillStrong),
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: fraction.clamp(0.0, 1.0),
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: boosting
                              ? LinearGradient(colors: gradient)
                              : null,
                          color: boosting ? null : tokens.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The one-shot notice shared by the audio-track and aspect HUDs.
///
/// Same pill, glyph and text; the two differ in the colour they accent with,
/// and the audio toast draws its glyph one shade lighter than its chrome
/// ([iconColor] is the info colour, [accent] the accent one).
class _ToastHud extends StatelessWidget {
  const _ToastHud({
    required this.icon,
    required this.iconColor,
    required this.text,
    required this.accent,
  });

  final IconData icon;
  final Color iconColor;
  final String text;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
        decoration: BoxDecoration(
          color: tokens.surfaceOverlay.withValues(alpha: 0.90),
          borderRadius: BorderRadius.circular(ZplayLookRadius.control),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: iconColor, size: 24),
            const SizedBox(width: 10),
            Text(
              text,
              style: ZplayType.subtitle
                  .copyWith(weight: FontWeight.w700, letterSpacing: 0.5)
                  .toStyle(color: tokens.textPrimary),
            ),
          ],
        ),
      ),
    );
  }
}

/// Whether Media3 may take a source, given the user's preference and the
/// platform it is running on.
///
/// Two things have to agree and either one alone is not enough: the setting is
/// a stored preference that survives a reinstall onto a different device, and
/// [ExoPlayerEngine.isSupported] is the only honest answer to "is there a
/// Media3 bridge here at all" - desktop has no such bridge, so a stored
/// `media3` there is a preference for an engine that does not exist.
///
/// Both arguments are passed in rather than read inside, which is the whole
/// point: the decision is a pure function of two facts, so it can be checked
/// against a desktop run without a desktop device.
bool exoPlayerAvailable({
  required PlaybackEngine setting,
  required bool isSupported,
}) => setting == PlaybackEngine.media3 && isSupported;
