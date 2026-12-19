import '../../models/stream/stream_model.dart';

final RegExp _debridTagPattern = RegExp(
  r'\[(rd|tb|ad|pm|dl)(?=[+\]\s-])',
  caseSensitive: false,
);

const List<String> _debridDomains = [
  'real-debrid.com',
  'torbox.app',
  'alldebrid.com',
  'premiumize.me',
  'debrid-link.com',
];

/// Whether [source] plays through a debrid service.
///
/// [debridReady] additionally treats plain magnet links as debrid playable,
/// because the app resolves them in the cloud when a debrid key is configured.
bool isDebridStream(StreamSource source, {bool debridReady = false}) {
  if (source.isDebrid) return true;
  if (debridReady && source.isMagnet) return true;
  final name = source.name ?? '';
  final title = source.title ?? '';
  if (_debridTagPattern.hasMatch(name) || _debridTagPattern.hasMatch(title)) {
    return true;
  }
  final url = (source.url ?? '').toLowerCase();
  final externalUrl = (source.externalUrl ?? '').toLowerCase();
  for (final domain in _debridDomains) {
    if (url.contains(domain) || externalUrl.contains(domain)) return true;
  }
  return false;
}

enum SwapAction { next, stop }

class SwapDecision {
  final SwapAction action;
  final bool wholeProvider;
  final bool preferQuality;
  final bool keepPosition;
  final bool skipDebrid;
  final String? notice;
  final String? stopMessage;

  const SwapDecision.next({
    this.wholeProvider = false,
    this.preferQuality = false,
    this.keepPosition = false,
    this.skipDebrid = false,
    this.notice,
  }) : action = SwapAction.next,
       stopMessage = null;

  const SwapDecision.stop(String message)
    : action = SwapAction.stop,
      wholeProvider = false,
      preferQuality = false,
      keepPosition = false,
      skipDebrid = false,
      notice = null,
      stopMessage = message;

  bool get isStop => action == SwapAction.stop;
  bool get isNext => action == SwapAction.next;
}

class SourceSwapPolicy {
  static const int defaultMaxSwaps = 6;
  static const Duration startTimeout = Duration(seconds: 25);
  static const Duration stallTimeout = Duration(seconds: 15);
  static const String appDebridKey = 'app';
  static const String tryingAnotherNotice = 'Trying another source…';
  static const String stallNotice = 'Source stalled • Trying another source';
  static const String debridExpiredNotice =
      'Your debrid key looks expired - skipping debrid sources';
  static const String noWorkingSourceMessage =
      'No working source found - open the source list?';

  final int maxSwaps;
  final String? Function(StreamSource source) _debridKeyOf;
  final Set<String> _failedDebridKeys = <String>{};
  int _swaps = 0;
  bool _debridExpiredNoticeShown = false;

  SourceSwapPolicy({
    int maxSwaps = defaultMaxSwaps,
    String? Function(StreamSource source)? debridKeyOf,
  }) : maxSwaps = maxSwaps < 1 ? 1 : maxSwaps,
       _debridKeyOf = debridKeyOf ?? _defaultDebridKeyOf;

  int get swaps => _swaps;

  bool get capReached => _swaps >= maxSwaps;

  Set<String> get failedDebridKeys =>
      Set<String>.unmodifiable(_failedDebridKeys);

  SwapDecision onStartTimeout(StreamSource current, {int? currentHeight}) {
    if (capReached) return const SwapDecision.stop(noWorkingSourceMessage);
    _swaps++;
    return SwapDecision.next(
      preferQuality: _prefersQuality(current, currentHeight),
      notice: tryingAnotherNotice,
    );
  }

  SwapDecision onStall(StreamSource current, {int? currentHeight}) {
    if (capReached) return const SwapDecision.stop(noWorkingSourceMessage);
    _swaps++;
    return SwapDecision.next(
      wholeProvider: true,
      preferQuality: _prefersQuality(current, currentHeight),
      keepPosition: true,
      notice: stallNotice,
    );
  }

  SwapDecision onFailure(
    StreamSource current, {
    int? currentHeight,
    bool wholeProvider = false,
    bool keepPosition = false,
    String? notice,
  }) {
    if (capReached) return const SwapDecision.stop(noWorkingSourceMessage);
    _swaps++;
    return SwapDecision.next(
      wholeProvider: wholeProvider,
      preferQuality: _prefersQuality(current, currentHeight),
      keepPosition: keepPosition,
      notice: notice ?? tryingAnotherNotice,
    );
  }

  SwapDecision onDebridAuthFailure(
    StreamSource current, {
    String? debridKey,
    int? currentHeight,
  }) {
    final key = debridKey ?? _debridKeyOf(current) ?? appDebridKey;
    _failedDebridKeys.add(key);
    final notice = _debridExpiredNoticeShown ? null : debridExpiredNotice;
    if (capReached) return const SwapDecision.stop(noWorkingSourceMessage);
    _swaps++;
    _debridExpiredNoticeShown = true;
    return SwapDecision.next(
      preferQuality: _prefersQuality(current, currentHeight),
      skipDebrid: true,
      notice: notice,
    );
  }

  bool skips(StreamSource source) {
    if (_failedDebridKeys.isEmpty) return false;
    final key = _debridKeyOf(source);
    return key != null && _failedDebridKeys.contains(key);
  }

  static bool _prefersQuality(StreamSource current, int? currentHeight) =>
      (currentHeight != null && currentHeight > 0) ||
      current.qualityRank > 0;
}

String? _defaultDebridKeyOf(StreamSource source) {
  if (!isDebridStream(source, debridReady: true)) return null;
  if (source.isDebrid) {
    final providerId = source.providerId?.trim().toLowerCase() ?? '';
    if (providerId.isNotEmpty) return providerId;
    final addonName = source.addonName.trim().toLowerCase();
    if (addonName.isNotEmpty) return addonName;
    return SourceSwapPolicy.appDebridKey;
  }
  return SourceSwapPolicy.appDebridKey;
}
