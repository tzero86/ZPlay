import 'dart:async';
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../widgets/common/baked_gradient.dart';
import '../../widgets/common/zplay_logo.dart';

import 'package:flutter/services.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';

import 'package:url_launcher/url_launcher.dart';

import '../../models/movie/movie.dart';
import '../../models/movie/link.dart';
import '../../models/movie/video.dart';
import '../../models/movie/movie_detail.dart';

import '../../models/stream/stream_model.dart';
import '../../services/diagnostics/crash_breadcrumbs.dart';
import '../../models/subtitle/subtitle_model.dart';
import './player_screen.dart';
import '../../services/addon/addon_manager.dart';
import '../../services/debrid/debrid_service.dart';
import '../../services/debrid/debrid_rejection_store.dart';
import '../../services/layout/form_factor.dart';
import '../../services/playback/last_source.dart';
import '../../services/stream/best_source_finder.dart';
import '../../services/stream/stream_health_checker.dart';
import '../../services/stream/stream_service.dart';
import '../../services/theme/app_theme_service.dart';
import '../../services/theme/design_tokens.dart';
import '../../services/theme/glass_settings.dart';
import '../../services/scraper/builtin_providers_settings_service.dart';
import '../../widgets/common/performance_liquid_lens.dart';
import '../../widgets/common/focusable_card.dart';
import '../../widgets/common/pill_button.dart';
import '../../widgets/common/trailer_modal.dart';
import '../../widgets/player/stream_bitrate_badge.dart';
import '../settings/settings_page.dart';
import '../details/details_page.dart';
import '../../utils/navigation/route_transitions.dart';
import '../../services/storage/app_image_cache.dart';
import '../../utils/security/external_url_policy.dart';

// ---------------------------------------------------------------------------
// WatchScreen
// ---------------------------------------------------------------------------
class WatchScreen extends StatefulWidget {
  final MovieDetail detail;
  final Video? selectedEpisode;
  final String type;
  final Duration? initialPosition;

  final bool isCollection;

  /// Stands in for the player route in tests.
  ///
  /// `PlayerScreen` owns a `media_kit` `Player`, which no widget test can build,
  /// and what a test has to prove about this screen is exactly the row-to-player
  /// handover: that the remote's centre button on a focused row opens that row's
  /// source. With this set, the route renders the test's own stand-in and is
  /// handed the source it would have played and the alternatives behind it.
  /// Unset in the app.
  @visibleForTesting
  static Widget Function(
    StreamSource source,
    List<StreamSource> alternatives,
  )?
  debugPlayerBuilderForTesting;

  /// Stands in for [StreamHealthChecker.isAlive] in the quick play search, so
  /// a test decides which source answers without a network. Unset in the app.
  @visibleForTesting
  static Future<bool> Function(StreamSource source)?
  debugBestSourceProbeForTesting;

  /// Stands in for the addon scrape, so a test decides what arrives and when.
  /// Unset in the app.
  @visibleForTesting
  static Stream<StreamSource> Function()? debugStreamsForTesting;

  /// Open the best live source by itself once the list has loaded, with the
  /// list one press away ("Choose source", or Back) the whole time.
  final bool quickPlay;

  /// The title has saved progress: play it from the source it was last watched
  /// on, once that source turns up among the streams. When it does not (addon
  /// removed, torrent gone) this falls back to quick play or the list.
  final bool resumeLastSource;

  const WatchScreen({
    super.key,
    required this.detail,
    this.selectedEpisode,
    required this.type,
    this.initialPosition,
    this.isCollection = false,
    this.quickPlay = false,
    this.resumeLastSource = false,
  });

  @override
  State<WatchScreen> createState() => _WatchScreenState();
}

class _WatchScreenState extends State<WatchScreen>
    with SingleTickerProviderStateMixin {
  bool get _isCollection =>
      widget.isCollection ||
      widget.type == 'collections' ||
      widget.type == 'collection' ||
      widget.detail.isCollection ||
      (widget.selectedEpisode != null &&
          widget.selectedEpisode!.id.startsWith('tt') &&
          (widget.detail.type == 'collections' ||
              widget.detail.type == 'collection' ||
              widget.detail.isCollection));

  // Stream sources
  final List<StreamSource> _sources = [];
  final List<StreamSource> _pendingSources = [];
  final List<SubtitleVariant> _discoveredSubtitles = [];
  final Set<String> _seenSubtitleUrls = {};
  Timer? _sourceBatchTimer;
  bool _isLoadingSources = true;
  StreamSubscription<StreamSource>? _streamSub;

  void _recordSubtitles(List<SubtitleVariant>? subs) {
    if (subs == null || subs.isEmpty) return;
    for (final s in subs) {
      if (_seenSubtitleUrls.add(s.downloadUrl.toLowerCase())) {
        _discoveredSubtitles.add(s);
      }
    }
  }

  // ── Auto-probe ────────────────────────────────────────────────────────────
  //
  // Every direct HTTP source is quietly test-opened in the background (a ranged
  // GET through [StreamHealthChecker], a few at a time) and the list re-ranks as
  // the answers land: verified sources rise to the top, sources that do not
  // answer sink to the bottom. Without it, picking a stream was a hunt.
  //
  // Debrid resolve links are deliberately *not* probed: opening one asks the
  // provider to fetch the torrent, and probing thirty of them would fill the
  // user's Debrid account. A debrid link the addon marks as cached (`[RD+]`)
  // ranks with the verified ones instead. Rows keep their identity across the
  // re-rank (see `findItemIndexCallback`), so the remote's focus stays on the
  // row it is on.
  final Map<StreamSource, _SourceHealth> _health = Map.identity();
  final List<StreamSource> _probeQueue = [];
  int _probesInFlight = 0;
  int _probesStarted = 0;
  Timer? _healthFlushTimer;
  bool _disposed = false;
  static const int _maxConcurrentProbes = 4;
  static const int _maxProbes = 60;

  /// The source that carries [_firstSourceFocusNode]: the top row when the
  /// list first appears. Pinned to the source, not to index 0, so a re-rank
  /// never hands the focused node to a different row.
  StreamSource? _anchorSource;

  /// One focus node per row, kept by source identity, so the screen can hand
  /// focus to a specific row (see [_jumpToFirstVerified]).
  final Map<StreamSource, FocusNode> _rowNodes = Map.identity();

  /// Whether the one automatic jump to a verified source has been spent.
  bool _autoFocusSpent = false;

  FocusNode _rowNodeFor(StreamSource s) {
    if (identical(s, _anchorSource)) return _firstSourceFocusNode;
    return _rowNodes.putIfAbsent(
      s,
      () => FocusNode(debugLabel: 'WatchSourceRow'),
    );
  }

  /// The remote opened this screen on the top row and has not moved; the
  /// first probe to verify a source should not leave it there pressing OK on
  /// something unchecked. Once only, and only while the user is still on the
  /// row the screen put them on - a user who has moved is never yanked.
  void _jumpToFirstVerified() {
    if (_autoFocusSpent || !FormFactorService.hasRemoteInput) return;
    if (!_firstSourceFocusNode.hasFocus) return;
    final anchor = _anchorSource;
    if (anchor != null && _health[anchor] == _SourceHealth.ok) {
      _autoFocusSpent = true;
      return;
    }
    final list = _filteredSources;
    if (list.isEmpty || _health[list.first] != _SourceHealth.ok) return;
    if (identical(list.first, anchor)) return;
    _autoFocusSpent = true;
    final node = _rowNodeFor(list.first);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || node.context == null) return;
      node.requestFocus();
      Scrollable.ensureVisible(
        node.context!,
        alignment: 0.3,
        duration: ZplayMotion.base,
        curve: ZplayMotion.standard,
      );
    });
  }

  void _updateAnchor(List<StreamSource> sources) {
    if (sources.isEmpty) return;
    if (_anchorSource == null ||
        !sources.any((s) => identical(s, _anchorSource))) {
      // Never move the anchor's node onto a row that is focused through its
      // own node: swapping a focused row's node drops the remote's focus.
      final candidateFocused = _rowNodes[sources.first]?.hasFocus ?? false;
      if (!_firstSourceFocusNode.hasFocus && !candidateFocused) {
        _anchorSource = sources.first;
      }
    }
  }

  int? _indexOfKey(List<StreamSource> sources, Key key) {
    if (key is! ObjectKey) return null;
    final i = sources.indexWhere((s) => identical(s, key.value));
    return i < 0 ? null : i;
  }

  bool _isProbeable(StreamSource s) {
    final ext = s.externalUrl;
    if (ext != null && ext.isNotEmpty) return false;
    final u = s.url;
    return s.isHttpDirect && u != null && u.startsWith('http');
  }

  void _enqueueProbes(Iterable<StreamSource> batch) {
    for (final src in batch) {
      if (_probesStarted + _probeQueue.length >= _maxProbes) break;
      if (!_isProbeable(src) || _health.containsKey(src)) continue;
      _health[src] = _SourceHealth.checking;
      _probeQueue.add(src);
    }
    _pumpProbes();
  }

  void _pumpProbes() {
    while (!_disposed &&
        _probesInFlight < _maxConcurrentProbes &&
        _probeQueue.isNotEmpty) {
      final src = _probeQueue.removeAt(0);
      _probesInFlight++;
      _probesStarted++;
      StreamHealthChecker.isAlive(src)
          .timeout(const Duration(seconds: 8), onTimeout: () => false)
          .catchError((_) => false)
          .then((alive) {
            _probesInFlight--;
            if (_disposed) return;
            _health[src] = alive ? _SourceHealth.ok : _SourceHealth.dead;
            // Batched: a burst of answers re-ranks the list once, not per row.
            _healthFlushTimer ??= Timer(const Duration(milliseconds: 300), () {
              _healthFlushTimer = null;
              if (!mounted) return;
              setState(() {});
              _jumpToFirstVerified();
            });
            _pumpProbes();
          });
    }
  }

  static bool _isCachedDebrid(StreamSource s) {
    if (!s.isDebrid) return false;
    final n = '${s.name ?? ''} ${s.title ?? ''}'.toLowerCase();
    return n.contains('+]') || n.contains('cached') || n.contains('⚡');
  }

  /// 0 = known good, 1 = unknown / still checking, 2 = weak, 3 = not answering.
  int _healthTier(StreamSource s) {
    switch (_health[s]) {
      case _SourceHealth.ok:
        return 0;
      case _SourceHealth.dead:
        return 3;
      default:
        break;
    }
    if (_isCachedDebrid(s)) return 0;
    if (s.isTorrent && !_debridReady && (s.seeders ?? 1) == 0) return 2;
    return 1;
  }

  // Animation
  late AnimationController _animController;
  late Animation<double> _fadeAnim;
  late Animation<Offset> _slideAnim;

  // Scroll
  final ScrollController _sourcesScrollController = ScrollController();
  final ScrollController _mainScrollController = ScrollController();

  /// Where a remote starts on this screen: the first source row.
  ///
  /// A pushed route opens with its own `FocusScope` holding focus, and a
  /// directional search from a node whose rect is the whole screen looks for a
  /// neighbour *outside* that rectangle — every row is inside it, so the first
  /// arrow press did nothing and no control on this page could be reached or
  /// activated from a D-pad at all. The screen therefore owns the node and
  /// requests it once a row exists, the same shape [PlayerScreen] uses for its
  /// transport: the state holds the node, the child attaches it, and the request
  /// is made after the frame that built it.
  final FocusNode _firstSourceFocusNode = FocusNode(
    debugLabel: 'WatchFirstSourceRow',
  );

  // Addon priority caching
  Map<String, int>? _cachedAddonOrder;
  Map<String, int> get _addonOrder {
    if (_cachedAddonOrder != null) return _cachedAddonOrder!;
    final map = <String, int>{};
    final allAddons = AddonManager.instance.addons;
    for (int i = 0; i < allAddons.length; i++) {
      final a = allAddons[i];
      map[a.manifest.name.toLowerCase()] = i;
      map[a.manifest.id.toLowerCase()] = i;
      if (a.manifest.id == 'builtin.zplayhttp' ||
          a.baseUrl == 'builtin:zplayhttp') {
        map['zplayhttp'] = i;
      }
      if (a.manifest.id == 'builtin.zplay' || a.baseUrl == 'builtin:zplay') {
        map['zplay'] = i;
      }
    }
    return _cachedAddonOrder = map;
  }

  @override
  void initState() {
    super.initState();

    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );
    _fadeAnim = CurvedAnimation(parent: _animController, curve: Curves.easeOut);
    _slideAnim = Tween<Offset>(begin: const Offset(0, 0.03), end: Offset.zero)
        .animate(
          CurvedAnimation(parent: _animController, curve: Curves.easeOutCubic),
        );

    _animController.forward();
    if (_quickPlaySearching && FormFactorService.hasRemoteInput) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _quickPlaySearching) _chooseSourceNode.requestFocus();
      });
    }
    _loadDebridState();
    _loadStreams();
    if (_resumePending) unawaited(_loadLastSource());

    // A hash remembered as refused while this screen is open (the player writes
    // one the moment a provider refuses) has to reach the list, so the badge and
    // the ordering follow without a reopen.
    DebridRejectionStore.revision.addListener(_onRejectionsChanged);
  }

  @override
  void dispose() {
    _disposed = true;
    _healthFlushTimer?.cancel();
    _probeQueue.clear();
    DebridRejectionStore.revision.removeListener(_onRejectionsChanged);
    _streamSub?.cancel();
    _streamSub = null;
    StreamService.stopAllScrapers();
    _sourceBatchTimer?.cancel();
    _quickPlayStartTimer?.cancel();
    _resumeTimer?.cancel();
    _quickPlayRun++;
    _chooseSourceNode.dispose();
    _animController.dispose();
    _sourcesScrollController.dispose();
    _mainScrollController.dispose();
    _firstSourceFocusNode.dispose();
    for (final node in _rowNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  /// The rejection memory changed somewhere (the player remembers a refusal),
  /// so the badges and the ordering of the source list are stale.
  void _onRejectionsChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadStreams() async {
    _streamSub?.cancel();
    _streamSub = null;
    StreamService.stopAllScrapers();

    final streamId = widget.selectedEpisode?.id ?? widget.detail.id;

    // 1. Immediately inject any embedded streams from the video (e.g. Torbox/Debrid direct streams)
    if (widget.selectedEpisode != null &&
        widget.selectedEpisode!.streams.isNotEmpty) {
      for (final s in widget.selectedEpisode!.streams) {
        _recordSubtitles(s.subtitles);
      }
      _pendingSources.addAll(widget.selectedEpisode!.streams);
      _flushPendingSources();
    }

    final isColl = _isCollection;
    final effectiveType = isColl ? 'movie' : widget.type;
    final effectiveTitle = (isColl && widget.selectedEpisode != null)
        ? widget.selectedEpisode!.title
        : widget.detail.name;
    final epReleased = widget.selectedEpisode?.released;
    final effectiveYear =
        (isColl && epReleased != null && epReleased.length >= 4)
        ? int.tryParse(epReleased.substring(0, 4))
        : int.tryParse(widget.detail.year ?? '');
    final effectiveSeason = isColl ? null : widget.selectedEpisode?.season;
    final effectiveEpisode = isColl ? null : widget.selectedEpisode?.episode;

    final streams =
        WatchScreen.debugStreamsForTesting?.call() ??
        StreamService.fetchStreams(
          type: effectiveType,
          id: streamId,
          title: effectiveTitle,
          year: effectiveYear,
          season: effectiveSeason,
          episode: effectiveEpisode,
          genres: widget.detail.genres,
        );
    _streamSub = streams.listen(
          (source) {
            if (!mounted) return;
            _recordSubtitles(source.subtitles);
            _pendingSources.add(source);
            if (_sources.isEmpty) {
              _flushPendingSources();
            } else {
              _sourceBatchTimer ??= Timer(
                const Duration(milliseconds: 50),
                _flushPendingSources,
              );
            }
          },
          onError: (_) {},
          onDone: () {
            _flushPendingSources();
            if (mounted && _isLoadingSources) {
              setState(() => _isLoadingSources = false);
            }
            _tryResume();
            _giveUpResume();
            _startQuickPlay();
          },
        );
  }

  void _flushPendingSources() {
    _sourceBatchTimer?.cancel();
    _sourceBatchTimer = null;
    if (!mounted || _pendingSources.isEmpty) return;

    final bool firstBatch = _sources.isEmpty;
    final batch = List<StreamSource>.of(_pendingSources);
    _pendingSources.clear();
    setState(() {
      _sources.addAll(batch);
    });
    _enqueueProbes(batch);
    // The list is on screen from this frame, so this is the first moment the
    // first row exists to be focused.
    _tryResume();
    if (firstBatch) {
      _focusFirstSourceRow();
      _armQuickPlay();
    } else if (_quickPlayGraceSpent) {
      // The grace ran out with only torrents listed; a new batch may hold the
      // HTTP source the search was waiting for.
      _startQuickPlay();
    }
  }

  /// Hands focus to the first source row, once one has been built.
  ///
  /// Without this the route's own scope keeps focus and the page is inert to a
  /// remote; see [_firstSourceFocusNode]. The node is not attached until the row
  /// that carries it is built, and a request made before that rides the node's
  /// reparent, so this is safe to call as soon as the first batch is set.
  ///
  /// The scroll is the second half: the framework only ensures a focused node is
  /// visible for traversal-driven focus (`FocusTraversalPolicy
  /// .defaultTraversalRequestFocusCallback`), so a programmatic request would
  /// otherwise leave the row exactly where it was — below the fold on a short
  /// window, since the info region sits above the list.
  void _focusFirstSourceRow() {
    // The quick play overlay holds the remote until it goes away.
    if (!FormFactorService.hasRemoteInput || _quickPlaySearching) return;
    final node = _firstSourceFocusNode;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final BuildContext? rowContext = node.context;
      // Null when the row was never built — the list is below the fold and the
      // viewport has not reached it. Nothing to focus, and nothing to scroll to.
      if (rowContext == null) return;
      node.requestFocus();
      Scrollable.ensureVisible(
        rowContext,
        alignment: 0.5,
        duration: ZplayMotion.base,
        curve: ZplayMotion.standard,
      );
    });
  }

  // ── Quick play ────────────────────────────────────────────────────────────
  //
  // With [WatchScreen.quickPlay] the screen opens behind a quiet overlay and,
  // once the list is in, walks the ranking the viewer would see with
  // [BestSourceFinder] and opens the first source that answers. The list is
  // underneath the whole time: Choose source or Back cancels the search and
  // uncovers it, and a search that finds nothing simply goes away.
  //
  // One search per screen instance ([_quickPlayDone]), so coming back from the
  // player lands on the list rather than on a search that would relaunch it.
  // [_quickPlayRun] is bumped by every cancel, and an answer from an older run
  // is dropped on the floor.

  /// Whether the overlay is up: from the first frame until the search ends.
  late bool _quickPlaySearching = widget.quickPlay;
  bool _quickPlayDone = false;
  int _quickPlayRun = 0;
  String? _quickPlayProgress;
  Timer? _quickPlayStartTimer;
  bool _quickPlayGraceSpent = false;
  final FocusNode _chooseSourceNode = FocusNode(
    debugLabel: 'WatchQuickPlayChooseSource',
  );

  /// How long a slow addon may hold the search back once sources are listed.
  ///
  /// The scrape's own end can be half a minute away behind one dead provider,
  /// and a viewer who pressed Play is watching the overlay meanwhile. Four
  /// seconds after the first batch the ranking has the fast providers in it,
  /// which is where a live source almost always is.
  static const Duration _quickPlayGrace = Duration(seconds: 4);

  /// A source quick play may open by itself: never a link out of the app.
  static bool _isAutoOpenable(StreamSource s) {
    final ext = s.externalUrl;
    if (ext != null && ext.isNotEmpty) return false;
    final url = s.url?.trim().toLowerCase() ?? '';
    return !url.startsWith('stremio:');
  }

  void _armQuickPlay() {
    if (_quickPlayDone || !_quickPlaySearching || _resumePending) return;
    _quickPlayStartTimer ??= Timer(_quickPlayGrace, () {
      _quickPlayGraceSpent = true;
      _startQuickPlay();
    });
  }

  /// What [BestSourceFinder] treats as a torrent: never probed, opened only
  /// when every HTTP candidate refused.
  static bool _isTorrentCandidate(StreamSource s) =>
      (s.infoHash?.trim().isNotEmpty ?? false) ||
      (s.url?.trim().startsWith('magnet:') ?? false);

  void _startQuickPlay() {
    _quickPlayStartTimer?.cancel();
    _quickPlayStartTimer = null;
    if (!mounted || _quickPlayDone || !_quickPlaySearching || _resumePending) {
      return;
    }

    // The list the viewer sees, in the order they see it.
    final ranked = _filteredSources;
    final candidates = BestSourceFinder.prepare(
      ranked.where(_isAutoOpenable).toList(),
    );
    // The finder opens a torrent unprobed when it has no HTTP candidate, which
    // is only "torrent last" once the scrape is over: an HTTP source that has
    // not arrived yet has not failed. Wait for one, or for the end.
    if (_isLoadingSources && !candidates.any((s) => !_isTorrentCandidate(s))) {
      return;
    }
    _quickPlayDone = true;
    if (candidates.isEmpty) {
      _endQuickPlay();
      return;
    }
    unawaited(_runQuickPlay(ranked, candidates));
  }

  Future<void> _runQuickPlay(
    List<StreamSource> ranked,
    List<StreamSource> candidates,
  ) async {
    final int run = ++_quickPlayRun;
    bool stale() => !mounted || run != _quickPlayRun;

    final StreamSource? found = await BestSourceFinder.find(
      candidates,
      probe: WatchScreen.debugBestSourceProbeForTesting,
      isCancelled: stale,
      onProgress: (checked, total) {
        if (stale()) return;
        setState(() => _quickPlayProgress = 'Testing $checked of $total…');
      },
    );
    if (!mounted || run != _quickPlayRun) return;

    if (found == null) {
      _endQuickPlay();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('No source answered. Choose one from the list.'),
        ),
      );
      return;
    }

    final int index = ranked.indexWhere((s) => identical(s, found));
    setState(() {
      _quickPlaySearching = false;
      _quickPlayProgress = null;
    });
    // One frame for the list to take focus again, so the route remembers a
    // row and Back from the player lands the remote on it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (FormFactorService.hasRemoteInput &&
          _firstSourceFocusNode.context != null) {
        _firstSourceFocusNode.requestFocus();
      }
      _playSourceAt(ranked, index);
    });
  }

  // ── Resume on the last source ─────────────────────────────────────────────
  //
  // With [WatchScreen.resumeLastSource] the source this title was last played
  // on is looked up and, once it shows up among the streams, opened at once.
  // Until then quick play (if on) is held back; if the source never shows up
  // within [_resumeWait] or the scrape ends, the screen behaves as if the flag
  // were not set.

  late bool _resumePending = widget.resumeLastSource;
  LastSource? _lastSource;
  Timer? _resumeTimer;
  static const Duration _resumeWait = Duration(seconds: 8);

  Future<void> _loadLastSource() async {
    final Video? ep = widget.selectedEpisode;
    final String key = LastSource.keyFor(
      widget.detail.id,
      season: ep?.season,
      episode: ep?.episode,
    );
    LastSource? record;
    try {
      record = await LastSourceStore.lookup(key);
    } catch (_) {}
    if (!mounted || !_resumePending) return;
    if (record == null) {
      _giveUpResume();
      return;
    }
    _lastSource = record;
    _resumeTimer = Timer(_resumeWait, _giveUpResume);
    if (!_quickPlaySearching && !_quickPlayDone) {
      setState(() => _quickPlaySearching = true);
    }
    _tryResume();
  }

  /// Opens the remembered source if it is in the list now.
  void _tryResume() {
    final LastSource? record = _lastSource;
    if (!_resumePending || record == null || !mounted) return;
    final ranked = _filteredSources;
    final StreamSource? found = record.findIn(
      ranked.where(_isAutoOpenable).toList(),
    );
    if (found == null) return;
    final int index = ranked.indexWhere((s) => identical(s, found));
    _resumePending = false;
    _resumeTimer?.cancel();
    _quickPlayDone = true;
    _quickPlayRun++;
    _quickPlayStartTimer?.cancel();
    _quickPlayStartTimer = null;
    setState(() {
      _quickPlaySearching = false;
      _quickPlayProgress = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (FormFactorService.hasRemoteInput &&
          _firstSourceFocusNode.context != null) {
        _firstSourceFocusNode.requestFocus();
      }
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Resuming on ${record.label}')),
      );
      _playSourceAt(ranked, index);
    });
  }

  /// No remembered source to use: carry on as without the flag.
  void _giveUpResume() {
    if (!_resumePending) return;
    _resumePending = false;
    _resumeTimer?.cancel();
    if (widget.quickPlay) {
      if (_sources.isNotEmpty) _armQuickPlay();
    } else if (_quickPlaySearching) {
      _endQuickPlay();
    }
  }

  /// Choose source, or Back: stop looking and show the list.
  void _cancelQuickPlay() {
    _resumePending = false;
    _resumeTimer?.cancel();
    _quickPlayRun++;
    _quickPlayDone = true;
    _quickPlayStartTimer?.cancel();
    _quickPlayStartTimer = null;
    _endQuickPlay();
  }

  void _endQuickPlay() {
    if (!mounted) return;
    setState(() {
      _quickPlaySearching = false;
      _quickPlayProgress = null;
    });
    if (_sources.isNotEmpty) _focusFirstSourceRow();
  }

  /// Starts the source at [index], carrying the ranked remainder behind it.
  void _playSourceAt(List<StreamSource> sources, int index) {
    _openSource(
      sources[index],
      alternatives: _alternativesAfter(sources, index),
    );
  }

  /// Starts [s], or leaves the app when the source is a link to somewhere else.
  ///
  /// Owned here rather than by the row so a row stays presentational: it draws
  /// itself, takes the ring and reports activation, and the screen decides what
  /// activation means. That split is what lets the D-pad handover be tested
  /// without building a media_kit player.
  void _openSource(
    StreamSource source, {
    required List<StreamSource> alternatives,
  }) {
    HapticFeedback.lightImpact();

    final String? externalUrl = source.externalUrl;
    if (externalUrl != null && externalUrl.isNotEmpty) {
      final uri = ExternalUrlPolicy.parse(externalUrl);
      if (uri == null) return;
      if (uri.scheme == 'stremio') {
        // Example: stremio:///detail/movie/tt28479262
        final segments = uri.pathSegments;
        if (uri.host == 'detail' && segments.length >= 2) {
          Navigator.push(
            context,
            CinematicSlideRoute(
              page: DetailsPage(
                movie: Movie(
                  id: segments[1],
                  type: segments[0],
                  name: source.name ?? 'Unknown',
                  addonBaseUrl: 'https://v3-cinemeta.strem.io',
                ),
              ),
            ),
          );
        }
        return;
      }
      unawaited(
        launchUrl(
          uri,
          mode: LaunchMode.externalApplication,
        ).catchError((_) => false),
      );
      return;
    }

    final bool isCollection = widget.detail.isCollection;
    final Video? episode = widget.selectedEpisode;
    final String effectiveTitle =
        (isCollection && episode != null && episode.title.isNotEmpty)
        ? episode.title
        : source.displayTitle;

    CrashBreadcrumbs.stream(
      'open',
      title: source.displayTitle,
      addon: source.addonName,
    );
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _buildPlayer(source, effectiveTitle, alternatives),
      ),
    );
  }

  Widget _buildPlayer(
    StreamSource source,
    String title,
    List<StreamSource> alternatives,
  ) {
    final override = WatchScreen.debugPlayerBuilderForTesting;
    if (override != null) return override(source, alternatives);
    return PlayerScreen(
      source: source,
      title: title,
      backdropUrl: widget.detail.background ?? widget.detail.poster,
      logoUrl: widget.detail.logo,
      detail: widget.detail,
      episode: widget.selectedEpisode,
      initialPosition: widget.initialPosition,
      initialSubtitles: _discoveredSubtitles,
      alternatives: alternatives.isEmpty ? null : alternatives,
    );
  }

  String? _selectedAddonFilter;
  String? _selectedSizeFilter;
  String _selectedTypeFilter = 'all'; // 'all', 'debrid', 'torrent', 'direct'
  String _selectedSeederFilter =
      'all'; // 'all', 'most', '50+', '20+', '5+', '1+'
  String _selectedAudioFilter =
      'all'; // 'all', 'multi', 'english', 'hindi', 'german', 'french', 'spanish', 'spanish_castilian', 'spanish_latino', 'russian', 'japanese', 'italian'

  /// Whether torrent sources will be resolved by a Debrid service rather than by
  /// the local P2P engine, so the list can count and label them accordingly.
  bool _debridReady = false;
  String? _debridServiceName;

  Future<void> _loadDebridState() async {
    final ready = DebridService.isDebridReady.value;
    final service = ready ? await DebridService().getSelectedService() : null;
    if (!mounted) return;
    setState(() {
      _debridReady = ready;
      _debridServiceName = service;
    });
  }

  /// A Debrid source is either a link an addon already resolved for us, or a
  /// magnet that our active Debrid service will resolve in the cloud.
  bool _isDebridSource(StreamSource s) =>
      s.isDebridPlayable(debridReady: _debridReady);

  List<StreamSource> get _filteredSources {
    var list = List<StreamSource>.from(_sources);
    if (_selectedAddonFilter != null) {
      list = list.where((s) => s.addonName == _selectedAddonFilter).toList();
    }
    if (_selectedTypeFilter == 'debrid') {
      list = list.where(_isDebridSource).toList();
    } else if (_selectedTypeFilter == 'torrent') {
      list = list.where((s) => s.isTorrent).toList();
    } else if (_selectedTypeFilter == 'direct') {
      list = list.where((s) => s.isHttpDirect).toList();
    }
    if (_selectedSizeFilter != null) {
      switch (_selectedSizeFilter) {
        case '<1gb':
          list = list.where((s) {
            final sz = s.sizeBytes;
            return sz != null && sz < 1024 * 1024 * 1024;
          }).toList();
          break;
        case '1-5gb':
          list = list.where((s) {
            final sz = s.sizeBytes;
            return sz != null &&
                sz >= 1024 * 1024 * 1024 &&
                sz <= 5.0 * 1024 * 1024 * 1024;
          }).toList();
          break;
        case '5-15gb':
          list = list.where((s) {
            final sz = s.sizeBytes;
            return sz != null &&
                sz > 5.0 * 1024 * 1024 * 1024 &&
                sz <= 15.0 * 1024 * 1024 * 1024;
          }).toList();
          break;
        case '15-30gb':
          list = list.where((s) {
            final sz = s.sizeBytes;
            return sz != null &&
                sz > 15.0 * 1024 * 1024 * 1024 &&
                sz <= 30.0 * 1024 * 1024 * 1024;
          }).toList();
          break;
        case '>30gb':
          list = list.where((s) {
            final sz = s.sizeBytes;
            return sz != null && sz > 30.0 * 1024 * 1024 * 1024;
          }).toList();
          break;
      }
    }

    if (_selectedSeederFilter == '50+') {
      list = list.where((s) => (s.seeders ?? 0) >= 50).toList();
    } else if (_selectedSeederFilter == '20+') {
      list = list.where((s) => (s.seeders ?? 0) >= 20).toList();
    } else if (_selectedSeederFilter == '5+') {
      list = list.where((s) => (s.seeders ?? 0) >= 5).toList();
    } else if (_selectedSeederFilter == '1+') {
      list = list.where((s) => (s.seeders ?? 0) >= 1).toList();
    }

    // Filter by audio language / dub
    if (_selectedAudioFilter != 'all') {
      list = list
          .where(
            (s) => s.hasAudioLanguage(
              _selectedAudioFilter,
              mediaTitle: widget.detail.name,
            ),
          )
          .toList();
    }

    // Filter by active status of built-in providers. Torrents stay listed while a
    // Debrid service can resolve them, even with the local P2P engine switched off.
    if (!AddonManager.instance.isZplayActive && !_debridReady) {
      list = list.where((s) => !s.isTorrent || s.isDebrid).toList();
    }
    if (!AddonManager.instance.isZplayHttpActive) {
      list = list
          .where((s) => s.addonName.toLowerCase() != 'zplayhttp')
          .toList();
    }

    // Cached dynamic addon priority lookup from user's installed addons order
    final addonOrder = _addonOrder;
    final isCustomBuiltin = BuiltinProvidersSettingsService.instance.isCustom;

    list.sort((a, b) {
      final isHttpA = a.addonName.toLowerCase() == 'zplayhttp';
      final isHttpB = b.addonName.toLowerCase() == 'zplayhttp';

      // When custom Built-in providers mode is active, provider rank strictly dictates order
      if (isCustomBuiltin && isHttpA && isHttpB) {
        final pidA =
            a.providerId ?? BuiltinProvidersSettingsService.detectProviderId(a);
        final pidB =
            b.providerId ?? BuiltinProvidersSettingsService.detectProviderId(b);
        final rankA = BuiltinProvidersSettingsService.instance.getProviderRank(
          pidA,
        );
        final rankB = BuiltinProvidersSettingsService.instance.getProviderRank(
          pidB,
        );
        if (rankA != rankB) {
          return rankA.compareTo(rankB);
        }
        // Within the same provider, sort by secondary filter / quality:
        if (_selectedSeederFilter == 'most') {
          return (b.seeders ?? 0).compareTo(a.seeders ?? 0);
        } else if (_selectedSizeFilter == 'largest') {
          return (b.sizeBytes ?? 0).compareTo(a.sizeBytes ?? 0);
        } else if (_selectedSizeFilter == 'smallest') {
          return (a.sizeBytes ?? double.infinity).compareTo(
            b.sizeBytes ?? double.infinity,
          );
        } else {
          final qComp = b.qualityRank.compareTo(a.qualityRank);
          if (qComp != 0) return qComp;
          return (b.seeders ?? 0).compareTo(a.seeders ?? 0);
        }
      }

      // Addon-level order comparison
      final orderA = addonOrder[a.addonName.toLowerCase()] ?? 999;
      final orderB = addonOrder[b.addonName.toLowerCase()] ?? 999;
      if (orderA != orderB) {
        return orderA.compareTo(orderB);
      }

      // Standard sort across streams of the same addon
      if (_selectedSeederFilter == 'most') {
        return (b.seeders ?? 0).compareTo(a.seeders ?? 0);
      } else if (_selectedSizeFilter == 'largest') {
        return (b.sizeBytes ?? 0).compareTo(a.sizeBytes ?? 0);
      } else if (_selectedSizeFilter == 'smallest') {
        return (a.sizeBytes ?? double.infinity).compareTo(
          b.sizeBytes ?? double.infinity,
        );
      } else {
        final qComp = b.qualityRank.compareTo(a.qualityRank);
        if (qComp != 0) return qComp;
        return (b.seeders ?? 0).compareTo(a.seeders ?? 0);
      }
    });

    // Torrents the provider has already refused sink to the bottom, keeping the
    // ranking above intact inside both groups. They stay listed and selectable:
    // this is information, not an error, and a refusal only holds until the
    // provider changes its mind. Partitioned by hand because sort() is not
    // stable and would shuffle the ranking it just produced.
    //
    // Inside the usable group the auto-probe's verdict leads: verified first,
    // unknown next, unresponsive last - each tier keeping the ranking above.
    final tiers = List.generate(4, (_) => <StreamSource>[]);
    final refused = <StreamSource>[];
    for (final s in list) {
      if (DebridRejectionStore.instance.isRejected(s.infoHash)) {
        refused.add(s);
      } else {
        tiers[_healthTier(s)].add(s);
      }
    }
    return <StreamSource>[for (final t in tiers) ...t, ...refused];
  }

  /// The ranked remainder behind [index] in the visible list, minus the torrents
  /// a provider has already refused. This is what the player walks when the
  /// source at [index] fails, and handing it back a refused torrent would only
  /// spend one of its attempts.
  List<StreamSource> _alternativesAfter(List<StreamSource> list, int index) {
    final store = DebridRejectionStore.instance;
    return list
        .skip(index + 1)
        .where((s) => !store.isRejected(s.infoHash))
        .toList();
  }

  /// The chip text of each filter now lives on its [_FilterOption] list, so
  /// these three switch ladders — seeder, size and audio — are gone.
  bool _isDesktop() => MediaQuery.sizeOf(context).width >= 900;

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final bgUrl = widget.detail.background ?? widget.detail.poster;
    final isDesktop = _isDesktop();

    final background = Stack(
      children: [
        Positioned.fill(child: ColoredBox(color: context.tokens.bg)),
        if (bgUrl != null) _buildBackdrop(bgUrl, screenSize, isDesktop),
      ],
    );
    final content = Stack(
      children: [
        SafeArea(
          child: isDesktop
              ? _buildDesktopLayout(screenSize)
              : _buildMobileLayout(screenSize),
        ),
        Positioned(
          top: MediaQuery.of(context).padding.top + 8,
          left: 12,
          child: _buildBackButton(),
        ),
      ],
    );

    final page = ValueListenableBuilder<bool>(
      valueListenable: GlassSettings.enabled,
      builder: (context, enabled, _) {
        if (enabled) {
          return LiquidGlassView(
            realTimeCapture: true,
            useSync: true,
            pixelRatio: 0.85,
            refreshRate: LiquidGlassRefreshRate.deviceRefreshRate,
            regionCapture: true,
            backgroundWidget: background,
            child: content,
          );
        }
        return Stack(children: [background, content]);
      },
    );

    return PopScope(
      // Back during a quick play search uncovers the list; it does not leave.
      canPop: !_quickPlaySearching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _quickPlaySearching) _cancelQuickPlay();
      },
      child: Scaffold(
        backgroundColor: context.tokens.bg,
        body: Stack(
          children: [
            ExcludeFocus(
              excluding: _quickPlaySearching,
              child: AbsorbPointer(absorbing: _quickPlaySearching, child: page),
            ),
            Positioned.fill(
              child: AnimatedSwitcher(
                duration: ZplayMotion.of(context, ZplayMotion.base),
                child: _quickPlaySearching
                    ? _buildQuickPlayOverlay()
                    : const SizedBox.shrink(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The quick play overlay: what is being looked for, how far it got, and
  /// the way out to the list.
  Widget _buildQuickPlayOverlay() {
    final tokens = context.tokens;
    final ep = widget.selectedEpisode;
    final title = (_isCollection && ep != null && ep.title.isNotEmpty)
        ? ep.title
        : widget.detail.name;
    return ColoredBox(
      key: const ValueKey('quickPlayOverlay'),
      color: tokens.bg.withValues(alpha: 0.88),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(ZplaySpacing.s24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: ZplayType.title.toStyle(color: tokens.textPrimary),
              ),
              const SizedBox(height: ZplaySpacing.s16),
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: tokens.accent,
                ),
              ),
              const SizedBox(height: ZplaySpacing.s16),
              Text(
                _lastSource != null
                    ? 'Resuming where you left off…'
                    : 'Finding the best source…',
                style: ZplayType.body.toStyle(color: tokens.textSecondary),
              ),
              const SizedBox(height: ZplaySpacing.s8),
              Text(
                _quickPlayProgress ?? ' ',
                style: ZplayType.bodySmall.toStyle(color: tokens.textMuted),
              ),
              const SizedBox(height: ZplaySpacing.s24),
              PillButton(
                label: 'Choose source',
                variant: PillVariant.secondary,
                icon: Icons.list_rounded,
                focusNode: _chooseSourceNode,
                autofocus: FormFactorService.hasRemoteInput,
                onPressed: _cancelQuickPlay,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Backdrop
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildBackdrop(String url, Size screenSize, bool isDesktop) {
    return Positioned.fill(
      child: Stack(
        fit: StackFit.expand,
        children: [
          CachedNetworkImage(
            imageUrl: url,
            cacheManager: AppImageCache.manager,
            fit: BoxFit.cover,
            errorWidget: (_, __, ___) => ColoredBox(color: context.tokens.bg),
          ),
          // Left-to-right dimming: dark on left (text side), lighter on right
          BakedGradient(
            axis: Axis.horizontal,
            gradient: LinearGradient(
              colors: [
                context.tokens.bg.withValues(alpha: isDesktop ? 0.92 : 0.88),
                context.tokens.bg.withValues(alpha: isDesktop ? 0.70 : 0.60),
                context.tokens.bg.withValues(alpha: isDesktop ? 0.20 : 0.15),
              ],
              stops: const [0.0, 0.5, 1.0],
            ),
          ),
          // Bottom vertical gradient for legibility
          BakedGradient(
            axis: Axis.vertical,
            gradient: LinearGradient(
              colors: [
                Colors.transparent,
                context.tokens.bg.withValues(alpha: 0.30),
                context.tokens.bg.withValues(alpha: 0.85),
              ],
              stops: const [0.0, 0.6, 1.0],
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Desktop: side-by-side 60/40
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildDesktopLayout(Size screenSize) {
    final isWide = screenSize.width >= 1500;
    final leftFlex = isWide ? 5 : 5;
    final rightFlex = isWide ? 5 : 6;

    return SlideTransition(
      position: _slideAnim,
      child: FadeTransition(
        opacity: _fadeAnim,
        child: Padding(
          padding: const EdgeInsets.only(
            top: 60,
            left: 48,
            right: 0,
            bottom: 24,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Left: info region
              Expanded(
                flex: leftFlex,
                child: SingleChildScrollView(
                  controller: _mainScrollController,
                  physics: const BouncingScrollPhysics(),
                  child: _buildInfoRegion(isDesktop: true),
                ),
              ),
              const SizedBox(width: ZplaySpacing.s32),
              // Right: sources panel (extends to right edge)
              Expanded(
                flex: rightFlex,
                child: Padding(
                  padding: const EdgeInsets.only(right: ZplaySpacing.s24),
                  child: _buildSourcesPanel(isDesktop: true),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Mobile: stacked vertically
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildMobileLayout(Size screenSize) {
    final filtered = _filteredSources;
    _updateAnchor(filtered);

    return SlideTransition(
      position: _slideAnim,
      child: FadeTransition(
        opacity: _fadeAnim,
        child: CustomScrollView(
          controller: _mainScrollController,
          physics: const BouncingScrollPhysics(),
          slivers: [
            // ── Top padding ──
            const SliverPadding(padding: EdgeInsets.only(top: 60)),

            // ── Info region (single box) ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: ZplaySpacing.s24,
                ),
                child: _buildInfoRegion(isDesktop: false),
              ),
            ),

            const SliverPadding(
              padding: EdgeInsets.only(top: ZplaySpacing.s24),
            ),

            // ── Sources header ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: ZplaySpacing.s24,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.stream_rounded,
                              color: context.tokens.accent,
                              size: 20,
                            ),
                            const SizedBox(width: ZplaySpacing.s8),
                            Text(
                              'Watch Sources',
                              style: ZplayType.title.toStyle(
                                color: context.tokens.textPrimary,
                              ),
                            ),
                          ],
                        ),
                        Text(
                          _isLoadingSources
                              ? (filtered.isEmpty
                                    ? 'Searching sources...'
                                    : '${filtered.length} found · Searching...')
                              : '${filtered.length} source${filtered.length == 1 ? '' : 's'} found',
                          style: ZplayType.bodySmall.toStyle(
                            color: context.tokens.textMuted,
                          ),
                        ),
                      ],
                    ),
                    if (_sources.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          _buildTypeChip(
                            'all',
                            'All (${_sources.length})',
                            Icons.apps_rounded,
                            null,
                          ),
                          _buildTypeChip(
                            'debrid',
                            '⚡ ${_debridServiceName ?? 'Debrid'} (${_sources.where(_isDebridSource).length})',
                            Icons.bolt_rounded,
                            context.tokens.info,
                          ),
                          _buildTypeChip(
                            'torrent',
                            '🧲 Torrents (${_sources.where((s) => s.isTorrent).length})',
                            Icons.share_rounded,
                            context.tokens.accent,
                          ),
                          _buildTypeChip(
                            'direct',
                            '🌐 Direct (${_sources.where((s) => s.isHttpDirect).length})',
                            Icons.link_rounded,
                            context.tokens.success,
                          ),
                        ],
                      ),
                      const SizedBox(height: ZplaySpacing.s8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _buildFilterDropdown(_seederFilterMenu),
                          _buildFilterDropdown(_sizeFilterMenu),
                          _buildFilterDropdown(_addonFilterMenu),
                          _buildFilterDropdown(_audioFilterMenu),
                        ],
                      ),
                    ],
                    const SizedBox(height: ZplaySpacing.s16),
                  ],
                ),
              ),
            ),

            // ── Sources list (virtualized!) ──
            if (_isLoadingSources && filtered.isEmpty)
              SliverPadding(
                padding: const EdgeInsets.symmetric(
                  horizontal: ZplaySpacing.s24,
                ),
                sliver: SliverList.builder(
                  itemCount: 4,
                  itemBuilder: (context, index) => const Padding(
                    padding: EdgeInsets.only(bottom: ZplaySpacing.s8),
                    child: RepaintBoundary(child: _ShimmerCard()),
                  ),
                ),
              )
            else if (!_isLoadingSources && filtered.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: ZplaySpacing.s24),
                  child: _EmptySourcesStateWidget(),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.symmetric(
                  horizontal: ZplaySpacing.s24,
                ),
                sliver: SliverList.builder(
                  itemCount: filtered.length + (_isLoadingSources ? 2 : 0),
                  findChildIndexCallback: (key) => _indexOfKey(filtered, key),
                  itemBuilder: (context, index) {
                    if (index >= filtered.length) {
                      return const Padding(
                        padding: EdgeInsets.only(bottom: ZplaySpacing.s8),
                        child: RepaintBoundary(child: _ShimmerCard()),
                      );
                    }
                    return Padding(
                      padding: const EdgeInsets.only(bottom: ZplaySpacing.s8),
                      child: _SourceCard(
                        key: ObjectKey(filtered[index]),
                        health: _health[filtered[index]],
                        source: filtered[index],
                        detail: widget.detail,
                        focusNode: _rowNodeFor(filtered[index]),
                        onActivate: () => _playSourceAt(filtered, index),
                      ),
                    );
                  },
                ),
              ),

            // ── Bottom padding ──
            const SliverPadding(
              padding: EdgeInsets.only(bottom: ZplaySpacing.s24),
            ),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Info Region
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildInfoRegion({required bool isDesktop}) {
    final meta = widget.detail;
    final ep = widget.selectedEpisode;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Episode info header (if applicable)
        if (ep != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: ZplaySpacing.s12,
              vertical: 6,
            ),
            decoration: BoxDecoration(
              color: context.tokens.accent.withValues(
                alpha: ZplayOpacity.overlayHover,
              ),
              borderRadius: ZplayRadius.smAll,
              border: Border.all(
                color: context.tokens.accent.withValues(alpha: 0.3),
              ),
            ),
            child: Text(
              _isCollection
                  ? 'PART ${ep.episode ?? 1}'
                  : 'S${ep.season ?? '?'}E${ep.episode ?? '?'}',
              style: ZplayType.label
                  .copyWith(weight: FontWeight.w700, letterSpacing: 0.5)
                  .toStyle(color: context.tokens.accent),
            ),
          ),
          const SizedBox(height: ZplaySpacing.s12),
        ],

        // Logo or title
        _buildLogoOrTitle(meta, isDesktop),
        const SizedBox(height: ZplaySpacing.s12),

        // Episode title (if applicable, different from series title)
        if (ep != null && ep.title.isNotEmpty && ep.title != meta.name)
          Padding(
            padding: const EdgeInsets.only(bottom: ZplaySpacing.s12),
            child: Text(
              ep.title,
              style: ZplayType.title.toStyle(
                color: context.tokens.textPrimary.withValues(alpha: 0.85),
              ),
            ),
          ),

        // Meta row
        _buildMetaRow(meta),
        const SizedBox(height: ZplaySpacing.s16),

        // Genre pills
        if (meta.genres.isNotEmpty) ...[
          _buildGenrePills(meta.genres),
          const SizedBox(height: ZplaySpacing.s24),
        ],

        // Synopsis
        if (_getSynopsis() != null) ...[
          _buildSynopsis(_getSynopsis()!),
          const SizedBox(height: ZplaySpacing.s24),
        ],

        // Director
        if (meta.director.isNotEmpty) ...[
          _buildLabelChips('DIRECTOR', meta.director),
          const SizedBox(height: ZplaySpacing.s16),
        ],

        // Cast
        if (meta.cast.isNotEmpty) ...[
          _buildLabelChips('CAST', meta.cast.take(8).toList()),
          const SizedBox(height: ZplaySpacing.s24),
        ],

        // Action bar
        _buildActionBar(),
        const SizedBox(height: ZplaySpacing.s24),
      ],
    );
  }

  String? _getSynopsis() {
    final ep = widget.selectedEpisode;
    if (ep != null && ep.overview != null && ep.overview!.isNotEmpty) {
      return ep.overview;
    }
    return widget.detail.description;
  }

  Widget _buildLogoOrTitle(MovieDetail meta, bool isDesktop) {
    if (meta.logo != null && meta.logo!.isNotEmpty) {
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: isDesktop ? 380 : 260,
          maxHeight: isDesktop ? 120 : 80,
        ),
        child: CachedNetworkImage(
          imageUrl: meta.logo!,
          cacheManager: AppImageCache.manager,
          alignment: Alignment.bottomLeft,
          fit: BoxFit.contain,
          errorWidget: (_, __, ___) => _buildTextTitle(meta.name, isDesktop),
        ),
      );
    }
    return _buildTextTitle(meta.name, isDesktop);
  }

  Widget _buildTextTitle(String text, bool isDesktop) {
    return Text(
      text,
      style: ZplayType.display
          .copyWith(size: isDesktop ? 36 : 28)
          .toStyle(color: context.tokens.textPrimary)
          .copyWith(
            shadows: [
              Shadow(
                color: Colors.black.withValues(alpha: 0.7),
                blurRadius: 20,
                offset: const Offset(0, 4),
              ),
            ],
          ),
    );
  }

  Widget _buildMetaRow(MovieDetail meta) {
    final items = <Widget>[];

    if (meta.year != null && meta.year!.isNotEmpty) {
      items.add(
        Text(
          meta.year!,
          style: ZplayType.body
              .copyWith(weight: FontWeight.w600)
              .toStyle(color: context.tokens.textPrimary),
        ),
      );
    }

    if (meta.runtime != null && meta.runtime!.isNotEmpty) {
      items.add(
        Text(
          meta.runtime!,
          style: ZplayType.body.toStyle(color: context.tokens.textSecondary),
        ),
      );
    }

    if (meta.imdbRating != null && meta.imdbRating!.isNotEmpty) {
      items.add(
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: ZplaySpacing.s8,
            vertical: 3,
          ),
          decoration: BoxDecoration(
            color: context.tokens.warning.withValues(
              alpha: ZplayOpacity.overlayHover,
            ),
            borderRadius: ZplayRadius.xsAll,
            border: Border.all(
              color: context.tokens.warning.withValues(alpha: 0.4),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.star_rounded, color: context.tokens.warning, size: 14),
              const SizedBox(width: 3),
              Text(
                meta.imdbRating!,
                style: ZplayType.bodySmall
                    .copyWith(weight: FontWeight.w700)
                    .toStyle(color: context.tokens.warning),
              ),
            ],
          ),
        ),
      );
    }

    final spaced = <Widget>[];
    for (int i = 0; i < items.length; i++) {
      spaced.add(items[i]);
      if (i < items.length - 1) {
        spaced.add(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: ZplaySpacing.s8),
            child: Text(
              '·',
              style: ZplayType.body.toStyle(color: context.tokens.textMuted),
            ),
          ),
        );
      }
    }

    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 6,
      children: spaced,
    );
  }

  Widget _buildGenrePills(List<String> genres) {
    return Wrap(
      spacing: ZplaySpacing.s8,
      runSpacing: ZplaySpacing.s8,
      children: genres
          .map(
            (g) => Container(
              padding: const EdgeInsets.symmetric(
                horizontal: ZplaySpacing.s12,
                vertical: 6,
              ),
              decoration: BoxDecoration(
                color: context.tokens.textPrimary.withValues(
                  alpha: ZplayOpacity.borderDefault,
                ),
                borderRadius: ZplayRadius.fullAll,
                border: Border.all(
                  color: context.tokens.textPrimary.withValues(
                    alpha: ZplayOpacity.borderMedium,
                  ),
                ),
              ),
              child: Text(
                g,
                style: ZplayType.bodySmall
                    .copyWith(weight: FontWeight.w500)
                    .toStyle(color: context.tokens.textSecondary),
              ),
            ),
          )
          .toList(),
    );
  }

  bool _synopsisExpanded = false;

  Widget _buildSynopsis(String text) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedCrossFade(
          firstChild: Text(
            text,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: ZplayType.body
                .copyWith(height: 1.6)
                .toStyle(color: context.tokens.textSecondary),
          ),
          secondChild: Text(
            text,
            style: ZplayType.body
                .copyWith(height: 1.6)
                .toStyle(color: context.tokens.textSecondary),
          ),
          crossFadeState: _synopsisExpanded
              ? CrossFadeState.showSecond
              : CrossFadeState.showFirst,
          duration: const Duration(milliseconds: 250),
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, constraints) {
            final painter = TextPainter(
              text: TextSpan(
                text: text,
                style: ZplayType.body.copyWith(height: 1.6).toStyle(),
              ),
              maxLines: 3,
              textDirection: TextDirection.ltr,
            )..layout(maxWidth: constraints.maxWidth);

            if (!painter.didExceedMaxLines) return const SizedBox.shrink();

            return FocusableCard(
              onTap: () =>
                  setState(() => _synopsisExpanded = !_synopsisExpanded),
              builder: (context, _) => Text(
                _synopsisExpanded ? 'Show less' : 'Read more',
                style: ZplayType.label
                    .copyWith(weight: FontWeight.w600)
                    .toStyle(color: context.tokens.accent),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildLabelChips(String label, List<String> items) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: ZplayType.caption
              .copyWith(weight: FontWeight.w600, letterSpacing: 1.0)
              .toStyle(color: context.tokens.textMuted),
        ),
        const SizedBox(height: ZplaySpacing.s8),
        Wrap(
          spacing: ZplaySpacing.s8,
          runSpacing: ZplaySpacing.s8,
          children: items
              .map(
                (name) => Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: context.tokens.surfaceRaised,
                    borderRadius: ZplayRadius.fullAll,
                  ),
                  child: Text(
                    name,
                    style: ZplayType.bodySmall.toStyle(
                      color: context.tokens.textSecondary,
                    ),
                  ),
                ),
              )
              .toList(),
        ),
      ],
    );
  }

  Widget _buildActionBar() {
    final links = widget.detail.links.take(4).toList();

    // Fallback if no links provided by addon
    if (links.isEmpty && widget.detail.id.startsWith('tt')) {
      links.add(
        Link(
          name: 'IMDb',
          category: 'imdb',
          url: 'https://www.imdb.com/title/${widget.detail.id}/',
        ),
      );
    }

    if (links.isEmpty) {
      // Generic fallback
      final query = Uri.encodeComponent(
        '${widget.detail.name} ${widget.detail.year ?? ''}',
      );
      links.add(
        Link(
          name: 'Search',
          category: 'web',
          url: 'https://google.com/search?q=$query',
        ),
      );
    }

    return Row(
      children: links.map((link) {
        IconData icon = Icons.link_rounded;
        final nameLower = link.name.toLowerCase();
        final catLower = link.category.toLowerCase();

        if (nameLower.contains('imdb') || catLower.contains('imdb')) {
          icon = Icons.movie_creation_outlined;
        } else if (nameLower.contains('trailer') ||
            catLower.contains('trailer')) {
          icon = Icons.play_circle_outline;
        } else if (nameLower.contains('wiki') || catLower.contains('wiki')) {
          icon = Icons.article_outlined;
        } else if (nameLower.contains('search') ||
            catLower.contains('search')) {
          icon = Icons.search_rounded;
        }

        return Expanded(
          child: Padding(
            padding: EdgeInsets.only(
              right: link == links.last ? 0 : ZplaySpacing.s12,
            ),
            child: _buildActionButton(
              icon,
              link.name,
              onTap: () async {
                HapticFeedback.lightImpact();
                // A trailer link that carries a YouTube key plays in the app's
                // own modal. Everything else - a trailer hosted anywhere but
                // YouTube, a `ytsearch:` row, any other link in the bar - keeps
                // going to the browser exactly as before.
                final isTrailer =
                    nameLower.contains('trailer') ||
                    catLower.contains('trailer');
                final key = isTrailer
                    ? TrailerModal.youtubeKeyFromUrl(link.url)
                    : null;
                if (key != null) {
                  await TrailerModal.show(
                    context,
                    trailerKey: key,
                    title: widget.detail.name,
                  );
                  return;
                }
                final uri = ExternalUrlPolicy.parse(link.url);
                if (uri != null && await canLaunchUrl(uri)) {
                  await launchUrl(uri);
                }
              },
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildActionButton(
    IconData icon,
    String label, {
    required VoidCallback onTap,
  }) {
    return FocusableCard(
      onTap: onTap,
      builder: (context, _) => Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: context.tokens.surface.withValues(alpha: 0.6),
          borderRadius: ZplayRadius.smAll,
          border: Border.all(
            color: context.tokens.textPrimary.withValues(
              alpha: ZplayOpacity.borderSubtle,
            ),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: context.tokens.textSecondary, size: 22),
            const SizedBox(height: ZplaySpacing.s4),
            Text(
              label,
              style: ZplayType.caption.toStyle(
                color: context.tokens.textSecondary,
              ),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Sources Panel
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildSourcesPanel({required bool isDesktop}) {
    final filtered = _filteredSources;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.stream_rounded,
                  color: context.tokens.accent,
                  size: 20,
                ),
                const SizedBox(width: ZplaySpacing.s8),
                Text(
                  'Watch Sources',
                  style: ZplayType.title.toStyle(
                    color: context.tokens.textPrimary,
                  ),
                ),
              ],
            ),
            Flexible(
              child: Text(
                _isLoadingSources
                    ? (filtered.isEmpty
                          ? 'Searching sources...'
                          : '${filtered.length} found · Searching...')
                    : '${filtered.length} source${filtered.length == 1 ? '' : 's'} found',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: ZplayType.bodySmall.toStyle(
                  color: context.tokens.textMuted,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),

        // Stream Type Filter Bar (All / Debrid / Torrents / Direct HTTP)
        if (_sources.isNotEmpty) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _buildTypeChip(
                'all',
                'All (${_sources.length})',
                Icons.apps_rounded,
                null,
              ),
              _buildTypeChip(
                'debrid',
                '⚡ ${_debridServiceName ?? 'Debrid'} (${_sources.where(_isDebridSource).length})',
                Icons.bolt_rounded,
                context.tokens.info,
              ),
              _buildTypeChip(
                'torrent',
                '🧲 Torrents (${_sources.where((s) => s.isTorrent).length})',
                Icons.share_rounded,
                context.tokens.accent,
              ),
              _buildTypeChip(
                'direct',
                '🌐 Direct (${_sources.where((s) => s.isHttpDirect).length})',
                Icons.link_rounded,
                context.tokens.success,
              ),
            ],
          ),
          const SizedBox(height: ZplaySpacing.s8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _buildFilterDropdown(_seederFilterMenu),
              _buildFilterDropdown(_sizeFilterMenu),
              _buildFilterDropdown(_addonFilterMenu),
              _buildFilterDropdown(_audioFilterMenu),
            ],
          ),
          const SizedBox(height: ZplaySpacing.s12),
        ],

        // Source list
        if (isDesktop)
          Expanded(child: _buildSourcesList(filtered, isDesktop))
        else
          _buildSourcesList(filtered, isDesktop),
      ],
    );
  }

  Widget _buildTypeChip(
    String typeKey,
    String label,
    IconData icon,
    Color? color,
  ) {
    final isSelected = _selectedTypeFilter == typeKey;
    final activeColor = color ?? context.tokens.accent;

    return FocusableCard(
      onTap: () {
        setState(() {
          _selectedTypeFilter = typeKey;
        });
      },
      builder: (context, state) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? activeColor.withValues(alpha: 0.25)
              : context.tokens.surface,
          borderRadius: ZplayRadius.smAll,
          border: Border.all(
            color: isSelected
                ? activeColor
                : context.tokens.textPrimary.withValues(
                    alpha: ZplayOpacity.borderMedium,
                  ),
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: isSelected ? activeColor : context.tokens.textEmphasis,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: ZplayType.caption
                  .copyWith(
                    weight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  )
                  .toStyle(
                    color: isSelected
                        ? context.tokens.textPrimary
                        : context.tokens.textEmphasis,
                  ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSourcesList(List<StreamSource> sources, bool isDesktop) {
    if (_isLoadingSources && sources.isEmpty) {
      return Column(
        children: List.filled(
          4,
          const Padding(
            padding: EdgeInsets.only(bottom: ZplaySpacing.s8),
            child: RepaintBoundary(child: _ShimmerCard()),
          ),
        ),
      );
    }

    if (!_isLoadingSources && sources.isEmpty) {
      return const _EmptySourcesStateWidget();
    }

    _updateAnchor(sources);

    final list = ListView.separated(
      controller: isDesktop ? _sourcesScrollController : null,
      shrinkWrap: !isDesktop,
      physics: isDesktop
          ? const BouncingScrollPhysics()
          : const NeverScrollableScrollPhysics(),
      itemCount: sources.length + (_isLoadingSources ? 2 : 0),
      // Rows follow their source when the auto-probe re-ranks the list, so a
      // focused row keeps the remote's focus instead of being rebuilt.
      findItemIndexCallback: (key) => _indexOfKey(sources, key),
      separatorBuilder: (_, __) => const SizedBox(height: ZplaySpacing.s8),
      itemBuilder: (context, index) {
        if (index >= sources.length) {
          return const RepaintBoundary(child: _ShimmerCard());
        }
        return _SourceCard(
          key: ObjectKey(sources[index]),
          health: _health[sources[index]],
          source: sources[index],
          detail: widget.detail,
          playsViaDebrid: _debridReady && sources[index].isMagnet,
          debridServiceName: _debridServiceName,
          focusNode: _rowNodeFor(sources[index]),
          onActivate: () => _playSourceAt(sources, index),
        );
      },
    );

    return list;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Source filters
  //
  // Four chips, each with a popover and a sheet, used to be four copies of the
  // same triplet: a button, a `showGeneralDialog` popover and a
  // `showModalBottomSheet`. They differed in icon, active colour, option list
  // and setter, so a fix landed in one of four. One [_FilterMenu] description
  // now drives one button, one popover and one sheet, and the option list
  // carries its own labels — the three `_get*FilterLabel` switch ladders are
  // gone with it.
  // ─────────────────────────────────────────────────────────────────────────

  /// The seeder filter. Rows the chip cannot fit carry a [short] form:
  /// "Most Seeds (High to Low)" is right in a 230 px popover and too wide for a
  /// 36 px chip.
  _FilterMenu<String> get _seederFilterMenu => _FilterMenu<String>(
    title: 'Seeders Filter',
    accent: context.tokens.success,
    icon: Icons.people_alt_rounded,
    value: _selectedSeederFilter,
    onChanged: (value) => setState(() => _selectedSeederFilter = value),
    options: const [
      _FilterOption<String>('all', label: 'All Seeds'),
      _FilterOption<String>(
        'most',
        label: 'Most Seeds (High to Low)',
        short: 'Most Seeds',
        dividerBefore: true,
      ),
      _FilterOption<String>('50+', label: '50+ Seeds'),
      _FilterOption<String>('20+', label: '20+ Seeds'),
      _FilterOption<String>('5+', label: '5+ Seeds'),
      _FilterOption<String>(
        '1+',
        label: 'Active Seeds (>0)',
        short: 'Active Seeds',
      ),
    ],
  );

  /// The file-size filter. Size buckets and sort orders are one list: the
  /// popover has always ruled a hairline between them, and both surfaces now
  /// read the same order so they cannot drift apart again.
  _FilterMenu<String?> get _sizeFilterMenu => _FilterMenu<String?>(
    title: 'File Size Filter',
    accent: context.tokens.info,
    icon: Icons.data_usage_rounded,
    sheetIcon: Icons.folder_open_rounded,
    highlights: false,
    value: _selectedSizeFilter,
    onChanged: (value) => setState(() => _selectedSizeFilter = value),
    options: const [
      _FilterOption<String?>(null, label: 'All Sizes'),
      _FilterOption<String?>('<1gb', label: '< 1 GB', dividerBefore: true),
      _FilterOption<String?>('1-5gb', label: '1 GB – 5 GB', short: '1–5 GB'),
      _FilterOption<String?>('5-15gb', label: '5 GB – 15 GB', short: '5–15 GB'),
      _FilterOption<String?>(
        '15-30gb',
        label: '15 GB – 30 GB',
        short: '15–30 GB',
      ),
      _FilterOption<String?>('>30gb', label: '> 30 GB', short: '> 30 GB'),
      _FilterOption<String?>(
        'largest',
        label: 'Largest First',
        short: 'Largest',
        dividerBefore: true,
      ),
      _FilterOption<String?>(
        'smallest',
        label: 'Smallest First',
        short: 'Smallest',
      ),
    ],
  );

  /// The addon filter. Its providers are whatever the scrapers returned, so the
  /// menu is built per frame; no sources means no chip at all.
  _FilterMenu<String?>? get _addonFilterMenu {
    final addons = _sources.map((e) => e.addonName).toSet().toList();
    if (addons.isEmpty) return null;

    return _FilterMenu<String?>(
      title: 'Source Provider',
      accent: context.tokens.textPrimary,
      sheetIcon: Icons.extension_rounded,
      highlights: false,
      value: _selectedAddonFilter,
      onChanged: (value) => setState(() => _selectedAddonFilter = value),
      options: [
        const _FilterOption<String?>(null, label: 'All Sources'),
        for (final addon in addons)
          _FilterOption<String?>(
            addon,
            label: addon,
            dividerBefore: addon == addons.first,
          ),
      ],
    );
  }

  /// The audio/dub filter. Every language keeps the token the sheet has always
  /// tinted it with, so this list is per-frame rather than const.
  _FilterMenu<String> get _audioFilterMenu => _FilterMenu<String>(
    title: 'Audio & Dub Language',
    accent: context.tokens.accent,
    icon: Icons.audiotrack_rounded,
    value: _selectedAudioFilter,
    onChanged: (value) => setState(() => _selectedAudioFilter = value),
    options: [
      const _FilterOption<String>('all', label: 'All Audio'),
      const _FilterOption<String>(
        'multi',
        label: '🌐 Multi-Audio',
        dividerBefore: true,
      ),
      const _FilterOption<String>('english', label: '🇺🇸 English / Orig'),
      _FilterOption<String>(
        'hindi',
        label: '🇮🇳 Hindi / Indian',
        tint: context.tokens.warning,
      ),
      _FilterOption<String>(
        'german',
        label: '🇩🇪 German',
        tint: context.tokens.warning,
      ),
      _FilterOption<String>(
        'french',
        label: '🇫🇷 French',
        tint: context.tokens.info,
      ),
      _FilterOption<String>(
        'spanish_castilian',
        label: '🇪🇸 Spanish (Castilian)',
        tint: context.tokens.warning,
      ),
      _FilterOption<String>(
        'spanish_latino',
        label: '🇲🇽 Spanish (Latin)',
        tint: context.tokens.success,
      ),
      _FilterOption<String>(
        'spanish',
        label: '🌎 All Spanish',
        tint: context.tokens.warning,
      ),
      _FilterOption<String>(
        'russian',
        label: '🇷🇺 Russian',
        tint: context.tokens.info,
      ),
      _FilterOption<String>(
        'japanese',
        label: '🇯🇵 Japanese',
        tint: context.tokens.danger,
      ),
      _FilterOption<String>(
        'italian',
        label: '🇮🇹 Italian',
        tint: context.tokens.success,
      ),
    ],
  );

  /// The chip. `menu == null` is a filter with nothing to offer — the addon
  /// filter before the scrapers have named one — and draws nothing, as before.
  Widget _buildFilterDropdown<T>(_FilterMenu<T>? menu) {
    if (menu == null) return const SizedBox.shrink();
    final IconData? icon = menu.icon;

    return Builder(
      builder: (buttonContext) {
        return FocusableCard(
          onTap: () => _isDesktop()
              ? _showFilterMenu(buttonContext, menu)
              : _showFilterSheet(menu),
          builder: (context, _) => DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: ZplayRadius.mdAll,
              boxShadow: [
                BoxShadow(
                  color: context.tokens.bg.withValues(alpha: 0.25),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: PerformanceLiquidLens(
              style: PerformanceGlassStyles.menuButton,
              child: Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  borderRadius: ZplayRadius.mdAll,
                  border: Border.all(
                    color: menu.isActive
                        ? menu.accent.withValues(alpha: 0.6)
                        : context.tokens.textPrimary.withValues(
                            alpha: ZplayOpacity.overlayHover,
                          ),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null) ...[
                      Icon(
                        icon,
                        color: menu.isActive
                            ? menu.accent
                            : context.tokens.textEmphasis,
                        size: 16,
                      ),
                      const SizedBox(width: 6),
                    ],
                    Text(
                      menu.buttonLabel,
                      style: ZplayType.label
                          .copyWith(weight: FontWeight.w600)
                          .toStyle(
                            color: menu.isActive
                                ? menu.accent
                                : context.tokens.textPrimary,
                          ),
                    ),
                    const SizedBox(width: ZplaySpacing.s4),
                    Icon(
                      Icons.arrow_drop_down,
                      color: context.tokens.textEmphasis,
                      size: 20,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// The desktop popover: anchored under the chip, flipped above it when there
  /// is no room below, clipped to 160–420 px so a long provider list scrolls
  /// instead of leaving the screen.
  void _showFilterMenu<T>(BuildContext buttonContext, _FilterMenu<T> menu) {
    final RenderBox button = buttonContext.findRenderObject() as RenderBox;
    final RenderBox overlay =
        Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;
    final Offset buttonOffset = button.localToGlobal(
      Offset.zero,
      ancestor: overlay,
    );
    const double dialogWidth = 230.0;
    final double spaceBelow =
        overlay.size.height - (buttonOffset.dy + button.size.height + 8) - 16;
    final double spaceAbove = buttonOffset.dy - 16;
    final bool openAbove = spaceBelow < 280 && spaceAbove > spaceBelow;

    final double maxMenuHeight = (openAbove ? spaceAbove : spaceBelow).clamp(
      160.0,
      420.0,
    );
    final double? topOffset = openAbove
        ? null
        : (buttonOffset.dy + button.size.height + 8);
    final double? bottomOffset = openAbove
        ? (overlay.size.height - buttonOffset.dy + 8)
        : null;

    final double rawLeft = buttonOffset.dx;
    final double maxLeft = overlay.size.width - dialogWidth - 12.0;
    final double leftOffset = rawLeft.clamp(
      12.0,
      maxLeft > 12.0 ? maxLeft : 12.0,
    );

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return Stack(
          children: [
            Positioned(
              top: topOffset,
              bottom: bottomOffset,
              left: leftOffset,
              child: Material(
                color: Colors.transparent,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.0, end: 1.0),
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOut,
                  builder: (context, value, child) {
                    return Transform.translate(
                      offset: Offset(0, (openAbove ? 10 : -10) * (1 - value)),
                      child: Opacity(
                        opacity: value.clamp(0.0, 1.0),
                        child: child,
                      ),
                    );
                  },
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: ZplayRadius.mdAll,
                      boxShadow: [
                        BoxShadow(
                          color: context.tokens.bg.withValues(alpha: 0.60),
                          blurRadius: 18,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: PerformanceLiquidLens(
                      style: PerformanceGlassStyles.menu,
                      child: Container(
                        width: dialogWidth,
                        constraints: BoxConstraints(maxHeight: maxMenuHeight),
                        padding: const EdgeInsets.all(ZplaySpacing.s8),
                        decoration: BoxDecoration(
                          borderRadius: ZplayRadius.mdAll,
                          border: Border.all(
                            color: context.tokens.textPrimary.withValues(
                              alpha: ZplayOpacity.overlayHover,
                            ),
                          ),
                        ),
                        child: SingleChildScrollView(
                          physics: const BouncingScrollPhysics(),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (final option in menu.options) ...[
                                if (option.dividerBefore) ..._filterDivider(),
                                _buildFilterOptionRow(
                                  title: option.label,
                                  isSelected: option.value == menu.value,
                                  activeColor: option.tint ?? menu.accent,
                                  onTap: () {
                                    menu.onChanged(option.value);
                                    Navigator.pop(dialogContext);
                                  },
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// The phone/TV sheet: the same rows behind the same route the screen has
  /// always pushed, at 55% of the screen height.
  void _showFilterSheet<T>(_FilterMenu<T> menu) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return _buildGlassBottomSheetContainer(
          context: context,
          header: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(ZplaySpacing.s8),
                decoration: BoxDecoration(
                  color: menu.accent.withValues(
                    alpha: ZplayOpacity.overlayHover,
                  ),
                  borderRadius: ZplayRadius.smAll,
                ),
                child: Icon(
                  menu.sheetIcon ?? menu.icon,
                  color: menu.accent,
                  size: 20,
                ),
              ),
              const SizedBox(width: ZplaySpacing.s12),
              Expanded(
                child: Text(
                  menu.title,
                  style: ZplayType.subtitle
                      .copyWith(weight: FontWeight.w700)
                      .toStyle(color: context.tokens.textPrimary),
                ),
              ),
              IconButton(
                icon: Icon(
                  Icons.close,
                  color: context.tokens.textSecondary,
                  size: 20,
                ),
                onPressed: () => Navigator.pop(sheetContext),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.55,
            ),
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final option in menu.options) ...[
                    if (option.dividerBefore) ..._filterDivider(),
                    _buildFilterOptionRow(
                      title: option.label,
                      isSelected: option.value == menu.value,
                      activeColor: option.tint ?? menu.accent,
                      onTap: () {
                        menu.onChanged(option.value);
                        Navigator.pop(sheetContext);
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// The hairline between "reset / sort" and the value buckets, with the space
  /// that separates it from the rows either side.
  List<Widget> _filterDivider() => [
    const SizedBox(height: ZplaySpacing.s4),
    Container(
      height: 1,
      color: context.tokens.textPrimary.withValues(
        alpha: ZplayOpacity.borderMedium,
      ),
    ),
    const SizedBox(height: ZplaySpacing.s4),
  ];

  Widget _buildGlassBottomSheetContainer({
    required BuildContext context,
    required Widget header,
    required Widget content,
  }) {
    return SafeArea(
      child: Container(
        margin: const EdgeInsets.symmetric(
          horizontal: ZplaySpacing.s12,
          vertical: ZplaySpacing.s12,
        ),
        decoration: BoxDecoration(
          borderRadius: ZplayRadius.lgAll,
          color: context.tokens.surfaceOverlay.withValues(alpha: 0.96),
          border: Border.all(
            color: context.tokens.textPrimary.withValues(
              alpha: ZplayOpacity.borderStrong,
            ),
          ),
          boxShadow: [
            BoxShadow(
              color: context.tokens.bg.withValues(alpha: 0.5),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: ZplayRadius.lgAll,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: ZplaySpacing.s12),
                      decoration: BoxDecoration(
                        color: context.tokens.textPrimary.withValues(
                          alpha: 0.3,
                        ),
                        borderRadius: ZplayRadius.xsAll,
                      ),
                    ),
                  ),
                  header,
                  const SizedBox(height: ZplaySpacing.s8),
                  Divider(
                    color: context.tokens.textPrimary.withValues(
                      alpha: ZplayOpacity.borderMedium,
                    ),
                    height: 1,
                  ),
                  const SizedBox(height: ZplaySpacing.s8),
                  content,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// One option row. The popover and the sheet both draw it, which is why it
  /// no longer says "bottom sheet": same padding, same tinted pill and check,
  /// same light haptic on pick.
  Widget _buildFilterOptionRow({
    required String title,
    required bool isSelected,
    required Color activeColor,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      borderRadius: ZplayRadius.mdAll,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
          vertical: ZplaySpacing.s12,
          horizontal: ZplaySpacing.s16,
        ),
        margin: const EdgeInsets.only(bottom: ZplaySpacing.s4),
        decoration: BoxDecoration(
          borderRadius: ZplayRadius.mdAll,
          color: isSelected
              ? activeColor.withValues(alpha: ZplayOpacity.overlayHover)
              : Colors.transparent,
          border: isSelected
              ? Border.all(color: activeColor.withValues(alpha: 0.4))
              : Border.all(color: Colors.transparent),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: ZplayType.subtitle
                    .copyWith(
                      weight: isSelected ? FontWeight.w600 : FontWeight.w500,
                    )
                    .toStyle(
                      color: isSelected
                          ? context.tokens.textPrimary
                          : context.tokens.textEmphasis,
                    ),
              ),
            ),
            if (isSelected)
              Icon(Icons.check_circle_rounded, color: activeColor, size: 20),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Back Button
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildBackButton() {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: context.tokens.bg.withValues(alpha: 0.7),
        shape: BoxShape.circle,
        border: Border.all(
          color: context.tokens.textPrimary.withValues(
            alpha: ZplayOpacity.borderStrong,
          ),
        ),
      ),
      child: IconButton(
        icon: Icon(
          Icons.arrow_back_ios_new_rounded,
          size: 18,
          color: context.tokens.textPrimary,
        ),
        onPressed: () => Navigator.pop(context),
        padding: EdgeInsets.zero,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Source filter description
// ---------------------------------------------------------------------------

/// One row of a source filter menu.
///
/// [label] is what the row draws and [tint] overrides the filter colour on a
/// single row — the audio filter has always coloured each language with its
/// own token. [short] is the compact form the 36 px chip shows, because
/// "Most Seeds (High to Low)" does not fit one. [dividerBefore] carries the
/// section break the popover draws between the reset row, the value buckets
/// and the sort orders.
class _FilterOption<T> {
  const _FilterOption(
    this.value, {
    required this.label,
    this.short,
    this.tint,
    this.dividerBefore = false,
  });

  final T value;
  final String label;
  final String? short;
  final Color? tint;
  final bool dividerBefore;
}

/// One source filter, described once: the chip, the desktop popover and the
/// phone/TV sheet all read this instead of being written out four times.
///
/// [accent] is the sheet header tint, the tint of a selected row that names
/// none, and — when [highlights] is set — the colour the chip takes once it is
/// off its first option. The size and addon chips never light up, which is
/// what `highlights: false` says.
class _FilterMenu<T> {
  const _FilterMenu({
    required this.title,
    required this.accent,
    required this.options,
    required this.value,
    required this.onChanged,
    this.icon,
    this.sheetIcon,
    this.highlights = true,
  });

  /// The sheet header title, e.g. "File Size Filter".
  final String title;

  /// Header glyph tint, and the tint of a selected row that names none.
  final Color accent;

  /// The chip glyph; null draws a text-only chip (the addon filter has none).
  final IconData? icon;

  /// The sheet header glyph. The size and addon filters head their sheet with
  /// a different glyph from their chip.
  final IconData? sheetIcon;

  final List<_FilterOption<T>> options;
  final T value;
  final ValueChanged<T> onChanged;

  /// Whether the chip takes [accent] once it is off its first option.
  final bool highlights;

  bool get isActive => highlights && value != options.first.value;

  /// The chip text: the compact form where there is one, the row label
  /// otherwise. A value that names no option — an addon that dropped out of
  /// the list — falls back to the value itself, as `?? 'All Sources'` did.
  String get buttonLabel {
    for (final option in options) {
      if (option.value == value) return option.short ?? option.label;
    }
    return value == null ? options.first.label : '$value';
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Source Card
// ─────────────────────────────────────────────────────────────────────────────
/// One source in the list, as a real focus target.
///
/// The row used to be a `MouseRegion` around an `InkWell`, which is
/// pointer-first: an `InkWell` does install a focus node, but the row itself
/// drew nothing on focus and the screen never handed the list focus at all, so
/// on a television the page answered no key — Down left it pixel-identical and
/// the centre button started nothing, which made the player unreachable from
/// the couch. It is now the house pair: [FocusableCard] for the node, the
/// `ActivateIntent` binding and the hover/press state, and the focus ring for
/// the one focus indicator every other card in the app draws.
///
/// A torrent also draws the copy-magnet button, which is the one thing on the
/// row that is not the row's own activation. It was a bare `InkWell`, so a
/// pointer could copy the magnet and a remote could not: a single column has no
/// neighbour to the right, and a control drawn inside the row's own rectangle is
/// not a directional target, so no arrow could ever land on it. It is now a
/// second stop of this row — [FocusableCard] and the focus ring like the row
/// itself — and the row hands the remote into it on Right, which is the move a
/// viewer already makes to reach the next control along a row and the key the
/// device pass measured as doing nothing here.
///
/// Presentational on purpose: [onActivate] belongs to the screen, so where a
/// source opens - the player, another route, the browser - is decided where the
/// navigation lives.
enum _SourceHealth { checking, ok, dead }

class _SourceCard extends StatefulWidget {
  final StreamSource source;
  final MovieDetail detail;

  /// Set when this torrent will be played through the user's Debrid service
  /// instead of the local P2P engine. Carries the service name for the badge.
  final bool playsViaDebrid;
  final String? debridServiceName;

  /// Starts this source. Called by a tap and by the remote's centre button.
  final VoidCallback onActivate;

  /// Supplied for the first row only, which is where the screen hands focus as
  /// it opens; every other row carries a node of its own.
  final FocusNode? focusNode;

  /// The auto-probe's verdict for this row, null when it was not probed.
  final _SourceHealth? health;

  const _SourceCard({
    super.key,
    this.health,
    required this.source,
    required this.detail,
    required this.onActivate,
    this.playsViaDebrid = false,
    this.debridServiceName,
    this.focusNode,
  });

  @override
  State<_SourceCard> createState() => _SourceCardState();
}

class _SourceCardState extends State<_SourceCard> {
  /// Longest stored rejection reason that still fits the badge row. Anything
  /// longer falls back to plain 'Unavailable', because a chip is not a sentence.
  static const int _rejectionBadgeMaxChars = 24;

  @override
  Widget build(BuildContext context) {
    final s = widget.source;
    final badges = <Widget>[];

    // Quality badge
    if (s.quality != null) {
      Color badgeColor;
      switch (s.quality) {
        case '4K':
          badgeColor = context.tokens.accent;
          break;
        case '1080p':
          badgeColor = context.tokens.info;
          break;
        case '720p':
          badgeColor = context.tokens.textSecondary;
          break;
        default:
          badgeColor = context.tokens.danger;
      }
      badges.add(_badge(s.quality!, badgeColor));
    }

    switch (widget.health) {
      case _SourceHealth.ok:
        badges.insert(0, _badge('● Ready', context.tokens.success));
      case _SourceHealth.dead:
        badges.insert(0, _badge('Not responding', context.tokens.textMuted));
      case _SourceHealth.checking:
        badges.insert(0, _badge('Checking…', context.tokens.textMuted));
      case null:
        break;
    }

    if (s.isHDR) badges.add(_badge('HDR', context.tokens.warning));
    if (widget.playsViaDebrid) {
      badges.add(
        _badge(
          '⚡ ${widget.debridServiceName ?? 'Debrid'}',
          context.tokens.info,
        ),
      );
    }
    // A source the provider has already refused, kept in the list because a
    // refusal can be superseded. Quiet on purpose: this is information, not an
    // error, and it only points the user at the sources above it.
    if (DebridRejectionStore.instance.isRejected(s.infoHash)) {
      final String? reason = DebridRejectionStore.instance.reasonFor(
        s.infoHash,
      );
      final bool shortReason =
          reason != null &&
          reason.isNotEmpty &&
          reason.length <= _rejectionBadgeMaxChars;
      badges.add(
        _badge(shortReason ? reason : 'Unavailable', context.tokens.textMuted),
      );
    }
    if (s.codec != null) badges.add(_badge(s.codec!, context.tokens.textMuted));
    badges.add(
      StreamBitrateBadge(
        source: s,
        runtimeMinutes: int.tryParse(widget.detail.runtime ?? ''),
      ),
    );
    if (s.fileSize != null) {
      badges.add(_badge(s.fileSize!, context.tokens.textMuted));
    }
    if (s.seeders != null) {
      final seederColor = s.seeders! >= 20
          ? context.tokens.success
          : (s.seeders! >= 5 ? context.tokens.warning : context.tokens.danger);
      badges.add(_badge('👤 ${s.seeders} Seeds', seederColor));
    }

    // Audio Language / Dub badge
    final audioBadge = s.getAudioBadge(mediaTitle: widget.detail.name);
    if (audioBadge != null) {
      Color audioBadgeColor;
      if (audioBadge.contains('MULTI')) {
        audioBadgeColor = context.tokens.accent;
      } else if (audioBadge.contains('HINDI') ||
          audioBadge.contains('TELUGU') ||
          audioBadge.contains('TAMIL') ||
          audioBadge.contains('MALAYALAM') ||
          audioBadge.contains('KANNADA') ||
          audioBadge.contains('PUNJABI')) {
        audioBadgeColor = context.tokens.warning;
      } else if (audioBadge.contains('GER')) {
        audioBadgeColor = context.tokens.warning;
      } else if (audioBadge.contains('FRE')) {
        audioBadgeColor = context.tokens.info;
      } else if (audioBadge.contains('CAST')) {
        audioBadgeColor = context.tokens.warning;
      } else if (audioBadge.contains('LAT')) {
        audioBadgeColor = context.tokens.success;
      } else if (audioBadge.contains('SPA')) {
        audioBadgeColor = context.tokens.warning;
      } else if (audioBadge.contains('RUS')) {
        audioBadgeColor = context.tokens.info;
      } else if (audioBadge.contains('JPN')) {
        audioBadgeColor = context.tokens.danger;
      } else if (audioBadge.contains('ITA')) {
        audioBadgeColor = context.tokens.success;
      } else {
        audioBadgeColor = context.tokens.textMuted;
      }
      badges.add(_badge(audioBadge, audioBadgeColor));
    }

    final Widget row = RepaintBoundary(
      // Rebuilds when the remote moves between this row and the action drawn on
      // it, which is not a change [FocusableCard] itself sees: the row keeps
      // focus either way, because `FocusNode.hasFocus` is true for every ancestor
      // of the primary focus - including an ancestor whose own inner control is
      // the one holding it.
      child: FocusableCard(
        focusNode: widget.focusNode,
        onTap: widget.onActivate,
        builder: (context, state) {
          // `highlighted` for the wash and the lit chevron, so a pointer and a
          // D-pad light a row the same way; `focused` for the ring, which is the
          // only thing on the row that says which one the remote is on. The ring
          // is painted over the surface rather than around it, so arriving
          // focus moves nothing.
          final bool lit = state.highlighted;
          // The ring reads a narrower question than `focused` does. That flag is
          // `FocusNode.hasFocus`, which is true for every ancestor of the primary
          // focus, so a row carrying a stop of its own - the copy-magnet button -
          // would stay ringed beside it and the screen would show two indicators
          // for one remote. The row's ring is for the row itself; while the
          // remote is on the button inside, the button's ring is the indicator
          // and this one stands down. The wash stays on `highlighted`, so the row
          // the action belongs to still reads as the active row.
          return AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: lit
                  ? context.tokens.surfaceRaised.withValues(alpha: 0.9)
                  : context.tokens.surface.withValues(alpha: 0.7),
              borderRadius: ZplayRadius.smAll,
              border: Border.all(
                color: lit
                    ? context.tokens.accent.withValues(alpha: 0.3)
                    : context.tokens.textPrimary.withValues(
                        alpha: ZplayOpacity.borderSubtle,
                      ),
              ),
              boxShadow: lit
                  ? [
                      BoxShadow(
                        color: context.tokens.accent.withValues(
                          alpha: ZplayOpacity.borderDefault,
                        ),
                        blurRadius: 16,
                      ),
                    ]
                  : [],
            ),
            child: Row(
              children: [
                // Addon icon
                _AddonSourceIcon(addonName: s.addonName),
                const SizedBox(width: ZplaySpacing.s12),
                // Info
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        // One rule for this label, shared with the player's
                        // top bar, so the row and the badge over the video
                        // cannot name the same stream differently.
                        s.providerLabel,
                        style: ZplayType.label
                            .copyWith(weight: FontWeight.w600)
                            .toStyle(color: context.tokens.textPrimary),
                      ),
                      if (s.title != null && s.title!.isNotEmpty) ...[
                        const SizedBox(height: ZplaySpacing.s4),
                        Text(
                          s.title!,
                          style: ZplayType.bodySmall.toStyle(
                            color: context.tokens.textMuted,
                          ),
                        ),
                      ],
                      if (s.description != null &&
                          s.description!.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          s.description!,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: ZplayType.bodySmall
                              .copyWith(height: 1.3)
                              .toStyle(color: context.tokens.textSecondary),
                        ),
                      ],
                      if (badges.isNotEmpty) ...[
                        const SizedBox(height: ZplaySpacing.s8),
                        Wrap(spacing: 4, runSpacing: 4, children: badges),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: ZplaySpacing.s8),
                if (s.isMagnet && s.magnetUrl != null) ...[
                  _CopyMagnetButton(magnetUrl: s.magnetUrl!),
                  const SizedBox(width: ZplaySpacing.s8),
                ],
                // Play chevron
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: lit
                        ? context.tokens.accent.withValues(alpha: 0.2)
                        : context.tokens.textPrimary.withValues(
                            alpha: ZplayOpacity.borderSubtle,
                          ),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.play_arrow_rounded,
                    color: lit
                        ? context.tokens.accent
                        : context.tokens.textMuted,
                    size: 20,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );

    return row;
  }

  Widget _badge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: ZplayOpacity.overlayHover),
        borderRadius: ZplayRadius.xsAll,
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        text,
        style: ZplayType.caption
            .copyWith(weight: FontWeight.w700, letterSpacing: 0.3)
            .toStyle(color: color),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Addon Source Icon / App Logo
// ─────────────────────────────────────────────────────────────────────────────
class _AddonSourceIcon extends StatelessWidget {
  final String addonName;

  const _AddonSourceIcon({required this.addonName});

  @override
  Widget build(BuildContext context) {
    final nameLower = addonName.trim().toLowerCase();
    final isBuiltIn =
        nameLower == 'zplay' ||
        nameLower == 'zplayhttp' ||
        nameLower.startsWith('builtin');

    if (isBuiltIn) {
      return Container(
        width: 40,
        height: 40,
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          color: context.tokens.textPrimary.withValues(
            alpha: ZplayOpacity.borderFaint,
          ),
          borderRadius: ZplayRadius.smAll,
          border: Border.all(
            color: context.tokens.accent.withValues(alpha: 0.25),
          ),
        ),
        child: const ZplayLogo(size: 30),
      );
    }

    final logoUrl = AddonManager.instance.getAddonLogo(addonName);

    if (logoUrl != null && logoUrl.isNotEmpty) {
      if (logoUrl.startsWith('asset:')) {
        final assetPath = logoUrl.substring('asset:'.length);
        return Container(
          width: 40,
          height: 40,
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: context.tokens.textPrimary.withValues(
              alpha: ZplayOpacity.borderFaint,
            ),
            borderRadius: ZplayRadius.smAll,
            border: Border.all(
              color: context.tokens.textPrimary.withValues(
                alpha: ZplayOpacity.borderStrong,
              ),
            ),
          ),
          child: ClipRRect(
            borderRadius: ZplayRadius.xsAll,
            child: Image.asset(
              assetPath,
              width: 30,
              height: 30,
              fit: BoxFit.contain,
            ),
          ),
        );
      }

      return Container(
        width: 40,
        height: 40,
        padding: const EdgeInsets.all(ZplaySpacing.s4),
        decoration: BoxDecoration(
          color: context.tokens.textPrimary.withValues(
            alpha: ZplayOpacity.borderFaint,
          ),
          borderRadius: ZplayRadius.smAll,
          border: Border.all(
            color: context.tokens.textPrimary.withValues(
              alpha: ZplayOpacity.borderStrong,
            ),
          ),
        ),
        child: ClipRRect(
          borderRadius: ZplayRadius.xsAll,
          child: CachedNetworkImage(
            imageUrl: logoUrl,
            cacheManager: AppImageCache.manager,
            memCacheWidth: 96,
            width: 32,
            height: 32,
            fit: BoxFit.contain,
            placeholder: (context, url) => Container(
              color: context.tokens.textPrimary.withValues(
                alpha: ZplayOpacity.borderFaint,
              ),
              child: Center(
                child: SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: context.tokens.accent,
                  ),
                ),
              ),
            ),
            errorWidget: (context, url, error) => _buildFallbackIcon(),
          ),
        ),
      );
    }

    return _buildFallbackIcon();
  }

  Widget _buildFallbackIcon() {
    final firstLetter = addonName.isNotEmpty ? addonName[0].toUpperCase() : 'A';
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: AppThemeService.currentTokens.accent.withValues(
          alpha: ZplayOpacity.overlayHover,
        ),
        borderRadius: ZplayRadius.smAll,
        border: Border.all(
          color: AppThemeService.currentTokens.accent.withValues(alpha: 0.3),
        ),
      ),
      child: Center(
        child: Text(
          firstLetter,
          style: ZplayType.title
              .copyWith(weight: FontWeight.w700)
              .toStyle(color: AppThemeService.currentTokens.accent),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Copy Magnet Button
// ─────────────────────────────────────────────────────────────────────────────
/// The row's own action, as a real focus target.
///
/// The `InkWell` that was this whole control is pointer-only in effect: it
/// installs a focus node, but nothing could move focus onto it and it drew nothing when focus
/// was on it, so on a television the button did not exist. It is now the house
/// pair - [FocusableCard] for the node and the `ActivateIntent` binding,
/// the focus ring for the one indicator - with the `InkWell` kept inside for
/// its shape and ripple and cooled with [ExcludeFocus], the same way
/// `player_loading_overlay.dart` rings the player's two escape actions.
class _CopyMagnetButton extends StatefulWidget {
  final String magnetUrl;

  const _CopyMagnetButton({required this.magnetUrl});

  @override
  State<_CopyMagnetButton> createState() => _CopyMagnetButtonState();
}

class _CopyMagnetButtonState extends State<_CopyMagnetButton> {
  bool _copied = false;
  bool _hovered = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _copy() {
    Clipboard.setData(ClipboardData(text: widget.magnetUrl));
    HapticFeedback.lightImpact();

    setState(() => _copied = true);
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });

    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.check_circle_rounded,
              color: context.tokens.success,
              size: 18,
            ),
            const SizedBox(width: ZplaySpacing.s8),
            Text(
              'Magnet link copied to clipboard',
              style: ZplayType.label
                  .copyWith(weight: FontWeight.w600)
                  .toStyle(color: context.tokens.textPrimary),
            ),
          ],
        ),
        backgroundColor: context.tokens.surfaceRaised,
        behavior: SnackBarBehavior.floating,
        shape: const RoundedRectangleBorder(borderRadius: ZplayRadius.smAll),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FocusableCard(
      onTap: _copy,
      builder: (context, _) => ExcludeFocus(
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: Tooltip(
            message: _copied ? 'Copied!' : 'Copy Magnet Link',
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: _copy,
                borderRadius: ZplayRadius.mdAll,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: _copied
                        ? context.tokens.success.withValues(alpha: 0.2)
                        : (_hovered
                              ? context.tokens.info.withValues(alpha: 0.18)
                              : context.tokens.textPrimary.withValues(
                                  alpha: ZplayOpacity.borderSubtle,
                                )),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _copied
                          ? context.tokens.success.withValues(alpha: 0.5)
                          : (_hovered
                                ? context.tokens.info.withValues(alpha: 0.4)
                                : context.tokens.textPrimary.withValues(
                                    alpha: ZplayOpacity.borderDefault,
                                  )),
                      width: 1,
                    ),
                  ),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: Icon(
                      _copied ? Icons.check_rounded : Icons.link_rounded,
                      key: ValueKey(_copied),
                      color: _copied
                          ? context.tokens.success
                          : (_hovered
                                ? context.tokens.info
                                : context.tokens.textSecondary),
                      size: 18,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Shimmer Card
// ─────────────────────────────────────────────────────────────────────────────
class _ShimmerCard extends StatefulWidget {
  const _ShimmerCard();

  @override
  State<_ShimmerCard> createState() => _ShimmerCardState();
}

class _ShimmerCardState extends State<_ShimmerCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.tokens.surface.withValues(alpha: 0.5),
            borderRadius: ZplayRadius.smAll,
            border: Border.all(
              color: context.tokens.textPrimary.withValues(
                alpha: ZplayOpacity.borderFaint,
              ),
            ),
          ),
          child: Row(
            children: [
              _shimmerBox(40, 40, 10),
              const SizedBox(width: ZplaySpacing.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _shimmerBox(double.infinity, 12, 4),
                    const SizedBox(height: ZplaySpacing.s8),
                    _shimmerBox(180, 10, 4),
                    const SizedBox(height: ZplaySpacing.s8),
                    Row(
                      children: [
                        _shimmerBox(40, 16, 4),
                        const SizedBox(width: ZplaySpacing.s4),
                        _shimmerBox(50, 16, 4),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: ZplaySpacing.s8),
              _shimmerBox(36, 36, 18),
            ],
          ),
        );
      },
    );
  }

  Widget _shimmerBox(double width, double height, double radius) {
    final shimmerValue = _controller.value;
    final gradientStart = shimmerValue - 0.3;
    final gradientEnd = shimmerValue + 0.3;

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            context.tokens.surfaceRaised.withValues(alpha: 0.5),
            context.tokens.surfaceRaised.withValues(alpha: 0.8),
            context.tokens.surfaceRaised.withValues(alpha: 0.5),
          ],
          stops: [
            (gradientStart).clamp(0.0, 1.0),
            (shimmerValue).clamp(0.0, 1.0),
            (gradientEnd).clamp(0.0, 1.0),
          ],
        ),
      ),
    );
  }
}

class _EmptySourcesStateWidget extends StatefulWidget {
  const _EmptySourcesStateWidget();

  @override
  State<_EmptySourcesStateWidget> createState() =>
      _EmptySourcesStateWidgetState();
}

class _EmptySourcesStateWidgetState extends State<_EmptySourcesStateWidget>
    with SingleTickerProviderStateMixin {
  late AnimationController _animController;
  late Animation<double> _scaleAnim;
  late Animation<double> _fadeAnim;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    );
    _fadeAnim = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _animController,
        curve: const Interval(0.0, 0.4, curve: Curves.easeOut),
      ),
    );
    _scaleAnim = Tween<double>(begin: 0.95, end: 1.0).animate(
      CurvedAnimation(
        parent: _animController,
        curve: const Interval(0.0, 0.4, curve: Curves.easeOutBack),
      ),
    );
    // Run the entrance once. A perpetual pulse kept this whole state ticking.
    _animController.forward();
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Static card content — identical on every platform.
    final cardContent = Container(
      padding: const EdgeInsets.symmetric(
        vertical: ZplaySpacing.s48,
        horizontal: ZplaySpacing.s24,
      ),
      decoration: BoxDecoration(
        color: context.tokens.surfaceRaised.withValues(alpha: 0.94),
        border: Border.all(
          color: context.tokens.textPrimary.withValues(
            alpha: ZplayOpacity.borderDefault,
          ),
        ),
        borderRadius: ZplayRadius.lgAll,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(ZplaySpacing.s16),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: context.tokens.accent.withValues(
                alpha: ZplayOpacity.borderMedium,
              ),
              border: Border.all(
                color: context.tokens.accent.withValues(alpha: 0.3),
              ),
            ),
            child: Icon(
              Icons.radar_rounded,
              color: context.tokens.accent,
              size: 40,
            ),
          ),
          const SizedBox(height: ZplaySpacing.s24),
          Text(
            'No sources found',
            style: ZplayType.title
                .copyWith(weight: FontWeight.w500)
                .toStyle(color: context.tokens.textPrimary),
          ),
          const SizedBox(height: ZplaySpacing.s12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: Text(
              'No streams found. Install more addons from Settings or try another title.',
              textAlign: TextAlign.center,
              style: ZplayType.body
                  .copyWith(height: 1.5)
                  .toStyle(color: context.tokens.textSecondary),
            ),
          ),
          const SizedBox(height: ZplaySpacing.s32),
          FocusableCard(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SettingsPage()),
              );
            },
            builder: (context, state) {
              final isHovering = state.highlighted;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  borderRadius: ZplayRadius.xlAll,
                  gradient: LinearGradient(
                    colors: [context.tokens.accent, context.tokens.success],
                  ),
                  boxShadow: isHovering
                      ? [
                          BoxShadow(
                            color: context.tokens.accent.withValues(alpha: 0.4),
                            blurRadius: 16,
                            offset: const Offset(0, 4),
                          ),
                        ]
                      : [],
                ),
                child: AnimatedScale(
                  scale: isHovering ? 1.05 : 1.0,
                  duration: const Duration(milliseconds: 200),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.extension_rounded,
                        color: context.tokens.textPrimary,
                        size: 18,
                      ),
                      const SizedBox(width: ZplaySpacing.s8),
                      Text(
                        'Install Addons',
                        style: ZplayType.body
                            .copyWith(weight: FontWeight.w600)
                            .toStyle(color: context.tokens.textPrimary),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );

    // The glass card — blur is static, not animated
    final glassCard = Container(
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: ZplayRadius.lgAll,
        boxShadow: [
          BoxShadow(
            color: context.tokens.bg.withValues(alpha: 0.3),
            blurRadius: 30,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: cardContent,
    );

    // Only the initial fade/scale is animated (runs once, then stops)
    return AnimatedBuilder(
      animation: _fadeAnim,
      builder: (context, child) {
        return Opacity(
          opacity: _fadeAnim.value.clamp(0.0, 1.0),
          child: Transform.scale(scale: _scaleAnim.value, child: child),
        );
      },
      child: glassCard,
    );
  }
}
