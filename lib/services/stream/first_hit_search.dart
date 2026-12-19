// Adapted from VyseTV (GPL-3.0, Ayman): lib/data/sources/film_sources/film_sources.dart
//
// The ideas ported here are FilmSession.firstHitAll, bestHitAll, open and
// giveUp: look at every source at once, probe candidates with a concurrency
// cap, take the first that answers (or the best of the first few seconds) and
// keep searching after one is given up.
//
// Rewritten for ZPlay: sources arrive from a live Stream<StreamSource> of all
// installed addons/providers rather than film scrapers; probes use
// StreamHealthChecker, expired Debrid keys and benched providers are gated out
// before probing, provider outcomes are reported to ProviderHealth, a remembered
// LastSource is probed first, and a separate `all` stream feeds the Sources menu.

import 'dart:async';

import '../../models/stream/stream_model.dart';
import '../addon/addon_clip_flag.dart';
import '../debrid/debrid_key_health.dart';
import '../playback/last_source.dart';
import '../scraper/provider_health.dart';
import 'stream_health_checker.dart';
import 'torrent_rank.dart';

/// A source that answered a probe (or a torrent fallback chosen when no direct
/// source passed).
class SearchHit {
  final StreamSource source;
  const SearchHit(this.source);
}

enum _CandidateState { queued, probing, passed, failed, skipped }

class _Candidate {
  final StreamSource source;
  final String identity;
  final String providerId;
  final bool isLastSource;

  _CandidateState state = _CandidateState.queued;

  _Candidate({
    required this.source,
    required this.identity,
    required this.providerId,
    required this.isLastSource,
  });
}

class _PassedEntry {
  final StreamSource source;
  final String identity;
  final String providerId;
  final int order;

  const _PassedEntry({
    required this.source,
    required this.identity,
    required this.providerId,
    required this.order,
  });
}

/// Finds the first working stream from a live result stream, with a
/// "best of the first few seconds" mode.
///
/// The caller feeds every stream an addon/provider reports. Unusable Debrid
/// streams and benched providers are dropped; everything else is offered to
/// the Sources menu through [all]. Direct links are probed (at most
/// [maxConcurrentProbes] at once, [maxCandidatesPerProvider] per provider),
/// torrents are never probed and only serve as the fallback when no direct link
/// passed. A source matching [LastSource] jumps to the front of the queue and
/// bypasses the per-provider cap.
class FirstHitSearch {
  static const Duration defaultBudget = Duration(seconds: 30);
  static const Duration defaultProbeTimeout = Duration(seconds: 8);
  static const Duration defaultGatherWindow = Duration(seconds: 5);
  static const int defaultMaxConcurrentProbes = 6;
  static const int defaultMaxCandidatesPerProvider = 3;
  static const int defaultGatherEnough = 20;

  final Future<bool> Function(StreamSource source) _probe;
  final bool Function()? _isCancelled;
  final bool _startModeQuality;
  final Duration _budget;
  final Duration _probeTimeout;
  final Duration _gatherWindow;
  final int _gatherEnough;
  final int _maxConcurrentProbes;
  final int _maxCandidatesPerProvider;

  FirstHitSearch({
    Future<bool> Function(StreamSource source)? probe,
    bool Function()? isCancelled,
    bool preferQuality = false,
    Duration budget = defaultBudget,
    Duration probeTimeout = defaultProbeTimeout,
    Duration gatherWindow = defaultGatherWindow,
    int gatherEnough = defaultGatherEnough,
    int maxConcurrentProbes = defaultMaxConcurrentProbes,
    int maxCandidatesPerProvider = defaultMaxCandidatesPerProvider,
  })  : _probe = probe ?? _defaultProbe,
        // ignore: prefer_initializing_formals
        _isCancelled = isCancelled,
        _startModeQuality = preferQuality,
        // ignore: prefer_initializing_formals
        _budget = budget,
        // ignore: prefer_initializing_formals
        _probeTimeout = probeTimeout,
        // ignore: prefer_initializing_formals
        _gatherWindow = gatherWindow,
        _gatherEnough = gatherEnough < 1 ? 1 : gatherEnough,
        _maxConcurrentProbes = maxConcurrentProbes < 1 ? 1 : maxConcurrentProbes,
        _maxCandidatesPerProvider =
            maxCandidatesPerProvider < 1 ? 1 : maxCandidatesPerProvider;

  /// Debrid links are never opened to test them: resolving one makes the
  /// debrid service add the torrent to the user's account. A cached one (its key
  /// is already known to be good, see [DebridKeyHealth]) counts as playable; an
  /// uncached one would have to download first, so it is never picked
  /// automatically (it stays in the Sources menu).
  static Future<bool> _defaultProbe(StreamSource s) async {
    if (s.isDebrid) {
      final n = '${s.name ?? ''} ${s.title ?? ''}'.toLowerCase();
      return n.contains('+]') || n.contains('cached') || n.contains('⚡');
    }
    final result = await StreamHealthChecker.probe(s);
    if (result.isNoticeClip) AddonClipFlag.flag(s);
    return result.alive;
  }

  final List<StreamSource> _found = <StreamSource>[];
  final Set<String> _seenIdentities = <String>{};
  final StreamController<List<StreamSource>> _allController =
      StreamController<List<StreamSource>>.broadcast();
  bool _allClosed = false;

  StreamSubscription<StreamSource>? _sub;
  LastSource? _lastSource;

  final Set<String> _gaveUpIdentities = <String>{};
  final Set<String> _gaveUpProviders = <String>{};

  final List<_Candidate> _queue = <_Candidate>[];
  final List<_Candidate> _torrents = <_Candidate>[];
  final List<_Candidate> _directCandidates = <_Candidate>[];
  final Map<String, List<_Candidate>> _directByProvider =
      <String, List<_Candidate>>{};
  final Map<String, int> _probeAcceptedByProvider = <String, int>{};

  final List<_PassedEntry> _passed = <_PassedEntry>[];
  final Set<_Candidate> _inFlight = <_Candidate>{};
  int _nextPassOrder = 0;

  final Set<String> _providerRecorded = <String>{};
  final Set<String> _providerPassed = <String>{};

  bool _started = false;
  bool _disposed = false;
  bool _cancelled = false;
  bool _inputDone = false;

  bool _roundActive = false;
  Completer<SearchHit?>? _roundCompleter;
  bool _roundQuality = false;
  int _roundGeneration = 0;
  DateTime? _roundDeadline;
  Timer? _roundTimer;
  Timer? _gatherTimer;
  Timer? _dispatchTimer;
  bool _gatherElapsed = false;
  List<_PassedEntry> _roundPassed = <_PassedEntry>[];

  /// Everything found (usable, non-benched, deduped) so far, for the Sources
  /// menu. Emits a new unmodifiable list per added source; keeps emitting after
  /// [start] settles; late listeners first receive the current snapshot;
  /// closes when the input result stream ends or [dispose] is called.
  Stream<List<StreamSource>> get all {
    return Stream<List<StreamSource>>.multi((controller) {
      if (_found.isNotEmpty) {
        controller.add(List<StreamSource>.unmodifiable(_found));
      }
      if (_allClosed) {
        controller.close();
        return;
      }
      final sub = _allController.stream.listen(
        controller.add,
        onError: controller.addError,
        onDone: controller.close,
      );
      controller.onCancel = () => sub.cancel();
    });
  }

  /// Subscribes to [results] synchronously (before first await) and searches.
  /// Returns the chosen hit or null (nothing passed within budget / cancelled).
  Future<SearchHit?> start(
    Stream<StreamSource> results, {
    LastSource? lastSource,
  }) {
    if (_disposed || _started) return Future.value(null);
    _started = true;
    _lastSource = lastSource;
    _sub = results.listen(
      _onSource,
      onError: (Object _, StackTrace __) {},
      onDone: _onInputDone,
    );
    return _beginRound(_startModeQuality);
  }

  /// Marks [s] as not working for [next]. [wholeProvider] also gives up every
  /// candidate/torrent of s's provider and ignores future candidates from it.
  void giveUp(StreamSource s, {bool wholeProvider = false}) {
    if (_disposed) return;
    final identity = _identity(s);
    _gaveUpIdentities.add(identity);
    final providerId = _providerId(s);
    if (wholeProvider && providerId.isNotEmpty) {
      _gaveUpProviders.add(providerId);
    }
    for (final c in _queue) {
      if (_candGivenUp(c)) c.state = _CandidateState.skipped;
    }
    for (final c in _directCandidates) {
      if (_candGivenUp(c) && c.state != _CandidateState.passed) {
        c.state = _CandidateState.skipped;
      }
    }
    for (final t in _torrents) {
      if (_candGivenUp(t)) t.state = _CandidateState.skipped;
    }
    if (_roundActive) _maybeFinishRound();
  }

  /// Next hit after a [giveUp]. Effective quality mode = preferQuality ?? start
  /// mode. Uses a fresh budget window. Returns null if nothing remains /
  /// cancelled.
  Future<SearchHit?> next({bool? preferQuality}) {
    if (_disposed || !_started) return Future.value(null);
    if (_cancelled || _isCancelledNow()) {
      _cancelled = true;
      _finishRound(null);
      return Future.value(null);
    }
    final quality = preferQuality ?? _startModeQuality;
    final existing = _bestPassed(quality);
    if (existing != null) return Future.value(SearchHit(existing.source));
    if (_roundActive) _finishRound(null);
    return _beginRound(quality);
  }

  /// Cancels input/timers, completes pending start/next with null, closes all.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _roundGeneration++;
    _roundTimer?.cancel();
    _roundTimer = null;
    _gatherTimer?.cancel();
    _gatherTimer = null;
    _dispatchTimer?.cancel();
    _dispatchTimer = null;
    final sub = _sub;
    _sub = null;
    if (sub != null) unawaited(sub.cancel());
    _closeAll();
    final c = _roundCompleter;
    _roundCompleter = null;
    _roundActive = false;
    if (c != null && !c.isCompleted) c.complete(null);
    _queue.clear();
    _inFlight.clear();
  }

  // ── Input ────────────────────────────────────────────────────────────────

  void _onSource(StreamSource source) {
    if (_disposed) return;
    if (_isCancelledNow()) {
      _cancelled = true;
      if (_roundActive) _finishRound(null);
      return;
    }

    final identity = _identity(source);
    if (!_seenIdentities.add(identity)) return;

    final providerId = _providerId(source);
    if (!DebridKeyHealth.streamUsable(source)) return;
    if (!AddonClipFlag.streamUsable(source)) return;
    if (providerId.isNotEmpty && ProviderHealth.isBenched(providerId)) {
      return;
    }

    // Everything usable is listed for the Sources menu, even when it is not a
    // probe candidate.
    _found.add(source);
    _emitAll();

    if (_isGivenUp(identity, providerId)) return;

    final external = source.externalUrl?.trim() ?? '';
    if (external.isNotEmpty) return;
    final rawUrl = source.url?.trim() ?? '';
    final lowerUrl = rawUrl.toLowerCase();
    if (lowerUrl.startsWith('stremio:')) return;

    final torrent = _isTorrent(source);
    final hasHttp = lowerUrl.startsWith('http');
    if (!torrent && !hasHttp) return;

    final matchesLast = _lastSource?.findIn(<StreamSource>[source]) != null;

    if (torrent) {
      final entry = _Candidate(
        source: source,
        identity: identity,
        providerId: providerId,
        isLastSource: matchesLast,
      );
      if (matchesLast) {
        _torrents.insert(0, entry);
      } else {
        _torrents.add(entry);
      }
      // A torrent counts as alive for provider health even though it is never
      // probed; it is the fallback when no direct link passes.
      _recordProviderPass(providerId);
      return;
    }

    if (!matchesLast) {
      final accepted = _probeAcceptedByProvider[providerId] ?? 0;
      if (accepted >= _maxCandidatesPerProvider) return;
      _probeAcceptedByProvider[providerId] = accepted + 1;
    }

    final candidate = _Candidate(
      source: source,
      identity: identity,
      providerId: providerId,
      isLastSource: matchesLast,
    );
    _directCandidates.add(candidate);
    _directByProvider.putIfAbsent(providerId, () => <_Candidate>[]).add(candidate);
    if (matchesLast) {
      _queue.insert(0, candidate);
    } else {
      _queue.add(candidate);
    }
    if (_roundActive) _scheduleDispatch();
  }

  void _onInputDone() {
    if (_disposed) return;
    _inputDone = true;
    _closeAll();
    if (_isCancelledNow()) {
      _cancelled = true;
      if (_roundActive) _finishRound(null);
      return;
    }
    _recordProviderFailuresSettled();
    if (!_roundActive) return;
    _maybeFinishRound();
    if (_roundActive && _hasPendingProbes()) _scheduleDispatch();
  }

  void _emitAll() {
    if (_allClosed) return;
    _allController.add(List<StreamSource>.unmodifiable(_found));
  }

  void _closeAll() {
    if (_allClosed) return;
    _allClosed = true;
    unawaited(_allController.close());
  }

  // ── Rounds ───────────────────────────────────────────────────────────────

  Future<SearchHit?> _beginRound(bool quality) {
    if (_disposed) return Future.value(null);
    if (_cancelled || _isCancelledNow()) {
      _cancelled = true;
      return Future.value(null);
    }

    final completer = Completer<SearchHit?>();
    _roundCompleter = completer;
    _roundActive = true;
    _roundQuality = quality;
    _gatherElapsed = false;
    _roundPassed = <_PassedEntry>[];
    final generation = ++_roundGeneration;
    _roundDeadline = DateTime.now().add(_budget);

    if (_budget <= Duration.zero) {
      _roundTimer = Timer(Duration.zero, () {
        if (generation == _roundGeneration) _onBudgetExpired(generation);
      });
    } else {
      _roundTimer = Timer(_budget, () {
        if (generation == _roundGeneration) _onBudgetExpired(generation);
      });
    }

    if (quality) {
      if (_gatherWindow <= Duration.zero) {
        _gatherElapsed = true;
      } else {
        _gatherTimer = Timer(_gatherWindow, () {
          if (generation == _roundGeneration) {
            _onGatherWindowElapsed(generation);
          }
        });
      }
    }

    _maybeFinishRound();
    if (_roundActive) _scheduleDispatch();
    return completer.future;
  }

  void _onBudgetExpired(int generation) {
    if (_disposed || !_roundActive || generation != _roundGeneration) return;
    if (_isCancelledNow()) {
      _cancelled = true;
      _finishRound(null);
      return;
    }
    _finishRound(_resolveBestAvailable(_roundQuality));
  }

  void _onGatherWindowElapsed(int generation) {
    if (_disposed || _cancelled || !_roundActive) return;
    if (generation != _roundGeneration) return;
    _gatherElapsed = true;
    final best = _bestOf(_roundPassed);
    if (best != null) _finishRound(SearchHit(best.source));
  }

  void _finishRound(SearchHit? result) {
    if (!_roundActive) return;
    _roundActive = false;
    _roundGeneration++;
    _roundTimer?.cancel();
    _roundTimer = null;
    _gatherTimer?.cancel();
    _gatherTimer = null;
    _dispatchTimer?.cancel();
    _dispatchTimer = null;

    SearchHit? actual = result;
    if (_disposed || _cancelled || _isCancelledNow()) {
      if (!_disposed) _cancelled = true;
      actual = null;
    }
    if (actual != null &&
        _isGivenUp(_identity(actual.source), _providerId(actual.source))) {
      actual = null;
    }
    final completer = _roundCompleter;
    _roundCompleter = null;
    _recordProviderFailuresSettled();
    if (completer != null && !completer.isCompleted) {
      completer.complete(actual);
    }
  }

  void _maybeFinishRound() {
    if (!_roundActive || _disposed || _cancelled) return;
    if (!_inputDone) return;
    if (_hasPendingProbes()) return;
    _finishRound(_resolveBestAvailable(_roundQuality));
  }

  SearchHit? _resolveBestAvailable(bool quality) {
    final passed = _bestPassed(quality);
    if (passed != null) return SearchHit(passed.source);
    final torrent = _firstTorrent();
    return torrent == null ? null : SearchHit(torrent.source);
  }

  _PassedEntry? _bestPassed(bool quality) {
    if (!quality) {
      for (final entry in _passed) {
        if (_isGivenUp(entry.identity, entry.providerId)) continue;
        return entry;
      }
      return null;
    }
    return _bestOf(_passed);
  }

  _PassedEntry? _bestOf(Iterable<_PassedEntry> entries) {
    _PassedEntry? best;
    for (final entry in entries) {
      if (_isGivenUp(entry.identity, entry.providerId)) continue;
      if (best == null ||
          entry.source.qualityRank > best.source.qualityRank) {
        best = entry;
      }
    }
    return best;
  }

  /// The remembered last-working torrent first, then the rest by
  /// [TorrentRank] (junk dropped, healthy and sensibly sized first).
  _Candidate? _firstTorrent() {
    final live = <_Candidate>[
      for (final t in _torrents)
        if (!_candGivenUp(t)) t,
    ];
    for (final t in live) {
      if (t.isLastSource) return t;
    }
    final ranked = TorrentRank.rank(live.map((t) => t.source));
    if (ranked.isEmpty) return null;
    return live.firstWhere((t) => identical(t.source, ranked.first));
  }

  // ── Probing ──────────────────────────────────────────────────────────────

  void _scheduleDispatch() {
    if (_disposed || _cancelled || !_roundActive) return;
    if (_dispatchTimer != null) return;
    _dispatchTimer = Timer(Duration.zero, () {
      _dispatchTimer = null;
      if (_disposed || _cancelled || !_roundActive) return;
      _dispatch();
    });
  }

  void _dispatch() {
    if (_disposed || _cancelled || !_roundActive) return;
    if (_isCancelledNow()) {
      _cancelled = true;
      _finishRound(null);
      return;
    }
    while (_inFlight.length < _maxConcurrentProbes) {
      while (_queue.isNotEmpty && _candGivenUp(_queue.first)) {
        _queue.removeAt(0).state = _CandidateState.skipped;
      }
      if (_queue.isEmpty) break;
      if (_remainingBudget() <= Duration.zero) break;
      final candidate = _queue.removeAt(0);
      candidate.state = _CandidateState.probing;
      _inFlight.add(candidate);
      final remaining = _remainingBudget();
      final limit = remaining < _probeTimeout ? remaining : _probeTimeout;
      unawaited(_runProbe(candidate, limit));
    }
    _maybeFinishRound();
  }

  Future<void> _runProbe(_Candidate candidate, Duration limit) async {
    bool alive = false;
    if (limit > Duration.zero) {
      try {
        alive = await _probe(candidate.source).timeout(limit);
      } catch (_) {
        alive = false;
      }
    }
    if (_disposed) return;
    _inFlight.remove(candidate);
    _onProbeResult(candidate, alive);
  }

  void _onProbeResult(_Candidate candidate, bool alive) {
    if (_disposed || _cancelled) return;
    if (_isCancelledNow()) {
      _cancelled = true;
      _finishRound(null);
      return;
    }
    if (_candGivenUp(candidate)) {
      candidate.state = _CandidateState.skipped;
      _afterProbeChange();
      return;
    }

    if (alive) {
      candidate.state = _CandidateState.passed;
      final entry = _PassedEntry(
        source: candidate.source,
        identity: candidate.identity,
        providerId: candidate.providerId,
        order: _nextPassOrder++,
      );
      _passed.add(entry);
      _recordProviderPass(candidate.providerId);
      if (_roundActive) {
        _roundPassed.add(entry);
        if (!_roundQuality) {
          _finishRound(SearchHit(candidate.source));
          return;
        }
        if (_gatherElapsed) {
          _finishRound(SearchHit(candidate.source));
          return;
        }
        final passedCount = _roundPassed
            .where((e) => !_isGivenUp(e.identity, e.providerId))
            .length;
        if (passedCount >= _gatherEnough) {
          final best = _bestOf(_roundPassed);
          _finishRound(best == null ? null : SearchHit(best.source));
          return;
        }
      }
    } else {
      candidate.state = _CandidateState.failed;
    }
    _afterProbeChange();
  }

  void _afterProbeChange() {
    if (_disposed || _cancelled) return;
    if (_roundActive) {
      _scheduleDispatch();
      _maybeFinishRound();
    } else {
      // The round already resolved (a pass won, or the budget expired); a
      // provider whose remaining probes have all now failed can be recorded.
      _recordProviderFailuresSettled();
    }
  }

  bool _hasPendingProbes() {
    for (final candidate in _inFlight) {
      if (!_candGivenUp(candidate)) return true;
    }
    for (final candidate in _queue) {
      if (!_candGivenUp(candidate)) return true;
    }
    return false;
  }

  Duration _remainingBudget() {
    final deadline = _roundDeadline;
    if (deadline == null) return Duration.zero;
    final remaining = deadline.difference(DateTime.now());
    return remaining.isNegative ? Duration.zero : remaining;
  }

  bool _isCancelledNow() {
    try {
      return _isCancelled?.call() ?? false;
    } catch (_) {
      return false;
    }
  }

  bool _candGivenUp(_Candidate candidate) =>
      _isGivenUp(candidate.identity, candidate.providerId);

  bool _isGivenUp(String identity, String providerId) {
    if (_gaveUpIdentities.contains(identity)) return true;
    if (providerId.isNotEmpty && _gaveUpProviders.contains(providerId)) {
      return true;
    }
    return false;
  }

  // ── Provider health ──────────────────────────────────────────────────────

  void _recordProviderPass(String providerId) {
    if (providerId.isEmpty || _providerRecorded.contains(providerId)) return;
    _providerPassed.add(providerId);
    _providerRecorded.add(providerId);
    ProviderHealth.recordResult(
      providerId,
      foundStreams: true,
      playable: true,
    );
  }

  void _recordProviderFailuresSettled() {
    for (final entry in _directByProvider.entries) {
      final providerId = entry.key;
      if (providerId.isEmpty) continue;
      if (_providerRecorded.contains(providerId)) continue;
      if (_providerPassed.contains(providerId)) continue;
      if (_gaveUpProviders.contains(providerId)) continue;
      var counted = 0;
      var allFailed = true;
      for (final candidate in entry.value) {
        if (_candGivenUp(candidate)) continue;
        counted++;
        if (candidate.state != _CandidateState.failed) {
          allFailed = false;
          break;
        }
      }
      if (counted == 0 || !allFailed) continue;
      _providerRecorded.add(providerId);
      ProviderHealth.recordResult(
        providerId,
        foundStreams: true,
        playable: false,
      );
    }
  }

  // ── Identity ─────────────────────────────────────────────────────────────

  static String _identity(StreamSource source) {
    final hash = source.infoHash?.trim().toLowerCase() ?? '';
    if (hash.isNotEmpty) return 'hash:$hash';
    final url = source.url?.trim() ?? '';
    if (url.isNotEmpty) return 'url:$url';
    final external = source.externalUrl?.trim() ?? '';
    if (external.isNotEmpty) return 'external:$external';
    final name = source.name?.trim() ?? '';
    final title = source.title?.trim() ?? '';
    return 'name:$name|$title';
  }

  static String _providerId(StreamSource source) {
    final providerId = source.providerId?.trim() ?? '';
    if (providerId.isNotEmpty) return providerId;
    return source.addonName.trim();
  }

  static bool _isTorrent(StreamSource source) {
    final hash = source.infoHash?.trim() ?? '';
    if (hash.isNotEmpty) return true;
    final url = source.url?.trim().toLowerCase() ?? '';
    return url.startsWith('magnet:');
  }
}
