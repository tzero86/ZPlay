import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../../models/movie/movie.dart';
import '../../models/movie/movie_detail.dart';
import '../../models/my_list/my_list_item.dart';
import '../../pages/details/details_page.dart';
import '../../pages/home/home_chrome_metrics.dart';
import '../../pages/player/watch_screen.dart';
import '../../services/hero/hero_art_quality.dart';
import '../../services/hero/hero_media_resolver.dart';
import '../../services/home/home_page_settings.dart';
import '../../services/layout/form_factor.dart';
import '../../services/layout/surface_budget.dart';
import '../../services/metadata/art_quality.dart';
import '../../services/metadata/metadata_service.dart';
import '../../services/metadata/metahub_art.dart';
import '../../services/metadata/trailer_resolver.dart';
import '../../services/playback/quick_play_settings.dart';
import '../../services/my_list/my_list_service.dart';
import '../../services/storage/app_image_cache.dart';
import '../../services/theme/app_theme_service.dart';
import '../../services/theme/design_tokens.dart';
import '../../shell/app_shell_scope.dart';
import '../../utils/navigation/route_transitions.dart';
import '../common/baked_gradient.dart';
import '../common/focusable_card.dart';
import '../common/hero_meta_line.dart';
import '../common/pill_button.dart';
import '../common/trailer_modal.dart';
import '../common/trailer_mute_button.dart';
import '../movie/movie_card.dart';
import '../movie/trailer_preview.dart';
import 'hero_stage.dart';

/// The hero's wide artwork as the ordered candidate list the slide works
/// through, or an empty list when there is no usable image at all.
///
/// The order is the hero's preference: `MovieDetail.background` (the hero
/// already fetches the detail, so the art costs nothing extra), then
/// `Movie.backdrop` (the catalog sometimes carries it and [HeroMediaResolver]
/// fills it from TMDb when it does not), then [MetahubArt.backdropUrl] - the
/// keyless metahub still. The metahub source is gated on
/// [MetahubArt.isUsableId]: anything that is not `tt` plus digits 404s there.
///
/// Blank URLs and duplicates are dropped.
///
/// **There is no poster tail.** A 2:3 poster cropped into a ~4:1 band is
/// upscaled several times over and is precisely the pixelated hero that was
/// reported; every candidate here must also pass [HeroArtQuality] before it is
/// painted, and a slide whose candidates all fail is dropped from the carousel
/// rather than shown soft.
///
/// Top-level, and the only place the order is spelled, because the slide
/// paints these candidates and the carousel reports the same list upward for
/// the blurred band behind the rails - the two must not disagree.
List<String> heroWideArtworkCandidates(String? a, String? b, String imdbId) {
  final candidates = <String>[];

  // Every candidate is asked for at the largest size the CDN offers.
  //
  // The band is the width of the window - 1920 physical px on a desktop -
  // and the catalog hands out whatever size the upstream addon chose:
  // commonly metahub's `background/medium` (1920 x 1080, which is right) and
  // TMDb's `w500` or `w780` for a *poster*, which is not. A backdrop drawn
  // from a poster-sized still is stretched across the whole band and comes
  // out soft - the reported "the image is super low quality, it looks super
  // blurry".
  //
  // A URL the CDN does not own is left alone, because guessing at another
  // host's sizing is how a working image turns into a 404 - which is why the
  // size actually delivered is checked by [HeroArtQuality] before painting.
  void add(String? url) {
    final trimmed = url?.trim();
    if (trimmed == null || trimmed.isEmpty) return;
    final upgraded =
        ArtQuality.upgrade(trimmed, kind: ArtKind.heroBackdrop) ?? trimmed;
    if (!candidates.contains(upgraded)) candidates.add(upgraded);
  }

  add(a);
  add(b);
  if (MetahubArt.isUsableId(imdbId)) add(MetahubArt.backdropUrl(imdbId));
  return candidates;
}

/// The hero band's wide artwork: the first of [candidates] that actually
/// loads, and nothing at all once they are exhausted.
///
/// A non-empty URL is not proof of an image: catalogs carry dead `background`
/// URLs, and the slide used to take the first non-empty candidate and render
/// `SizedBox.shrink()` when it failed to *load* - a dead `Movie.backdrop`
/// blanked the band and the metahub fallback never got a turn. The chain
/// therefore advances on load error, not on absence.
///
/// [onActiveUrlChanged] reports whichever candidate is actually painted (null
/// at the terminal state), so the carousel's backdrop report cannot disagree
/// with the slide - the two share [heroWideArtworkCandidates] as their single
/// source of truth and this callback as their single source of "which one
/// loaded".
///
/// No candidate paints until its real pixel size has been read and passed
/// [HeroArtQuality] - a soft still is skipped exactly like a dead one. When the
/// chain runs out and something was rejected for size, [onRejected] fires so
/// the carousel can drop the slide. Every candidate that does paint is
/// full-bleed `cover`, top-anchored.
///
/// Public so the fallback chain can be regression-tested; the hero slide is the
/// only production caller. [cacheManager] defaults to the shared
/// [AppImageCache.manager] and exists so tests can script load failures -
/// production always leaves it alone.
class HeroArtwork extends StatefulWidget {
  final List<String> candidates;
  final ValueChanged<String?>? onActiveUrlChanged;
  final BaseCacheManager cacheManager;

  /// Decode width for the band's artwork, in physical pixels.
  ///
  /// The band draws 960 logical dp on the television — 1920 physical pixels at
  /// DPR 2 — so that, not 1280, is the width the decode has to cover. At 1280
  /// the panel upscaled 1.5x, which is exactly what a soft hero looks like; the
  /// figure used to be justified by the *sources* ("1280 matches TMDb w1280 and
  /// metahub large"), which had it backwards: the decode is bounded by what is
  /// drawn, and the source is chosen to feed it (TMDb requests `original` for
  /// this reason — see `HeroMediaResolver`).
  ///
  /// One number for the whole candidate chain, the poster tail included: every
  /// candidate is drawn at the band's own width now, so the tail's decode is
  /// bounded by the same measurement rather than by the size it used to be
  /// letterboxed down to.
  ///
  /// 1920 x ~600 of a 16:9 band is a ~4.6 MB frame, one slide at a time, which
  /// is the ceiling this screen already accepts for a full-bleed backdrop. The
  /// blurred band keeps its own tiny decode of the same URL through the same
  /// manager, so the disk download is still shared — see [AppImageCache].
  static const heroCacheWidth = 1920;

  /// The decode width for the window [context] is drawn into: the band's own
  /// physical width, between 1280 and 3840 px.
  ///
  /// [heroCacheWidth] was a fixed 1920, which is right for the 960 dp
  /// television canvas and soft everywhere larger: a maximized window on a 4K
  /// monitor at 2x is 5120 px wide, and a 1920 px decode was stretched 2.7x -
  /// the "blurry slider". The source can carry it (metahub's `large` still is
  /// 3840 px, TMDb is asked for `original`), so the decode follows the window.
  /// Capped at 3840: past that the sources have nothing more to give.
  static int cacheWidthFor(BuildContext context) {
    final width =
        MediaQuery.sizeOf(context).width *
        MediaQuery.devicePixelRatioOf(context);
    return width.round().clamp(1280, 3840);
  }

  /// Called once when the chain is exhausted and at least one candidate was
  /// rejected for being too small - the slide has art, just none sharp enough
  /// for the band, so the carousel drops it rather than show it soft.
  final VoidCallback? onRejected;

  /// Called once when the chain is exhausted and nothing was measured too
  /// small: every candidate failed to load, or hung past its time budget. The
  /// slide has no usable art at all, so the carousel drops it (or, if it is the
  /// only slide, shows a fallback instead of a black band).
  final VoidCallback? onUnavailable;

  /// Reads a candidate's real pixel size before it may paint. Defaults to
  /// [HeroArtQuality.probe] over [cacheManager]; tests script it.
  final HeroArtProbe probe;

  HeroArtwork({
    super.key,
    required this.candidates,
    this.onActiveUrlChanged,
    this.onRejected,
    this.onUnavailable,
    BaseCacheManager? cacheManager,
    HeroArtProbe? probe,
  }) : cacheManager = cacheManager ?? AppImageCache.manager,
       probe =
           probe ??
           ((url) => HeroArtQuality.probe(
             url,
             cacheManager: cacheManager ?? AppImageCache.manager,
           ));

  @override
  State<HeroArtwork> createState() => _HeroArtworkState();
}

class _HeroArtworkState extends State<HeroArtwork> {
  /// Candidates that failed to load or failed the resolution gate in this
  /// slide's lifetime. Kept so a rebuild does not re-request a URL the chain
  /// has given up on: the band rebuilds several times a minute while the hero
  /// rotates.
  final Set<String> _failed = {};

  /// Candidates whose real size has been read and passed [HeroArtQuality].
  final Set<String> _sharp = {};

  /// Candidates with a size probe in flight, so a rebuild does not start a
  /// second one.
  final Set<String> _probing = {};

  /// Candidates that loaded but measured below [HeroArtQuality]'s bar.
  final Set<String> _tooSmall = {};
  bool _rejectionReported = false;
  bool _unavailableReported = false;

  /// Time budgets of the probes in flight, cancelled on dispose.
  final Set<Timer> _timers = {};

  /// Candidates whose full-size probe timed out while their mid-size twin was
  /// already on screen: the band keeps the twin rather than going blank.
  final Set<String> _stalled = {};

  @override
  void dispose() {
    for (final t in _timers.toList()) {
      t.cancel();
    }
    _timers.clear();
    super.dispose();
  }

  /// The last value reported through [HeroArtwork.onActiveUrlChanged], so the
  /// callback is a change report rather than one call per rebuild.
  String? _lastReported;
  bool _hasReported = false;

  /// The candidate under consideration: the first that has not failed, or null
  /// when every one has - the terminal state, which renders nothing and tells
  /// the carousel this slide has no art worth showing.
  String? get _active {
    String? first;
    for (final url in widget.candidates) {
      if (_failed.contains(url)) continue;
      first ??= url;
      // The carousel measured this title's art before admitting it: start on
      // the candidate that passed instead of waiting out a hung one ahead of
      // it in the list.
      final preview = ArtQuality.heroPreview(url);
      if (HeroArtQuality.known(url) == true ||
          (preview != null && HeroArtQuality.known(preview) == true)) {
        return url;
      }
    }
    return first;
  }

  @override
  void initState() {
    super.initState();
    _report();
  }

  @override
  void didUpdateWidget(covariant HeroArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A new candidate list is a new question - a detail landing can add
    // `MovieDetail.background` - so the chain is retried from the top. Lists
    // compare by content: the fresh list identity every build hands in must
    // not re-request URLs that already failed. A load failure may have been
    // transient and is retried; a still measured too small stays failed.
    if (!listEquals(oldWidget.candidates, widget.candidates)) {
      _failed.removeWhere((url) => !_tooSmall.contains(url));
      _report();
    }
  }

  /// A candidate failed to load or was too small: drop it and give the next
  /// one its turn.
  ///
  /// Deferred one frame because a load error surfaces while the image is
  /// building, and `setState` is not legal there.
  void _onLoadFailed(String url) {
    if (!mounted || !_failed.add(url)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {});
      _report();
    });
  }

  /// A probe answered no. Probes resolve asynchronously, never mid-build, so
  /// this can `setState` directly - deferring to a post-frame callback here
  /// would wait on a frame nothing has scheduled, and the chain would stall.
  void _failProbed(String url) {
    if (!_failed.add(url)) return;
    setState(() {});
    _report();
  }

  /// Mid-size stand-ins ([ArtQuality.heroPreview]) measured sharp, and the
  /// ones whose probe is still in flight. A stand-in never fails the chain:
  /// it only lets the band paint before the full-size still has downloaded.
  final Set<String> _previewSharp = {};
  final Set<String> _previewProbing = {};

  void _probePreview(String url) {
    if (_previewSharp.contains(url) || !_previewProbing.add(url)) return;
    HeroArtQuality.bounded(
      url,
      () => widget.probe(url),
      HeroArtQuality.previewTimeout,
      _timers,
    ).then(
      (size) {
        if (!mounted || !HeroArtQuality.isSharp(size)) return;
        setState(() => _previewSharp.add(url));
      },
      onError: (Object _) {},
    );
  }

  Widget _paint(String url, {Widget? placeholder}) => CachedNetworkImage(
    imageUrl: url,
    cacheManager: widget.cacheManager,
    memCacheWidth: HeroArtwork.cacheWidthFor(context),
    fit: BoxFit.cover,
    alignment: Alignment.topCenter,
    filterQuality: FilterQuality.medium,
    fadeInDuration: const Duration(milliseconds: 300),
    // Nothing behind the scrim but the page background, so a failed decode
    // leaves a clean band rather than a grey rectangle.
    placeholder: (_, __) => placeholder ?? const SizedBox.shrink(),
    errorWidget: (_, __, ___) {
      _onLoadFailed(url);
      return placeholder ?? const SizedBox.shrink();
    },
  );

  /// Reads [url]'s real size and either clears it to paint or fails it.
  void _probe(String url) {
    if (!_probing.add(url)) return;
    HeroArtQuality.bounded(
          url,
          () => widget.probe(url),
          HeroArtQuality.fullTimeout,
          _timers,
        )
        .then(
          (size) {
            _probing.remove(url);
            if (!mounted) return;
            if (size == null) {
              // Timed out or failed. A mid-size twin that is already painting
              // stays on screen; otherwise the chain moves on.
              final preview = ArtQuality.heroPreview(url);
              if (preview != null && _previewSharp.contains(preview)) {
                setState(() => _stalled.add(url));
                return;
              }
            }
            if (HeroArtQuality.isSharp(size)) {
              setState(() => _sharp.add(url));
              _report();
            } else {
              if (size != null) _tooSmall.add(url);
              _failProbed(url);
            }
          },
          onError: (Object _) {
            _probing.remove(url);
            if (mounted) _failProbed(url);
          },
        );
  }

  /// Publishes what the band shows upward when it changed: a verified URL, or
  /// null once every candidate is exhausted. Nothing is reported while the
  /// active candidate is still being measured - an unverified URL must not
  /// reach the blurred band behind the rails either. Deferred because it is
  /// also called from `initState`/`didUpdateWidget`, where the listener may be
  /// the page's own `setState`.
  void _report() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final active = _active;
      if (active == null && _tooSmall.isNotEmpty && !_rejectionReported) {
        _rejectionReported = true;
        widget.onRejected?.call();
      } else if (active == null &&
          _tooSmall.isEmpty &&
          widget.candidates.isNotEmpty &&
          !_unavailableReported) {
        _unavailableReported = true;
        widget.onUnavailable?.call();
      }
      if (active != null && !_sharp.contains(active)) return;
      if (_hasReported && active == _lastReported) return;
      _hasReported = true;
      _lastReported = active;
      widget.onActiveUrlChanged?.call(active);
    });
  }

  @override
  Widget build(BuildContext context) {
    final active = _active;
    if (active == null) {
      // Every candidate failed: nothing behind the scrim but the page
      // background, so the band stays clean rather than a grey rectangle.
      return const SizedBox.shrink();
    }
    // A full-size still is 1.5-2.6 MB and queues behind every rail poster, so
    // its sharp mid-size twin (a fifth of the bytes) paints while it loads.
    final preview = ArtQuality.heroPreview(active);
    final stand = preview != null && _previewSharp.contains(preview)
        ? _paint(preview)
        : null;
    if (!_sharp.contains(active)) {
      // Not measured yet. Nothing unmeasured paints - a soft still flashing in
      // and being replaced is the defect this gate exists to stop - but a
      // stand-in that itself passed the gate may.
      if (_stalled.contains(active) && stand != null) return stand;
      _probe(active);
      if (preview != null) _probePreview(preview);
      return stand ?? const SizedBox.shrink();
    }
    // Top-anchored, so a 16:9 still cropped to the band keeps faces (upper
    // third) rather than cutting them.
    return _paint(active, placeholder: stand);
  }
}

/// What [_HeroBannerState._qualifies] learned about a slide's art.
enum _ArtVerdict { sharp, tooSmall, unreachable }

class HeroBanner extends StatefulWidget {
  final List<Movie> movies;

  /// Reports the band height the carousel actually took.
  ///
  /// The page needs this because the hero and the first rail below it are one
  /// vertical budget, and the two used to compute it separately: the hero
  /// reserved "a peek at a rail" while the rail sized itself from width alone,
  /// so the card ended up taller than the space the hero had agreed to leave.
  /// One number, produced once by whoever owns the layout, ends the argument.
  final ValueChanged<double>? onHeightChanged;

  /// Reports the wide artwork URL of the slide currently on screen.
  ///
  /// The page paints it behind the rails once the hero has scrolled away (see
  /// `_HeroBackdropBand`), and it has to be the *current* slide's art or the
  /// band quietly disagrees with the title that was just on screen. The
  /// carousel is the only thing that knows which slide that is and when it
  /// changes - the page cannot ask the stage, and re-deriving it from
  /// `widget.movies` would miss both the enrichment and the detail fetch.
  final ValueChanged<String?>? onBackdropChanged;

  /// Draw the band at the height its content needs rather than a fraction of the
  /// canvas. Set on a television, where a 540 dp screen cannot afford a hero that
  /// is 43% of it and a usable row of posters at the same time.
  final bool compact;

  /// VyseTV's framed hero: the artwork sits in a soft rounded frame with the
  /// page showing around it. Spotlight grows the band to the whole window, the
  /// frame opens until the artwork fills the window, and the text block glides
  /// to the centre. Layout only - the page owns when it is on. Ignored on a
  /// phone and a television, which keep their own heroes (see
  /// [HeroSlide.spotlight]).
  final bool spotlight;

  /// Lets a title with no artwork at all into the carousel. Off in the app,
  /// where such a title is never shown; on in widget tests whose fixtures
  /// carry no art so that no image request leaves the test.
  @visibleForTesting
  static bool debugAdmitArtless = false;

  /// Replaces the image precache in tests, which have no image host.
  @visibleForTesting
  final Future<void> Function(String url, int width)? precacheOverride;

  const HeroBanner({
    super.key,
    required this.movies,
    this.onHeightChanged,
    this.onBackdropChanged,
    this.compact = false,
    this.spotlight = false,
    this.precacheOverride,
  });

  /// Moves the hero mounted under [key] [delta] slides, clamped at the ends
  /// like the swipe. For the page's spotlight keys. False when it could not
  /// move (an end slide, or no hero), so the key can fall through.
  static bool step(GlobalKey key, int delta) {
    final state = key.currentState;
    if (state is! _HeroBannerState) return false;
    final target = state._index + delta;
    if (target < 0 || target >= state._totalSlideCount) return false;
    state._select(target);
    return true;
  }

  /// Puts focus on the staged slide's Play of the hero under [key].
  static void focusPlay(GlobalKey key) {
    final state = key.currentState;
    if (state is! _HeroBannerState) return;
    if (state._playFocus.context != null) state._playFocus.requestFocus();
  }

  /// The frame's distance from the edges of the hero band.
  ///
  /// The page's top chrome/inset is already reserved by HomePage's ListView
  /// padding before the hero band, so the frame's own top inset inside the band
  /// is 14 (6 on a phone) - the picture sits top chrome + 14 from the window
  /// top. The left clears the overlaid rail by rail inset + 10; a television
  /// has a rail inset of 0 because the shell reserves the rail column for TV.
  // VyseTV (GPL-3.0, Ayman): HeroCarousel.frame, adapted to ZPlay's shell.
  static EdgeInsets frame(BuildContext context) {
    final phone = FormFactorService.of(context) == FormFactor.compact;
    return EdgeInsets.fromLTRB(
      phone ? 12 : AppShellScope.railInsetOf(context) + 10,
      phone ? 6 : 14,
      phone ? 12 : 22,
      phone ? 16 : 20,
    );
  }

  /// The frame's corner radius: 30 on a phone, 24 on a television, otherwise
  /// the sheet step. Zero while the spotlight fill is open (see
  /// [_HeroBannerState.build]).
  // VyseTV (GPL-3.0, Ayman): HeroCarousel.corner.
  static double corner(BuildContext context) =>
      switch (FormFactorService.of(context)) {
        FormFactor.compact => 30,
        FormFactor.television => 24,
        _ => ZplayLookRadius.sheet,
      };

  @override
  State<HeroBanner> createState() => _HeroBannerState();
}

class _HeroBannerState extends State<HeroBanner> {
  final Map<String, MovieDetail?> _detailsCache = {};

  /// The id of the slide the pointer is over, or null. A notifier rather than
  /// a build argument because the slide fading out keeps the widget it was
  /// built with: read from here, it stops being "hovered" the moment it stops
  /// being current, so only the incoming slide can start a trailer.
  final ValueNotifier<String?> _hoveredSlideId = ValueNotifier(null);

  /// The slide on stage, as a ticket the slide's builder compares against the
  /// one it was built with. The outgoing slide keeps its old ticket for the
  /// length of the fade, so it reads as not staged: it takes no focus and no
  /// pointer, and hands the Play node to the incoming slide. A ticket rather
  /// than the bare id so a slide re-selected mid-fade (A, B, A) does not leave
  /// two copies of it both staged.
  final ValueNotifier<({String id, int serial})?> _stagedId = ValueNotifier(
    null,
  );
  int _stageSerial = 0;

  /// The staged slide's Play. One node handed from slide to slide, so focus on
  /// Play moves with it across a fade or a cut instead of unmounting with the
  /// outgoing slide.
  final FocusNode _playFocus = FocusNode(debugLabel: 'hero-play');

  /// Bumped to cut the stage over with no fade: a slide dropped for soft art
  /// while it is on screen must not linger through a cross-fade.
  int _stageEpoch = 0;

  /// The artwork URL each slide is actually painting (null = every candidate
  /// failed), keyed by movie id. Written by the slides themselves through
  /// `_onArtworkChanged`; read by [_currentBackdrop].
  final Map<String, String?> _artworkByMovie = {};

  /// The slides: only titles whose wide art has already loaded and measured
  /// sharp ([_admitted]), in catalog order, at most [_maxSlides].
  ///
  /// A title is never put on screen first and checked later - that is what
  /// showed a band of imageless slides while their art was still downloading
  /// (or never would). Until the first title qualifies the band is empty at its
  /// full height; a title whose art does not answer within
  /// [HeroArtQuality.admitTimeout] simply never joins the rotation. Only when
  /// every title has answered and none qualified does one slide come up with
  /// the poster-on-surface fallback, so an offline Home still has a hero.
  List<Movie> _slides = const [];

  /// Every resolved title, before the admission gate filters it into
  /// [_slides].
  List<Movie> _resolved = const [];

  /// Titles whose art loaded and passed [HeroArtQuality] in time.
  final Set<String> _admitted = {};

  /// Titles whose only artwork is too small for the band ([HeroArtQuality]).
  final Set<String> _rejected = {};

  /// Whether a qualification pass has answered for every title, so an empty
  /// [_admitted] means "nothing qualified" rather than "still checking".
  bool _qualifyDone = false;

  /// Bumped whenever a qualification pass starts, so a pass for an old list
  /// stops admitting titles into a new one.
  int _qualifyGeneration = 0;

  /// The most slides the carousel shows. The page hands over a few more than
  /// this so titles dropped for missing or soft art can be replaced.
  static const int _maxSlides = 6;

  /// Titles measured at once. Each probe is the mid-size still (a few hundred
  /// KB), so three in flight fills the carousel fast without starving the
  /// rails' posters on a television.
  static const int _qualifyConcurrency = 3;

  void _setSlides(List<Movie> all) {
    _resolved = all;
    final admitted = all
        .where((m) => _admitted.contains(m.id) && !_rejected.contains(m.id))
        .take(_maxSlides)
        .toList();
    if (admitted.isNotEmpty || !_qualifyDone) {
      _slides = admitted;
      return;
    }
    // Every title answered and none had art in time: one slide with the
    // poster fallback rather than no hero at all. A title measured too small
    // is still never shown.
    _slides = all.where((m) => !_rejected.contains(m.id)).take(1).toList();
    _artFailed.addAll(_slides.map((m) => m.id));
  }

  /// Rebuilds [_slides] from [_resolved], keeping the slide on screen when it
  /// is still in the list; when it is not, the carousel cuts to whatever took
  /// its place.
  void _refreshSlides() {
    if (!mounted) return;
    final currentId = _index < _slides.length ? _slides[_index].id : null;
    final before = _slides.map((m) => m.id).toList();
    _keepFocusAcrossChange();
    setState(() {
      _setSlides(_resolved);
      final kept = currentId == null
          ? -1
          : _slides.indexWhere((m) => m.id == currentId);
      _index = kept >= 0
          ? kept
          : (_slides.isEmpty ? 0 : _index.clamp(0, _slides.length - 1));
      if (kept < 0) _stageEpoch++;
    });
    _syncHover();
    _syncStage();
    if (listEquals(before, _slides.map((m) => m.id).toList())) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_index < _slides.length) _fetchDetail(_slides[_index]);
      _reportBackdrop();
      // Only when the rotation is not already running: restarting it on every
      // admission would keep resetting the countdown while slides trickle in.
      if (!(_timer?.isActive ?? false)) _startTimer();
      _warmNext();
    });
  }

  /// Drops [movieId] from the carousel: its artwork exists but none of it is
  /// sharp enough for the band.
  void _reject(String movieId) {
    if (!mounted || !_rejected.add(movieId)) return;
    _admitted.remove(movieId);
    _refreshSlides();
  }

  /// Measures titles' wide artwork and admits each one to the carousel the
  /// moment its art has loaded sharp, [_qualifyConcurrency] at a time, until
  /// the carousel is full.
  Future<void> _qualify(List<Movie> movies) async {
    final generation = ++_qualifyGeneration;
    final queue = movies
        .where((m) => !_admitted.contains(m.id) && !_rejected.contains(m.id))
        .toList();
    var next = 0;
    bool stale() => !mounted || generation != _qualifyGeneration;
    int admittedHere() =>
        movies.where((m) => _admitted.contains(m.id)).length;

    Future<void> worker() async {
      while (next < queue.length) {
        if (stale() || admittedHere() >= _maxSlides) return;
        final movie = queue[next++];
        final verdict = await _qualifies(movie);
        if (stale()) return;
        switch (verdict) {
          case _ArtVerdict.sharp:
            _unreachable.remove(movie.id);
            // A title that was on screen as the poster fallback gave up on its
            // art for good; remount the stage so it paints the art that has
            // now loaded instead of staying on the fallback.
            if (_artFailed.remove(movie.id)) _stageEpoch++;
            if (_admitted.add(movie.id)) _refreshSlides();
          case _ArtVerdict.tooSmall:
            _rejected.add(movie.id);
          case _ArtVerdict.unreachable:
            _unreachable.add(movie.id);
        }
      }
    }

    await Future.wait(List.generate(_qualifyConcurrency, (_) => worker()));
    if (stale()) return;
    _qualifyDone = true;
    _refreshSlides();
    if (_unreachable.isNotEmpty) {
      _retryTimer ??= Timer(_retryDelay, _retryUnreachable);
    }
  }

  /// Titles whose art could not be fetched in time: kept out of the rotation
  /// and re-qualified after [_retryDelay].
  final Set<String> _unreachable = {};

  /// Slides on screen with no usable art and no other slide to hand over to:
  /// they show the poster-on-surface fallback instead of a black band.
  final Set<String> _artFailed = {};
  final Set<Timer> _timers = {};
  Timer? _retryTimer;

  /// First retry after a minute, then doubling up to 8 minutes: a dead host
  /// is not worth re-measuring every minute for the whole session.
  Duration get _retryDelay =>
      Duration(seconds: 60 << math.min(_retryRounds, 3));
  int _retryRounds = 0;

  /// A slide on screen whose art failed or hung after it was admitted: out of
  /// the rotation (or, as the only slide, onto the fallback), retried later.
  void _dropUnreachable(String movieId) {
    if (!mounted || _rejected.contains(movieId)) return;
    _admitted.remove(movieId);
    _unreachable.add(movieId);
    _refreshSlides();
    _retryTimer ??= Timer(_retryDelay, _retryUnreachable);
  }

  void _retryUnreachable() {
    _retryTimer = null;
    if (!mounted || _unreachable.isEmpty) return;
    _retryRounds++;
    _unreachable.clear();
    unawaited(_qualify(_resolved));
  }

  /// Whether [movie]'s art loads sharp within [HeroArtQuality.admitTimeout].
  ///
  /// Every candidate is tried at once and the first sharp one wins, so one
  /// hung host cannot eat the title's whole budget. Each candidate measures
  /// its mid-size twin first - it is what the slide paints first, at a fifth
  /// of the bytes - and only falls back to the full still when there is no
  /// twin or the twin is not sharp.
  Future<_ArtVerdict> _qualifies(Movie movie) {
    final candidates = heroWideArtworkCandidates(
      _detailsCache[movie.id]?.background,
      movie.backdrop,
      movie.id,
    );
    if (candidates.isEmpty) {
      return Future.value(
        HeroBanner.debugAdmitArtless
            ? _ArtVerdict.sharp
            : _ArtVerdict.unreachable,
      );
    }

    const limit = HeroArtQuality.admitTimeout;
    final done = Completer<_ArtVerdict>();
    var pending = candidates.length;
    var tooSmall = false;
    late final Timer timer;

    void settle(_ArtVerdict verdict) {
      if (done.isCompleted) return;
      timer.cancel();
      _timers.remove(timer);
      done.complete(verdict);
    }

    timer = Timer(limit, () {
      _timers.remove(timer);
      settle(tooSmall ? _ArtVerdict.tooSmall : _ArtVerdict.unreachable);
    });
    _timers.add(timer);

    Future<Size?> measure(String url) =>
        HeroArtQuality.bounded(url, () => HeroArtQuality.probe(url), limit, _timers);

    for (final url in candidates) {
      () async {
        final preview = ArtQuality.heroPreview(url);
        Size? size;
        if (preview != null) {
          size = await measure(preview);
          if (!HeroArtQuality.isSharp(size) && !done.isCompleted) {
            size = await measure(url);
          }
        } else {
          size = await measure(url);
        }
        if (HeroArtQuality.isSharp(size)) return settle(_ArtVerdict.sharp);
        if (size != null) tooSmall = true;
        if (--pending == 0) {
          settle(tooSmall ? _ArtVerdict.tooSmall : _ArtVerdict.unreachable);
        }
      }();
    }
    return done.future;
  }

  /// The exact list [_slides] was resolved from, so an unchanged rebuild does
  /// not re-run the resolver and hand the carousel a new list identity.
  List<Movie>? _enrichedFrom;
  int _enrichGeneration = 0;

  Timer? _timer;
  int _index = 0;
  bool _isHovering = false;

  /// Whether focus sits anywhere inside the carousel. Written by
  /// [_onFocusChanged] and read by [_rotationHeld]: while it does, the rotation
  /// stands down *where there is a remote to be on the hero* - advancing the
  /// slide under a remote user is what left viewers chasing the hero instead of
  /// moving past it.
  bool _isFocused = false;

  /// Whether something is on the hero right now, in the sense that should stop
  /// the rotation.
  ///
  /// **Hover pauses everywhere; focus only where there is no pointer.** Hover is
  /// a hand resting on the band, and that means the same thing on every device.
  /// Focus does not: on a television it *is* the user's position - the remote is
  /// on the hero, so a slide that advances under it is the hero running away
  /// from the viewer - while on a pointer device focus is an implementation
  /// detail of the controls and not where the user is looking at all. And the
  /// hero's own call to action carries `autofocus: true`, so reading focus as
  /// "the user is on the hero" there meant Home opened on a carousel that never
  /// rotated: a slider that neither advanced by itself nor, before the swipe was
  /// put back, could be dragged by hand.
  bool get _rotationHeld =>
      _isHovering || (_isFocused && FormFactorService.hasRemoteInput);

  /// Honors the platform reduced-motion request. Slide changes jump instead
  /// of animating and the artwork drift parks (see `_HeroSlideState`).
  bool get _reducedMotion =>
      MediaQuery.maybeOf(context)?.disableAnimations ?? false;

  /// Pauses the rotation while focus is inside the hero, resumes on exit.
  ///
  /// Asked of the primary focus node rather than a wrapper widget, so no
  /// extra `Focus`/`FocusScope` sits in the traversal path: a scope would
  /// regroup directional traversal and a wrapper would add a node the remote
  /// could land on. The page already listens to `FocusManager` for
  /// `_revealFocused`; this is the carousel's own half of the same signal.
  bool _focusInHero() {
    final nodeContext = FocusManager.instance.primaryFocus?.context;
    return nodeContext != null &&
        nodeContext.findAncestorWidgetOfExactType<HeroBanner>() != null;
  }

  void _onFocusChanged() {
    if (!mounted) return;
    final inside = _focusInHero();
    if (inside == _isFocused) return;
    // Repainted, not merely remembered: the slide's action row stands down while
    // focus is elsewhere on the page (see [HeroSlide.actionsYielded]), and this
    // is the signal that says so. One rebuild of one slide per focus move, at the
    // speed a remote moves - and the slide's artwork is not rebuilt by it, only
    // re-laid out.
    setState(() => _isFocused = inside);
    if (inside) {
      _pauseTimer();
    } else {
      _startTimer();
    }
  }

  @override
  void initState() {
    super.initState();
    HomePageSettings.changeNotifier.addListener(_onSettingsChanged);
    AppThemeService.currentPalette.addListener(_onSettingsChanged);
    FocusManager.instance.addListener(_onFocusChanged);

    _setSlides(List<Movie>.of(widget.movies));
    _syncStage();
    if (widget.movies.isNotEmpty) {
      _fetchDetail(widget.movies.first);
      if (widget.movies.length > 1) _fetchDetail(widget.movies[1]);
    }
    // The catalog's own art is measured at once rather than after enrichment,
    // which waits on TMDb: the first slide should not wait on a lookup it may
    // not need. Enrichment re-runs the pass for whatever is still missing.
    unawaited(_qualify(List<Movie>.of(widget.movies)));
    _enrich();
  }

  /// The rotation starts here rather than in [initState] because [_startTimer]
  /// reads [MediaQuery] through [_reducedMotion], and an inherited-widget
  /// lookup before [initState] completes is an assert. Guarded by a flag so a
  /// later dependency change (a keyboard inset, a platform brightness flip)
  /// does not restart the countdown and visibly reset the slide cadence.
  bool _rotationStarted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_rotationStarted) return;
    _rotationStarted = true;
    _startTimer();
  }

  /// Fills in the backdrop and trailer key the slides are missing.
  ///
  /// Best-effort by contract: with no TMDb key, or when every lookup fails, the
  /// resolver hands the same list straight back and nothing here changes.
  Future<void> _enrich() async {
    if (identical(_enrichedFrom, widget.movies)) return;
    _enrichedFrom = widget.movies;
    final generation = ++_enrichGeneration;
    final resolved = await HeroMediaResolver.enrich(widget.movies);
    // A newer list arrived while this one was resolving: its own enrichment
    // owns the carousel now, and this result would flash the old titles back.
    if (!mounted || generation != _enrichGeneration) return;
    if (!identical(resolved, _resolved)) {
      _keepFocusAcrossChange();
      setState(() {
        _setSlides(resolved);
        if (_index >= _slides.length) {
          _index = _slides.isEmpty ? 0 : _slides.length - 1;
        }
      });
      _syncHover();
      _syncStage();
    }
    unawaited(
      _qualify(resolved).then((_) {
        if (mounted) _warmNext();
      }),
    );
    _warmNext();
    // The resolver is what fills in a catalog's missing backdrop, so the
    // current slide's art may only exist from here.
    _reportBackdrop();
  }

  /// The wide artwork of the slide on screen, or null when there is none.
  ///
  /// Resolved over the same [heroWideArtworkCandidates] the slide paints with,
  /// so the band the page draws behind the rails is provably the art the hero
  /// is showing rather than a second opinion about it. Once the slide has
  /// reported (see [_onArtworkChanged]), its answer wins outright: a dead
  /// `MovieDetail.background` has the hero on the next candidate and the band
  /// has to follow it there. Before that first report, the primary candidate.
  String? get _currentBackdrop {
    if (_index >= _slides.length) return null;
    final movie = _slides[_index];
    if (_artworkByMovie.containsKey(movie.id)) return _artworkByMovie[movie.id];
    // Before the slide reports, only a still already measured sharp may reach
    // the band behind the rails - an unverified URL could be a soft one.
    final candidates = heroWideArtworkCandidates(
      _detailsCache[movie.id]?.background,
      movie.backdrop,
      movie.id,
    );
    for (final url in candidates) {
      if (HeroArtQuality.known(url) == true) return url;
      final preview = ArtQuality.heroPreview(url);
      if (preview != null && HeroArtQuality.known(preview) == true) {
        return preview;
      }
    }
    return null;
  }

  /// A slide's painted artwork moved - a candidate failed to load and the
  /// chain advanced, or the slide settled on its answer. Remember it, and
  /// repaint the band if it was the slide on screen. A prefetch of a neighbour
  /// must never repaint it; [_reportBackdrop] de-dupes the URL either way.
  void _onArtworkChanged(String movieId, String? url) {
    if (!mounted) return;
    _artworkByMovie[movieId] = url;
    if (url != null && _artFailed.remove(movieId)) setState(() {});
    if (_index < _slides.length && _slides[_index].id == movieId) {
      _reportBackdrop();
    }
  }

  /// Reports the current slide's artwork upward, if it changed.
  ///
  /// Last-reported value is kept so this is not a `setState` per slide. The
  /// caller repaints a blurred band over the whole content area when it fires,
  /// and the hero rotates on a timer whether or not anything about the artwork
  /// moved - a bare rotation must not cost a full-area repaint.
  ///
  /// Called from every point that can change *what the current slide's art is*,
  /// not just from page changes: a detail landing upgrades `movie.backdrop` to
  /// `detail.background`, and enrichment fills either of them in after the fact.
  /// Firing only on page change would leave the band showing the catalog's art -
  /// or nothing - for the whole time a slide was on screen.
  void _reportBackdrop() {
    final next = _currentBackdrop;
    if (next == _lastReportedBackdrop) return;
    _lastReportedBackdrop = next;
    widget.onBackdropChanged?.call(next);
  }

  /// Guards [_reportBackdrop] against reporting the same URL twice.
  String? _lastReportedBackdrop;

  void _onSettingsChanged() {
    if (!mounted) return;
    setState(() {});
    _startTimer();
  }

  /// Whether two slide lists hold the same titles in the same order.
  ///
  /// Identity is the wrong test here and was the reason the hero could never
  /// leave its first slide: the page hands the carousel a freshly built list on
  /// every rebuild (`_visibleFeaturedMovies` is a getter that re-picks), so
  /// `oldWidget.movies != widget.movies` was true on every build and the update
  /// path below reset the carousel to slide 0 and cleared its caches. A slide
  /// change reports its backdrop, which setStates the page, which rebuilt it -
  /// so advancing one slide immediately snapped the hero back to the first.
  /// The titles are what the carousel is showing; two lists of the same titles
  /// are the same show.
  bool _sameSlides(List<Movie> a, List<Movie> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id || a[i].type != b[i].type) return false;
    }
    return true;
  }

  @override
  void didUpdateWidget(covariant HeroBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spotlight != widget.spotlight) _spotlightFlipped = true;
    if (!_sameSlides(oldWidget.movies, widget.movies)) {
      _index = 0;
      _detailsCache.clear();
      _artworkByMovie.clear();
      // The new list has to land here as well as in `initState`. Assigning only
      // in `initState` meant the carousel kept showing the *first* set of
      // movies forever: `_slides` was never refreshed, so switching the filter
      // tab, reloading Home, or any rail arriving late left the hero painting
      // whatever it was first handed - or nothing at all, since
      // `_totalSlideCount` counts `_slides` and a stale empty list renders an
      // empty band.
      // [_admitted] and [_rejected] are kept: they are verdicts about a
      // title's art, and a title that comes back in the new list (a tab flip,
      // a reload) shows at once instead of being measured again.
      _unreachable.clear();
      _artFailed.clear();
      _qualifyDone = false;
      _keepFocusAcrossChange();
      _setSlides(List<Movie>.of(widget.movies));
      _syncStage();
      if (widget.movies.isNotEmpty) _fetchDetail(widget.movies.first);
      unawaited(_qualify(List<Movie>.of(widget.movies)));
      _enrich();
      _startTimer();
      // A new list resets the carousel to slide 0, and the page's band has to
      // follow it there rather than keep showing whatever the old list led with.
      //
      // Deferred, not called here: `didUpdateWidget` runs while the parent is
      // building, and the report is the parent's `setState` - calling it
      // directly is the "setState() or markNeedsBuild() called during build"
      // assertion. Same reason the height report in `build` is a post-frame
      // callback.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _syncHover();
        _reportBackdrop();
      });
    }
  }

  @override
  void dispose() {
    HomePageSettings.changeNotifier.removeListener(_onSettingsChanged);
    AppThemeService.currentPalette.removeListener(_onSettingsChanged);
    FocusManager.instance.removeListener(_onFocusChanged);
    _timer?.cancel();
    _retryTimer?.cancel();
    for (final t in _timers.toList()) {
      t.cancel();
    }
    _hoveredSlideId.dispose();
    _stagedId.dispose();
    _playFocus.dispose();
    super.dispose();
  }

  int get _totalSlideCount => _slides.length;

  void _startTimer() {
    _timer?.cancel();
    if (!HomePageSettings.heroAutoRotate.value) return;
    // The rotation waits while a hand or a remote is on the hero; which of those
    // a focused hero means is [_rotationHeld]'s business.
    if (_rotationHeld) return;
    if (_totalSlideCount < 2) return;
    if (_reducedMotion) return;
    final interval = Duration(
      seconds: HomePageSettings.heroRotateSeconds.value,
    );
    _timer = Timer.periodic(interval, (_) {
      if (!mounted || _rotationHeld || _totalSlideCount < 2) return;
      // The rotation wraps; a swipe clamps (see [_onDragEnd]).
      _select((_index + 1) % _totalSlideCount);
    });
  }

  void _pauseTimer() => _timer?.cancel();

  /// A finger on the hero holds the rotation off until it lifts: a tick under
  /// a dragging finger changes the slide out from under the gesture. Neither
  /// hover nor focus covers a touch, so the drag is its own reason to wait.
  void _onDragStart(DragStartDetails _) {
    _dragDx = 0;
    _pauseTimer();
  }

  /// How far the current horizontal drag has travelled, in dp, signed.
  double _dragDx = 0;

  void _onDragUpdate(DragUpdateDetails details) =>
      _dragDx += details.primaryDelta ?? details.delta.dx;

  /// VyseTV's swipe: a fling past 200 dp/s, or a drag of any speed across more
  /// than a quarter of the band, moves one slide - left is next, right is
  /// previous - clamped at the ends rather than wrapped. A fast swipe goes the
  /// way it was flung; a slow one the way it travelled.
  void _onDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final bandWidth = context.size?.width ?? MediaQuery.sizeOf(context).width;
    final fast = velocity.abs() > 200;
    if (fast || _dragDx.abs() > bandWidth * 0.25) {
      final toNext = fast ? velocity < 0 : _dragDx < 0;
      final target = toNext ? _index + 1 : _index - 1;
      if (target >= 0 && target < _totalSlideCount) _select(target);
    }
    _dragDx = 0;
    _startTimer();
  }

  /// Makes [index] the slide on stage: prefetches its detail and the next
  /// one's, and reports its backdrop. The stage cross-fades on the key change,
  /// or cuts under reduced motion (see [ZplayMotion.heroFadeFor]).
  void _select(int index) {
    if (_slides.isEmpty) return;
    final next = index.clamp(0, _slides.length - 1);
    _keepFocusAcrossChange();
    setState(() => _index = next);
    _syncHover();
    _syncStage();
    _fetchDetail(_slides[next]);
    _fetchDetail(_slides[(next + 1) % _slides.length]);
    _warmNext();
    // After the `setState` above, so it reports the slide that is now showing.
    _reportBackdrop();
  }

  /// URLs already handed to the precache, so a slide is warmed once.
  final Set<String> _warmed = {};

  /// Decodes the next slide's art ahead of its turn, so the cross-fade lands
  /// on a painted image rather than a bare band. Only a still already measured
  /// sharp is warmed (the slide would skip any other), at the width the slide
  /// itself decodes. Best-effort: failures are swallowed.
  Future<void> _warmNext() async {
    if (_slides.length < 2 || !mounted) return;
    final next = _slides[(_index + 1) % _slides.length];
    final candidates = heroWideArtworkCandidates(
      _detailsCache[next.id]?.background,
      next.backdrop,
      next.id,
    );
    String? url;
    for (final candidate in candidates) {
      if (HeroArtQuality.known(candidate) == true) {
        url = candidate;
        break;
      }
      final preview = ArtQuality.heroPreview(candidate);
      if (preview != null && HeroArtQuality.known(preview) == true) {
        // Qualified on its stand-in: warm that, and start the full still's
        // download now so the slide upgrades as soon as it is on screen.
        url = preview;
        unawaited(
          HeroArtQuality.probe(candidate).catchError((Object _) => null),
        );
        break;
      }
    }
    if (url == null || !_warmed.add(url)) return;
    final width = HeroArtwork.cacheWidthFor(context);
    try {
      final override = widget.precacheOverride;
      if (override != null) {
        await override(url, width);
      } else {
        await precacheImage(
          ResizeImage(
            CachedNetworkImageProvider(url, cacheManager: AppImageCache.manager),
            width: width,
          ),
          context,
        );
      }
    } catch (_) {}
  }

  /// Issues a new stage ticket when the slide on stage changed, so the
  /// outgoing slide's builder stands it down (see [_stagedId]).
  void _syncStage() {
    final id = _index < _slides.length ? _slides[_index].id : null;
    if (id == null) {
      _stagedId.value = null;
    } else if (_stagedId.value?.id != id) {
      _stagedId.value = (id: id, serial: ++_stageSerial);
    }
  }

  /// When focus is in the hero as the slide on stage changes, makes sure it
  /// ends on the staged slide's Play. Focus already on Play travels with
  /// [_playFocus]; focus on any other control of the outgoing slide is
  /// dropped by its [ExcludeFocus] (or by the cut) and is put back on Play
  /// after the frame. Focus outside the hero is left where it is.
  void _keepFocusAcrossChange() {
    if (!_focusInHero()) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _playFocus.hasPrimaryFocus) return;
      if (_playFocus.context != null) _playFocus.requestFocus();
    });
  }

  /// Hands the hover to the slide on stage and to no other.
  void _syncHover() {
    _hoveredSlideId.value = _isHovering && _index < _slides.length
        ? _slides[_index].id
        : null;
  }

  Future<void> _fetchDetail(Movie movie) async {
    if (_detailsCache.containsKey(movie.id)) return;
    _detailsCache[movie.id] = null; // marks as "loading" so we don't refetch
    try {
      final detail = await MetadataService.fetchMeta(
        baseUrl: movie.addonBaseUrl,
        type: movie.type,
        imdbId: movie.id,
      ).timeout(_detailTimeout);
      if (mounted) {
        setState(() => _detailsCache[movie.id] = detail);
        // A detail landing upgrades `movie.backdrop` to `detail.background`, so
        // the band can change without the carousel changing slide. Only the
        // slide on screen can change what the page shows, though - a prefetch
        // of a neighbour must not repaint it.
        if (_index < _slides.length && _slides[_index].id == movie.id) {
          _reportBackdrop();
        }
      }
    } catch (_) {
      // Not critical — falls back to basic Movie data / title text. Forgotten
      // so the next time the slide comes up the lookup is tried again.
      if (_detailsCache[movie.id] == null) _detailsCache.remove(movie.id);
    }
  }

  static const Duration _detailTimeout = Duration(seconds: 12);

  /// Vertical space below the hero that the first content rail needs in order to
  /// read as a rail rather than as a suggestion to scroll.
  ///
  /// This is a *peek*, not the whole rail. Reserving the full `MovieCardSizing`
  /// row would be defensible arithmetic and terrible design: on a 540 dp
  /// television the rail is 326.5 dp, so reserving all of it alongside 44 dp of
  /// chrome leaves 119 dp for the hero, and the page that is supposed to fix
  /// "the hero is everything" becomes a 93 dp letterbox with a full row of
  /// titles under it. What the user needs to see is that there is a rail - its
  /// header and the top of the first row of posters - so that is what is
  /// reserved.
  ///
  /// A peek is also what the layouts it replaces already did by eye: Home's
  /// section headers and the settings pages all let a rail run off the bottom
  /// edge, which is what makes a long page look long rather than truncated.
  /// Mirrors `MovieSliderSection`: a `SectionHeader` (titleLarge's line box plus
  /// the header's own top padding), 12 dp of gap, and enough of the poster row
  /// to show that it is a row of posters.
  double _firstRailReserve(double screenWidth) =>
      38 +
      ZplaySpacing.s12 +
      MovieCardSizing.fromWidth(screenWidth).posterHeight * 0.45;

  /// The shortest band that still holds the part of a hero slide that is never
  /// dropped: the metadata row, a two-line 46 px title, the 16 dp above it, the
  /// 16 dp before the buttons, the 56 dp buttons, and the 48 dp bottom inset.
  ///
  /// Measured from `HeroSlide` rather than guessed. The first version of the
  /// chrome-aware hero used 228 dp for the whole column, but that column is
  /// bottom-aligned: a band shorter than its content pushes the title off the
  /// top rather than clipping the bottom, so 228 dp shipped a hero with the
  /// poster's name cut in half. The slide shrinks the title to fit a smaller
  /// band (see `_HeroSlideState._titleShrinkBudget`) and drops nothing else, so
  /// this is the floor for the content that stays.
  static const double _heroContentMinimum = 234;

  /// What a pointer band always leaves of the window below it: the first
  /// rail's section header and a sliver of its posters.
  static const double _railPeekMinimum = 48;

  /// [HeroBanner.spotlight] where it applies: tablet and desktop windows.
  bool get _spotlight =>
      widget.spotlight &&
      !widget.compact &&
      switch (FormFactorService.of(context)) {
        FormFactor.medium || FormFactor.expanded => true,
        _ => false,
      };

  /// Set when the spotlight flag flips, so the next build morphs the band's
  /// height; every other height change (a window resize) lands at once.
  bool _spotlightFlipped = false;

  /// Height of a compact band, for a screen too short to spend 43% of itself on
  /// a hero.
  ///
  /// Measured from `HeroSlide` rather than chosen: the title, the metadata
  /// line, the 48 dp pills and the 48 dp bottom inset. The full-size band asked
  /// for 421 dp on the same 540 dp
  /// screen, which is what left the rails below with 165 dp posters instead of
  /// 260.
  ///
  /// **Not re-derived when the slide got shorter.** The chips this figure paid
  /// for are now terms in the metadata line and the two buttons are a few dp
  /// smaller, so the slide's content needs less than 236 dp - and the number
  /// stays anyway, because the band is not sized by what it contains, it is
  /// sized by what it must leave for the first rail. `_firstRailReserve` is
  /// computed against this figure, and the whole point of fixing the band at
  /// 236 was that the rail below it kept its full-height poster.
  static const double _heroCompactHeight = 236;

  /// Height of the hero band.
  ///
  /// Every branch is a fraction of the space the band actually has, not of the
  /// window. That distinction is the whole fix: the fractions used to be taken
  /// of the full canvas while the app bar and filter tabs were stacked on top of
  /// the result, and the floors were never checked against the space they were
  /// dividing. A hero may be small, but it may not be the only thing on screen.
  double _heroHeight(double screenWidth, double screenHeight) {
    // Spotlight takes the whole window below the page's top inset: the art
    // already bleeds up under that inset, so band plus inset is the window.
    if (_spotlight) {
      return math.max(_heroContentMinimum, screenHeight - homeTopInsetFor(context));
    }
    final style = HomePageSettings.heroStyle.value;
    // The band sits below the app bar and the filter tabs, so "the whole
    // screen" is not available to it - which is what this comment claimed while
    // the code measured against the whole screen anyway.
    //
    // Budgeting against the full canvas is what pushed the first rail off a
    // television. On the 960x540 set the ceiling bound at 421.2 dp (0.78 of
    // 540), and with 44 dp of app bar and filter row above it that put the top
    // of the first rail at 503 dp - leaving 74.8 dp of a 326.5 dp rail visible.
    // The comment said this left "a slice for the first rail"; it left a fifth
    // of one, so Home opened on a hero with a row of titles sliced off beneath
    // it. The hero is the best thing on the page, but a page is not a poster.
    //
    // The ceiling is therefore taken against the space the band actually has,
    // after the chrome above it and a rail's worth of the space below, and the
    // fraction then picks inside that. The floor is min'd against the ceiling
    // *before* the clamp, because `double.clamp` throws when its lower bound
    // exceeds its upper one - and on a 540 dp television the 520 dp floor still
    // sits above the ceiling. Order matters.
    // The carousel floats inside the page, so it asks the page's own chrome
    // rule rather than repeating it: the chrome above this slot - the shell's
    // nav bar where the shell draws one, the status bar strip where it does not
    // - the control row, and the gap under it. That is the whole of what the
    // band has above it, and nothing here pays the shell twice: the shell charges
    // the page for its bar as `padding.top`, and this reads that charge once.
    final chromeAbove = homeTopInsetFor(context);
    final available =
        screenHeight - chromeAbove - _firstRailReserve(screenWidth);
    if (available <= 0) return screenHeight * 0.5;
    // The slide's own content sets a minimum, and it is a *lower* bound rather
    // than a preference: the text column is bottom-aligned inside a 48 dp inset,
    // so a band shorter than the title, the metadata line and the buttons stacks
    // them upward past the top of the band and the poster's name is cut in half.
    // The first pass of this fix had no such bound and shipped exactly that,
    // trading a rail below the fold for a broken title inside the hero.
    //
    // So the fraction is applied to the available space and then raised to the
    // content minimum if it lands below it. Raising past the fraction is safe
    // here: the ceiling still applies afterwards, and a window too short to
    // hold both the content and the rail is a window that has to scroll.
    const contentMinimum = _heroContentMinimum;
    final ceiling = (available * 0.78).clamp(220.0, screenHeight);

    double pick(double fraction, double floor) {
      // The style floor is the lower bound, and the ceiling is the ceiling. The
      // content minimum is a *hard* one that can override the fraction without
      // ever exceeding the ceiling - which is what keeps a short window from
      // asking for a band bigger than itself, since `double.clamp` throws when
      // its lower bound is above its upper one.
      final lowBound = floor > ceiling ? ceiling : floor;
      final styled = (available * fraction).clamp(lowBound, ceiling);
      final floorWithinWindow = contentMinimum > screenHeight
          ? screenHeight
          : contentMinimum;
      return styled < floorWithinWindow ? floorWithinWindow : styled;
    }

    if (style == HeroStyle.compact) {
      if (screenWidth < 600) return pick(0.50, 260.0);
      if (screenWidth < 1100) return pick(0.44, 300.0);
      return pick(0.42, 340.0);
    }
    if (style == HeroStyle.minimalist) {
      if (screenWidth < 600) return pick(0.30, 180.0);
      if (screenWidth < 1100) return pick(0.28, 200.0);
      return pick(0.26, 220.0);
    }
    // Immersive, the default.
    //
    // Desktop and tablet: the hero is the first screen. It fills the window
    // down to a peek of the next rail - its title and a sliver of posters - the
    // way the streaming UIs this app is measured against open. The rail is
    // still on the first screen; it just no longer competes with the hero.
    // A television keeps the budget below, which was tuned so a whole rail
    // fits on its 540 dp canvas.
    final pointer = switch (FormFactorService.of(context)) {
      FormFactor.medium || FormFactor.expanded => true,
      _ => false,
    };
    if (pointer && screenHeight >= 600) {
      // VyseTV's band: 86% of the window, so the first rail's header peeks
      // below it. Capped so at least [_railPeekMinimum] of that header is
      // left whatever the chrome above costs.
      final band = (screenHeight * 0.86).clamp(500.0, 1200.0);
      final cap = screenHeight - chromeAbove - _railPeekMinimum;
      return math.max(contentMinimum, math.min(band, cap));
    }

    // Capped at 78% of the window: a desktop hero is a canvas, not the page,
    // and the rails must start on the first screen.
    final double desktopCap = screenHeight * 0.78;
    if (screenWidth < 600) {
      return pick(0.68, 460.0).clamp(0.0, desktopCap);
    }
    if (screenWidth < 1100) {
      return pick(0.62, 520.0).clamp(0.0, desktopCap);
    }
    return pick(0.70, 620.0).clamp(0.0, desktopCap);
  }

  /// The slide on screen, cross-fading in place when it changes.
  ///
  /// Only the current slide is built - plus the outgoing one for the length of
  /// the fade - so there is one [HeroArtwork] and one trailer gate at a time.
  Widget _buildStage(double screenWidth, double heroHeight, EdgeInsets frame) {
    final movie = _slides[_index];
    // The ticket this slide was staged with. The outgoing slide keeps its
    // widget - and so this value - for the whole fade, and stands down once
    // [_stagedId] has moved on. Same wrapper types either way, so nothing
    // remounts when a slide stops being current.
    final ticket = _stagedId.value;
    final stage = HeroSlideStage(
      key: ValueKey(_stageEpoch),
      slideKey: movie.id,
      child: ValueListenableBuilder<({String id, int serial})?>(
        valueListenable: _stagedId,
        builder: (context, stagedId, _) {
          final staged = stagedId == ticket;
          return ExcludeFocus(
            excluding: !staged,
            child: IgnorePointer(
              ignoring: !staged,
              child: ValueListenableBuilder<String?>(
                valueListenable: _hoveredSlideId,
                builder: (context, hoveredId, _) => HeroSlide(
                  movie: movie,
                  playFocusNode: staged ? _playFocus : null,
                  detail: _detailsCache[movie.id],
                  screenWidth: screenWidth,
                  bandHeight: heroHeight,
                  frame: frame,
                  spotlight: _spotlight,
                  // A television has no pointer, so focus is the whole of
                  // "where the user is": while it is outside the hero the
                  // action row yields to whatever has it. Off a television
                  // the row always stays - a mouse user never focuses the
                  // rail, and a hero with no actions reads as broken.
                  actionsYielded:
                      FormFactorService.hasRemoteInput && !_isFocused,
                  hovered: staged && hoveredId == movie.id,
                  // Keyed by id, so the outgoing slide's late report lands on
                  // its own entry and only repaints the band if it is current
                  // again.
                  onArtworkChanged: (url) => _onArtworkChanged(movie.id, url),
                  onArtworkRejected: () => _reject(movie.id),
                  onArtworkUnavailable: () => _dropUnreachable(movie.id),
                  artworkFailed: _artFailed.contains(movie.id),
                ),
              ),
            ),
          );
        },
      ),
    );
    // No drag handler at all where there is a remote: with no pointer, a drag
    // over the band is how a user tries to scroll the page, and reading it as
    // a slide change left them unable to scroll back up. The dashes and the
    // timer are the route between slides there.
    //
    // Everywhere else a horizontal swipe changes slide. Only the horizontal
    // axis is claimed, so the page's `ListView` still gets the vertical drag;
    // a mouse is not handed the drag either (the `PageView` this replaces
    // excluded it too), so a desktop keeps its wheel.
    if (FormFactorService.hasRemoteInput) return stage;
    return GestureDetector(
      supportedDevices: const {
        PointerDeviceKind.touch,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.unknown,
      },
      onHorizontalDragStart: _onDragStart,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: _startTimer,
      child: stage,
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final screenHeight = MediaQuery.sizeOf(context).height;
    // A compact band is sized by what it has to show, not by a fraction of the
    // canvas, and the figure it shows to - `_heroCompactHeight` - is measured
    // from the slide's own widgets. It is deliberately not re-derived from
    // whatever the slide happens to contain today: the chips it used to pay for
    // are gone and the pills are a few dp shorter, so the content needs less
    // room than 236 dp - but the band is sized by what it must leave for the
    // first rail, and the rail's own reserve is computed against this exact
    // number. See `_heroCompactHeight`.
    final heroHeight = widget.compact
        ? _heroCompactHeight
        : _heroHeight(screenWidth, screenHeight);
    final tokens = context.tokens;
    final totalSlides = _totalSlideCount;
    final formFactor = FormFactorService.of(context);
    // The framed picture: the page's ambient shows around it (nothing paints in
    // the frame). The spotlight fill opens the frame to zero so the artwork
    // runs to the window edges and up under the shell chrome.
    final frame = _spotlight ? EdgeInsets.zero : HeroBanner.frame(context);
    final cornerValue = _spotlight ? 0.0 : HeroBanner.corner(context);
    // A running morph keeps its own duration, so clearing the flag after this
    // build does not cut it short.
    final morph = _spotlightFlipped
        ? ZplayMotion.of(context, ZplayMotion.heroMorph)
        : Duration.zero;
    _spotlightFlipped = false;
    // Reported from the same number the layout uses, in both the empty and the
    // populated case. A post-frame callback rather than a call in build, because
    // the listener is the parent's `setState` and calling it during a build
    // would rebuild this widget while it is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onHeightChanged?.call(heroHeight);
    });

    // The band behind the rails needs the current slide's artwork from the
    // first frame, and `movie.backdrop` is already on the slide by then - it
    // comes off the catalog, not off a lookup. Reporting it here means the band
    // appears with the first paint instead of waiting on the detail fetch, which
    // may never answer: a failed lookup is swallowed below, and a band that only
    // ever appeared on a successful one would be blank for a title that had
    // perfectly good artwork all along. `_reportBackdrop` is a no-op when the
    // value has not moved, so the rotation timer cannot reach the page through
    // this.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reportBackdrop();
    });

    if (totalSlides == 0) {
      return SizedBox(height: heroHeight);
    }

    return MouseRegion(
      onEnter: (_) {
        setState(() => _isHovering = true);
        _syncHover();
        _pauseTimer();
      },
      onExit: (_) {
        setState(() => _isHovering = false);
        _syncHover();
        _startTimer();
      },
      child: AnimatedContainer(
        duration: morph,
        curve: ZplayMotion.emphasized,
        height: heroHeight,
        width: double.infinity,
        padding: frame,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: cornerValue),
          duration: ZplayMotion.of(context, ZplayMotion.heroMorph),
          curve: ZplayMotion.emphasized,
          builder: (context, r, child) => r <= 0.01
              ? child!
              : ClipRRect(
                  borderRadius: BorderRadius.circular(r),
                  child: child,
                ),
          child: Stack(
            fit: StackFit.expand,
            // Unclipped, because the slide's artwork runs *above* the band: the
            // backdrop bleeds up under the page's top chrome instead of starting
            // hard at the band's top edge. The bar there is transparent at rest
            // (see `_GlassAppBar`), and so is the shell's nav above it, so the
            // bleed is visible art with its own top scrim, not overflow to hide.
            // Nothing else paints outside the band.
            clipBehavior: Clip.none,
            children: [
              _buildStage(screenWidth, heroHeight, frame),

            // Slide indicator: thin horizontal segments, bottom-right.
            //
            // The centred row of round dots was the last web-carousel tell in
            // the band. Netflix's television hero marks position with short
            // horizontal dashes at the bottom right instead - the active one
            // wider and opaque, the rest dimmed - so position reads at a glance
            // from a sofa without a centred row of dots pulling the eye to the
            // middle of the picture.
            //
            // Drawn on a television but **not** in the traversal order. Each
            // segment is a `FocusableCard`, and directional traversal from the
            // hero CTA finds it before it finds the first rail, because it is
            // the nearest focusable node below the button. One DOWN jumped the
            // carousel instead of moving into content, which is precisely the
            // "focus is erratic, the highlight gets lost" report, and it is
            // invisible besides: a dash a few dp tall is not something a user
            // from a sofa is meant to find. The arrows below already carry the
            // `_isHovering` guard for the same reason; the indicator needs the
            // same treatment.
            //
            // Rotation still runs on its timer, and the artwork in the hero
            // carries the picture, so a slide is still reachable - by waiting
            // rather than by hunting for a segment.
            if (totalSlides > 1)
              Positioned(
                bottom: 16,
                left: 0,
                // The right-edge maturity box owns the band's far right (see
                // `_HeroMaturityBadge`), so the segments stop short of it.
                right: screenWidth < 600 ? 120.0 : 160.0,
                child: Focus(
                  // On a television the indicator is decoration, not controls.
                  //
                  // All three flags are needed, and the first two were not enough
                  // - measured through the real shell: `skipTraversal` removes the
                  // row from the traversal order, so nothing moves focus *to* it,
                  // but each segment is a `FocusableCard` with a node of its own
                  // and `canRequestFocus: false` on the wrapper does not reach
                  // them. Traversal from the first rail therefore landed on a
                  // 16 x 3 dp dash at the bottom of the hero: a focus ring no one
                  // at ten feet can see, on a control nobody meant to offer, and
                  // UP out of the rail stopped there instead of leaving the page.
                  // `descendantsAreFocusable` is what actually closes it.
                  //
                  // Pointer devices keep all of it: the segments stay visible and
                  // clickable, which is what a mouse or a finger is for.
                  canRequestFocus: formFactor != FormFactor.television,
                  skipTraversal: formFactor == FormFactor.television,
                  descendantsAreFocusable: formFactor != FormFactor.television,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: List.generate(totalSlides, (i) {
                      final active = i == _index;
                      return FocusableCard(
                        onTap: () => _select(i),
                        builder: (_, state) => AnimatedContainer(
                          duration: ZplayMotion.base,
                          curve: ZplayMotion.standard,
                          margin: const EdgeInsets.symmetric(
                            horizontal: ZplaySpacing.s2,
                          ),
                          width: active ? 28 : 12,
                          height: 3,
                          decoration: BoxDecoration(
                            borderRadius: ZplayRadius.fullAll,
                            color: active
                                ? tokens.textPrimary
                                : tokens.textDisabled,
                          ),
                        ),
                      );
                    }),
                  ),
                ),
              ),

            // VyseTV's coming-up strip: the next slides' pictures at the foot
            // of the frame. Pointer tablets and desktops only (never TV, never
            // phone), only beside the framed picture, and only on a wide
            // window. Not focusable: the remote browses slides in the
            // spotlight, and the D-pad traversal must not gain stops here.
            if ((formFactor == FormFactor.medium ||
                    formFactor == FormFactor.expanded) &&
                !_spotlight &&
                totalSlides > 1 &&
                screenWidth >= 1000)
              Positioned(
                right: 32,
                bottom: 40,
                child: _ComingUp(
                  items: _slides,
                  index: _index,
                  onTap: _select,
                ),
              ),

            // Arrows. The frame already clears the rail, so they sit 16 from
            // the picture's edges rather than offsetting by the rail inset.
            if (totalSlides > 1 && _isHovering && screenWidth > 600) ...[
              if (_index > 0)
                Positioned(
                  left: 16,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _CarouselArrow(
                      icon: Icons.arrow_back_ios_new_rounded,
                      onTap: () => _select(_index - 1),
                    ),
                  ),
                ),
              if (_index < totalSlides - 1)
                Positioned(
                  right: 16,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _CarouselArrow(
                      icon: Icons.arrow_forward_ios_rounded,
                      onTap: () => _select(_index + 1),
                    ),
                  ),
                ),
            ],
          ],
        ),
        ),
      ),
    );
  }
}

class _CarouselArrow extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _CarouselArrow({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return FocusableCard(
      onTap: onTap,
      builder: (_, state) => AnimatedContainer(
        duration: ZplayMotion.base,
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          // Chrome over artwork, so it flattens to the raised token surfaces
          // instead of the fork's translucent black discs.
          color: state.highlighted
              ? tokens.surfaceRaised
              : tokens.surfaceOverlay,
          border: Border.all(
            color: state.highlighted ? tokens.accent : tokens.borderStrong,
            width: 1.5,
          ),
        ),
        child: Icon(
          icon,
          color: state.highlighted ? tokens.textPrimary : tokens.textEmphasis,
          size: 24,
        ),
      ),
    );
  }
}

/// What comes next, as small pictures at the foot of the framed hero. One takes
/// the frame when it is pressed.
///
/// Deliberately not focusable (no [FocusableCard], no [Focus], no tooltip):
/// the slides are browsed with the spotlight on a remote, and the D-pad
/// traversal must not gain stops here. Pointer-only.
// VyseTV (GPL-3.0, Ayman): _ComingUp, adapted to ZPlay's art and tokens.
class _ComingUp extends StatelessWidget {
  const _ComingUp({
    required this.items,
    required this.index,
    required this.onTap,
  });

  final List<Movie> items;
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final count = math.min(3, items.length - 1);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var step = 1; step <= count; step++)
          Padding(
            padding: const EdgeInsets.only(left: 10),
            child: Builder(
              builder: (context) {
                final i = (index + step) % items.length;
                return _ComingUpThumb(
                  movie: items[i],
                  onTap: () => onTap(i),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _ComingUpThumb extends StatefulWidget {
  const _ComingUpThumb({required this.movie, required this.onTap});

  final Movie movie;
  final VoidCallback onTap;

  @override
  State<_ComingUpThumb> createState() => _ComingUpThumbState();
}

class _ComingUpThumbState extends State<_ComingUpThumb> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final raw = widget.movie.backdrop?.trim();
    final url = (raw == null || raw.isEmpty)
        ? null
        : (ArtQuality.upgrade(raw, kind: ArtKind.heroBackdrop) ?? raw);
    final duration = ZplayMotion.of(context, ZplayMotion.fast);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    Widget surface() => ColoredBox(color: tokens.surface);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed ? .96 : (_hovered ? 1.05 : 1),
          duration: duration,
          curve: ZplayMotion.emphasized,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(ZplayLookRadius.control),
            child: SizedBox(
              width: 116,
              height: 66,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (url == null)
                    surface()
                  else
                    CachedNetworkImage(
                      imageUrl: url,
                      cacheManager: AppImageCache.manager,
                      fit: BoxFit.cover,
                      memCacheWidth: (116 * dpr).round(),
                      placeholder: (_, _) => surface(),
                      errorWidget: (_, _, _) => surface(),
                    ),
                  AnimatedContainer(
                    duration: duration,
                    curve: ZplayMotion.emphasized,
                    color: Colors.black.withValues(alpha: _hovered ? 0 : .38),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Hero Slide — a single featured title within the carousel.
// ─────────────────────────────────────────────────────────────────────────────

class HeroSlide extends StatefulWidget {
  final Movie movie;
  final MovieDetail? detail;
  final double screenWidth;

  /// Height the band actually has, so the slide can drop the parts of itself that
  /// do not fit instead of overflowing the band. See [build].
  final double bandHeight;

  /// Reports the artwork URL this slide is actually painting, or null when
  /// every candidate failed. Forwarded from [HeroArtwork]; the carousel keeps
  /// the page's blurred band in step with it.
  final ValueChanged<String?>? onArtworkChanged;

  /// The slide's artwork exists but none of it is sharp enough for the band.
  final VoidCallback? onArtworkRejected;

  /// The slide's art failed to load or hung; see [HeroArtwork.onUnavailable].
  final VoidCallback? onArtworkUnavailable;

  /// No usable art and no other slide to hand over to: draw a surface gradient
  /// instead of a black band.
  final bool artworkFailed;

  /// Whether the hero's action row should stand down because focus is elsewhere
  /// on the page.
  ///
  /// True whenever focus is outside the hero on a device that has no pointer, so
  /// the row fades while a rail is being used. See [_HeroSlideState.build] for
  /// what fades and what deliberately does not.
  final bool actionsYielded;

  /// Whether the pointer is over this slide, and the trailer preview should
  /// start in it.
  ///
  /// The carousel owns the hover state, because only it knows which slide is
  /// on screen: a pointer over the *previous* slide's off-screen half must not
  /// start a video nobody is looking at. The carousel hands this to the slide
  /// it is showing and to no other.
  final bool hovered;

  /// The Play pill's focus node, handed in by the carousel to the slide on
  /// stage only - see `_HeroBannerState._playFocus`.
  final FocusNode? playFocusNode;

  /// The inset of the framed picture inside the band. The slide fills what is
  /// left, so the content geometry subtracts these edges to keep the text at
  /// the same window x as the unframed band. Zero in the spotlight fill.
  final EdgeInsets frame;

  /// Centred layout: the block glides to bottom-centre and its lines centre.
  /// Tablet and desktop only; a phone and a television keep the left-aligned
  /// slide whatever this says.
  final bool spotlight;

  const HeroSlide({
    super.key,
    required this.movie,
    required this.detail,
    required this.screenWidth,
    required this.bandHeight,
    required this.actionsYielded,
    this.frame = EdgeInsets.zero,
    this.hovered = false,
    this.onArtworkChanged,
    this.onArtworkRejected,
    this.onArtworkUnavailable,
    this.artworkFailed = false,
    this.playFocusNode,
    this.spotlight = false,
  });

  @override
  State<HeroSlide> createState() => _HeroSlideState();
}

/// The slide's state, and the owner of its Ken Burns drift.
///
/// The controller belongs to the slide rather than to the carousel: one per
/// slide on screen, driving a scale on the artwork alone. [AnimatedBuilder]
/// rebuilds only its own transform subtree per tick, so the drift never
/// rebuilds the slide - let alone the page - and it is time driven rather than
/// scroll driven, so scrolling the rails past the hero costs nothing.
class _HeroSlideState extends State<HeroSlide>
    with SingleTickerProviderStateMixin {
  /// Band height at which the title stops being the display size: the title,
  /// its gaps, the metadata line, the two buttons and the bottom inset. The
  /// name is the one thing a hero cannot lose, so on a short band it gives way
  /// in size rather than in existence. Measured from this widget, not
  /// estimated - the first version of the chrome-aware hero used a single
  /// 228 dp floor for the whole column and clipped the title.
  static const double _titleShrinkBudget = 300;

  /// Slow ambient drift on the artwork: roughly 1.0 -> 1.06 across a slide's
  /// lifetime.
  ///
  /// The span is the slide's lifetime - the auto-rotate interval
  /// (`HomePageSettings.heroRotateSeconds`) - and not a `ZplayMotion` duration:
  /// those (120/200/320 ms) are interactive feedback times, and a 6% scale at
  /// that speed is a pop, not a drift. The indicator's own transitions stay on
  /// `ZplayMotion` as they always were.
  late final AnimationController _kenBurns;

  /// The live trailer preview, so the sound control in the action row can ask
  /// it to turn the sound on or off.
  ///
  /// The control is a *sibling* of the preview, not its child: the preview's
  /// own layer is `IgnorePointer`ed, because it is a picture on top of a
  /// picture and must not eat the click that opens the title. A button
  /// inside that layer could not be pressed, and it would not be announced
  /// either - which is exactly how the first attempt shipped: a mute button
  /// that rendered and could do nothing.
  final GlobalKey<TrailerPreviewGateState> _previewKey =
      GlobalKey<TrailerPreviewGateState>();

  /// Whether the trailer is silent, as the embed last reported it.
  bool _muted = true;

  /// Whether the preview is up, so the sound control has somewhere to live.
  ///
  /// The control appears only while there is a video to act on, and a title
  /// whose key was resolved on demand has a preview without carrying a key
  /// of its own - so the gate reports when it starts rather than the slide
  /// guessing from the key.
  bool _previewUp = false;

  /// Asks the preview to turn the sound on or off.
  Future<void> _toggleSound() async {
    final gate = _previewKey.currentState;
    if (gate == null) return;
    await gate.toggleSound();
  }

  /// The shell this page is mounted inside, or null when it is mounted alone -
  /// the cheap answer to "is Home the slot on screen", which is what pauses the
  /// drift.
  AppShellController? _shell;

  @override
  void initState() {
    super.initState();
    _kenBurns = AnimationController(
      vsync: this,
      duration: Duration(seconds: HomePageSettings.heroRotateSeconds.value),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = AppShellScope.of(context);
    if (!identical(controller, _shell)) {
      _shell?.current.removeListener(_onShellSlotChanged);
      _shell = controller;
      _shell?.current.addListener(_onShellSlotChanged);
    }
    _onShellSlotChanged();
  }

  /// Runs the drift only while Home is the slot on screen.
  ///
  /// The shell's `IndexedStack` already mutes tickers for hidden slots; this is
  /// the observable that actually says "nobody is looking at this", and it
  /// costs one listener. A completed drift parks at its end value rather than
  /// restarting on every rebuild.
  void _onShellSlotChanged() {
    if (!mounted) return;
    // The platform reduced-motion request parks the drift: a still hero is
    // the calm answer, and the crossfade between slides already jumps (see
    // `_HeroBannerState._reducedMotion`).
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    // A large surface parks it too: the drift repaints the band every frame
    // for the whole slide, and above the surface budget that is frames the
    // window cannot spare (see [SurfaceBudget]).
    if (reduceMotion || !SurfaceBudget.allowsAmbientMotion(context)) {
      _kenBurns.stop();
      return;
    }
    final atHome = _shell == null || _shell!.current.value == ShellSlot.home;
    if (atHome) {
      if (!_kenBurns.isAnimating && !_kenBurns.isCompleted) _kenBurns.forward();
    } else {
      _kenBurns.stop();
    }
  }

  @override
  void dispose() {
    _shell?.current.removeListener(_onShellSlotChanged);
    _kenBurns.dispose();
    super.dispose();
  }

  void _openDetails(BuildContext context) {
    Navigator.push(
      context,
      FadeThroughRoute(page: DetailsPage(movie: widget.movie)),
    );
  }

  /// Play: with quick play on, a loaded single movie goes straight to the
  /// player, which picks the source. Anything else opens details as before.
  void _play(BuildContext context) {
    final detail = widget.detail;
    final single =
        detail != null &&
        widget.movie.type == 'movie' &&
        detail.type == 'movie' &&
        !detail.isCollection;
    if (!QuickPlaySettings.enabled.value || !single) {
      _openDetails(context);
      return;
    }
    Navigator.push(
      context,
      CinematicSlideRoute(
        page: WatchScreen(detail: detail, type: detail.type, quickPlay: true),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final movie = widget.movie;
    final detail = widget.detail;
    final bandHeight = widget.bandHeight;
    final isCompact = widget.screenWidth < 600;
    final tokens = context.tokens;
    final heroStyle = HomePageSettings.heroStyle.value;

    // What fits in the band, in the order the slide gives things up.
    //
    // The band is sized against the space the page actually has left after its
    // chrome and the rail below, which on a 540 dp television is 236 dp - far
    // less than this column's natural height, so a band bounded only from above
    // overflows. The column is bottom-aligned, so the title is what disappears:
    // the first version of that change shipped a hero with the poster's name
    // cut off by the top of the band.
    //
    // The name is therefore the one thing that is resized rather than dropped -
    // see `_titleShrinkBudget`. The block is title, metadata line, actions and
    // nothing else, so there is no second thing left to give up.
    final shrinkTitle = bandHeight < _titleShrinkBudget;

    // Wide artwork, in the order the hero prefers it - see
    // [heroWideArtworkCandidates]. [HeroArtwork] walks the list past dead URLs
    // and past stills too small for the band ([HeroArtQuality]); a slide with
    // nothing sharp is dropped by the carousel rather than painted soft.
    final artwork = heroWideArtworkCandidates(
      detail?.background,
      movie.backdrop,
      movie.id,
    );
    final year = detail?.year ?? movie.year;
    final runtime = detail?.runtime;
    final rating = detail?.imdbRating;
    final genres = detail?.genres ?? const <String>[];
    final logo = detail?.logo;

    final formFactor = FormFactorService.of(context);
    final centred =
        widget.spotlight &&
        !widget.artworkFailed &&
        !isCompact &&
        (formFactor == FormFactor.medium || formFactor == FormFactor.expanded);
    final morph = ZplayMotion.of(context, ZplayMotion.heroMorph);
    final blockAlign = centred ? Alignment.bottomCenter : Alignment.bottomLeft;
    // One line of the block, gliding between the left edge and the centre.
    Widget line(Widget child) => AnimatedAlign(
      alignment: blockAlign,
      duration: morph,
      curve: ZplayMotion.emphasized,
      child: child,
    );

    // How far the artwork runs above the band, to the top of the page box.
    // Only the spotlight fill has art that reaches the window's top edge: its
    // band starts below the page's top inset and the art bleeds up under the
    // shell chrome to cover it. The framed hero does not bleed above its
    // picture - its frame sits below the chrome and the page shows around it.
    final bleedTop = centred ? homeTopInsetFor(context) : 0.0;

    // The shell's rail is painted over this band's start edge on a pointer tablet or desktop
    // (`AppShellScope.railInset`): the artwork and its scrims run under it to the window's edge,
    // and the content column is kept clear of it. Added to both sides, so the centred spotlight
    // block stays centred on the window rather than on the part of it beside the rail.
    final railInset = AppShellScope.railInsetOf(context);
    final baseInset = railInset + ZplaySpacing.s48;
    // The frame already clears the rail and the window edges. Subtracting its
    // edges from the inset keeps the text at the same window x as the unframed
    // band when framed, and leaves it symmetric around the window in the
    // spotlight (where the frame is zero).
    final contentLeft = isCompact
        ? ZplaySpacing.s20
        : math.max(0.0, baseInset - widget.frame.left);
    final contentRight = isCompact
        ? ZplaySpacing.s20
        : math.max(0.0, baseInset - widget.frame.right);
    // The column grows into the room the band has, up to 680 dp, so Play,
    // More Info, Trailer, Add and the sound control stay one row and the block
    // does not jump when the sound control appears.
    final contentWidth = math.max(
      0.0,
      widget.screenWidth - 2 * (ZplaySpacing.s48 + railInset),
    );
    final textMaxWidth = isCompact
        ? double.infinity
        : math.min(680.0, contentWidth);

    return Stack(
      fit: StackFit.expand,
      // Unclipped, for the same reason the carousel's own stack is: the art
      // above the band is overflow by design.
      clipBehavior: Clip.none,
      children: [
        // ── Background ──
        widget.artworkFailed
            ? DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [tokens.surface, tokens.bg],
                  ),
                ),
              )
            : ColoredBox(color: tokens.bg),
        if (artwork.isNotEmpty)
          Positioned(
            left: 0,
            right: 0,
            top: -bleedTop,
            bottom: 0,
            child: ClipRect(
              child: AnimatedBuilder(
                // The drift rebuilds only this transform; the image below is
                // the `child`, so it is built once and never rebuilt per tick.
                animation: _kenBurns,
                child: HeroArtwork(
                  candidates: artwork,
                  onActiveUrlChanged: widget.onArtworkChanged,
                  onRejected: widget.onArtworkRejected,
                  onUnavailable: widget.onArtworkUnavailable,
                ),
                builder: (context, child) => Transform.scale(
                  // 1.0 -> 1.06 across the slide's lifetime. The `ClipRect`
                  // above is the crop the zoom happens inside, so the drift
                  // never paints past the art's own region.
                  scale: 1.0 + 0.06 * _kenBurns.value,
                  child: child,
                ),
              ),
            ),
          ),

        // The trailer preview, in the band's own rectangle.
        //
        // It sits above the artwork and below the scrims, so the video is
        // dimmed and faded exactly as the still was - the text keeps its
        // contrast over a moving picture the same way it had it over a
        // still - and below the content column, so the title and the action
        // row stay on top of it and remain clickable.
        //
        // The band is wide and short, so the preview asks for the cover: a
        // YouTube embed letterboxes itself inside whatever box it is given,
        // which in a band this shape means black bars down the sides. The
        // cover scales the video to fill the band and crops the overflow.
        //
        // **The gate is always in the tree**, and the hover is what it
        // reads. Building it only while the pointer was over the band
        // meant the carousel's own rebuild - which happens whenever the
        // pointer enters or leaves - tore the element down and built a new
        // one, and the new one was disposed while it was still starting its
        // WebView. The video therefore never appeared: the mount finished
        // into a widget that was already gone.
        Positioned(
          left: 0,
          right: 0,
          top: -bleedTop,
          bottom: 0,
          child: ClipRect(
            child: TrailerPreviewGate(
              key: _previewKey,
              hovered: widget.hovered,
              trailerKey: movie.trailerKey,
              resolveTrailerKey: () => TrailerResolver.resolve(movie),
              cover: true,
              onSoundChanged: (muted) {
                if (!mounted) return;
                setState(() => _muted = muted);
              },
              onPreviewUp: (up) {
                if (!mounted) return;
                setState(() => _previewUp = up);
              },
            ),
          ),
        ),

        // The scrims: a dark foot for the words, a left fade behind left-aligned
        // text, a top shade over the spotlight fill and a soft pool under
        // centred text. Always black - even on a light app, the words on the
        // artwork are white - so the framed hero dissolves into its picture
        // rather than into a page colour.
        //
        // **They cover the artwork, not the band.** In the spotlight fill the
        // art runs `bleedTop` above the band's top so it reaches the window's
        // edge (see above); filling from `-bleedTop` makes the ramp continuous
        // and puts the top shade where the chrome actually is. In the framed
        // hero `bleedTop` is zero and they cover the picture exactly.
        //
        // Baked, not live gradients - see [BakedGradient]: a full-band
        // gradient froze scrolling on large Linux windows.
        // VyseTV (GPL-3.0, Ayman): _Scrims values (da788f5).
        Positioned(
          top: -bleedTop,
          left: 0,
          right: 0,
          bottom: 0,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: centred ? 1.0 : 0.0),
            duration: morph,
            curve: ZplayMotion.emphasized,
            builder: (context, t, _) => Stack(
              fit: StackFit.expand,
              children: [
                // Dark foot for the words; stops run top -> bottom.
                BakedGradient(
                  axis: Axis.vertical,
                  gradient: LinearGradient(
                    stops: [0.0, 0.42, 1 - (0.24 + 0.04 * t), 1.0],
                    colors: [
                      Colors.black.withValues(alpha: 0.0),
                      Colors.black.withValues(alpha: 0.0),
                      Colors.black.withValues(alpha: 0.5 + 0.1 * t),
                      Colors.black.withValues(alpha: 0.8 + 0.16 * t),
                    ],
                  ),
                ),
                // Top shade so window controls and the rail logo stay readable.
                if (t > 0)
                  BakedGradient(
                    axis: Axis.vertical,
                    gradient: LinearGradient(
                      stops: const [0.0, 0.22, 1.0],
                      colors: [
                        Colors.black.withValues(alpha: 0.45 * t),
                        Colors.black.withValues(alpha: 0.0),
                        Colors.black.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                // Left fade behind left-aligned text; fades out in spotlight.
                if (t < 1)
                  BakedGradient(
                    key: const Key('hero-left-scrim'),
                    axis: Axis.horizontal,
                    gradient: LinearGradient(
                      stops: const [0.0, 0.32, 0.6, 1.0],
                      colors: [
                        Colors.black.withValues(alpha: 0.5 * (1 - t)),
                        Colors.black.withValues(alpha: 0.26 * (1 - t)),
                        Colors.black.withValues(alpha: 0.0),
                        Colors.black.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                // Bounded rather than full-band: it is a live radial shader,
                // and full-window gradient shaders are what [BakedGradient]
                // exists to avoid.
                if (t > 0)
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: IgnorePointer(
                      child: RepaintBoundary(
                        child: SizedBox(
                          key: const Key('hero-centre-pool'),
                          width: math.min(widget.screenWidth, 1100.0),
                          height: math.min(bandHeight * 0.75, 620.0),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: const Alignment(0, 0.5),
                                radius: 0.9,
                                colors: [
                                  Colors.black.withValues(alpha: 0.55 * t),
                                  Colors.black.withValues(alpha: 0.0),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),

        // A faint wash at the rail's edge, so its glyphs stay legible over a bright frame once the
        // left scrim has faded out for the centred spotlight block. Only where the rail is over
        // the band at all.
        if (railInset > 0)
          PositionedDirectional(
            key: const Key('hero-rail-scrim'),
            top: -bleedTop,
            bottom: 0,
            start: 0,
            width: railInset * 1.5,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: AlignmentDirectional.centerStart,
                    end: AlignmentDirectional.centerEnd,
                    colors: [
                      Colors.black.withValues(alpha: 0.25),
                      Colors.black.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),

        // ── Content overlay ──
        //
        // The column steps back while the trailer is playing.
        //
        // The preview is the *picture* the user asked for by resting on the
        // hero, and the title, the metadata and the pills are the chrome
        // around it. A moving picture under a full-strength title and three
        // bright pills is neither the picture nor the chrome: the eye has
        // nowhere to rest, and the words are unreadable over whatever frame
        // happens to be there.
        //
        // The dimming is a fade, not a hidden layer: the title and the pills
        // stay legible enough to be found, and the remote can still reach
        // them - a control that vanished while the user was looking at it
        // would be a control that disappeared from the traversal order.
        Positioned(
          left: contentLeft,
          right: contentRight,
          bottom: isCompact
              ? (heroStyle == HeroStyle.minimalist
                    ? ZplaySpacing.s16
                    : ZplaySpacing.s32)
              : (heroStyle == HeroStyle.minimalist
                    ? ZplaySpacing.s24
                    : ZplaySpacing.s48),
          // The left and right insets are equal, so bottom-centre in here is
          // the window's centre line; the glide is this alignment alone.
          child: AnimatedAlign(
            alignment: blockAlign,
            duration: morph,
            curve: ZplayMotion.emphasized,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: isCompact ? double.infinity : textMaxWidth,
              ),
              // The column dims while the trailer plays, so the picture is
              // the thing the user is looking at. The controls stay in the
              // tree and stay reachable - only their weight changes.
              child: AnimatedOpacity(
                opacity: _previewUp ? 0.45 : 1.0,
                duration: ZplayMotion.base,
                curve: ZplayMotion.standard,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: textMaxWidth),
                        // Stretched, with each line gliding inside the full
                        // width: the block keeps one width in both layouts and
                        // only its lines move.
                        child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Title / clearlogo, and the block leads with it: the logo
                    // when the detail carries one, the plain name otherwise -
                    // never both. See `_HeroTitle`.
                    _HeroTitle(
                      centred: centred,
                      title: movie.name,
                      logoUrl: logo,
                      isCompact: isCompact || heroStyle == HeroStyle.minimalist,
                      // A short band gets the smaller title, so the name is never
                      // the thing that gets cut. The 46 px title is two lines of
                      // 54 dp; at 32 px it is one line of 38, which is the
                      // difference between the slide fitting and the name
                      // disappearing off the top of the band.
                      shrink: shrinkTitle,
                    ),

                    SizedBox(
                      height: heroStyle == HeroStyle.minimalist
                          ? ZplaySpacing.s8
                          : ZplaySpacing.s12,
                    ),

                    // One metadata line, in the reference's own order:
                    // match score, maturity, runtime, quality, year, genres.
                    //
                    // One line, never wrapped: the hero's column is bottom-aligned
                    // inside a band whose height is fixed at 236 dp on a
                    // television, so a second line here pushes the title off the
                    // top of the band. See `HeroMetaLine`.
                    line(HeroMetaLine(
                      terms: [
                        // Three genres, and the number is the one the genre
                        // chips used to show. It is also what keeps the line one
                        // line: `Action · Adventure · Thriller · Drama · Science
                        // Fiction · 2026 · 1h 47m` at `ZplayType.body` is
                        // roughly 320 dp, and the hero's own column is capped at
                        // 680 dp - so four or more genres still fit, and the cap
                        // is there for the narrow case rather than for the wide
                        // one. `HeroMetaLine` does not cap: only a surface knows
                        // how many of its own fields belong on the line.
                        ...genres
                            .map((g) => g.trim())
                            .where((g) => g.isNotEmpty)
                            .take(3),
                        if (year != null && year.trim().isNotEmpty) year.trim(),
                        if (runtime != null && runtime.trim().isNotEmpty)
                          runtime.trim(),
                      ],
                      // The IMDb score keeps its own badge: it is a number with a
                      // star, not a word in a sentence, and reading `8.6` between
                      // two interpuncts reads as a year.
                      leadingRating: rating,
                    )),

                    // The synopsis, two lines with a fade: the reference carries
                    // the pitch and the metadata line carries the facts. Dropped
                    // on the short band, where the name and the actions win.
                    if (heroStyle != HeroStyle.minimalist &&
                        !shrinkTitle &&
                        (detail?.description ?? '').trim().isNotEmpty) ...[
                      const SizedBox(height: ZplaySpacing.s8),
                      line(
                        _HeroSynopsis(
                          text: detail!.description!.trim(),
                          centred: centred,
                        ),
                      ),
                    ],

                    // Action buttons
                    SizedBox(
                      height: heroStyle == HeroStyle.minimalist
                          ? ZplaySpacing.s12
                          : (isCompact ? ZplaySpacing.s12 : ZplaySpacing.s16),
                    ),
                    // **The action row stands down when focus is not in the hero.**
                    //
                    // The first rail sits directly under the band, and on a
                    // television the focused card draws its expansion panel across
                    // this row and clips it - only the tail of "More Info" survived
                    // beside the panel, which reads as a rendering fault rather
                    // than as a control. Nothing hovers on a television, so a rail
                    // being used means the hero is not: the row fades out and the
                    // band becomes the title and the artwork behind the rail the
                    // user is actually on.
                    //
                    // Faded rather than removed, and the distinction is the whole
                    // of the behaviour. `Visibility`/`Offstage` would take the
                    // buttons out of the traversal graph along with the paint, and
                    // a remote that can no longer reach Play is a worse defect than
                    // a clipped label: the box they occupy is unchanged (so nothing
                    // moves when the ring arrives), they stay focusable, and focus
                    // landing on one brings it straight back. A pointer keeps them
                    // regardless - there is no ring there to say where focus is, and
                    // a hero with no actions reads as broken.
                    line(AnimatedOpacity(
                      opacity: widget.actionsYielded ? 0.0 : 1.0,
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : ZplayMotion.base,
                      curve: ZplayMotion.standard,
                      child: Wrap(
                        alignment: centred
                            ? WrapAlignment.center
                            : WrapAlignment.start,
                        // Three pills on a row that is not wide enough for them
                        // overflowed, and the stripes showed on every screen because
                        // an `IndexedStack` lays out all of its children. `Wrap` puts
                        // one on the next line instead, and the carousel reports the
                        // height its content actually took, so this only costs the
                        // rail below space where the row genuinely could not fit.
                        spacing: isCompact ? ZplaySpacing.s8 : ZplaySpacing.s12,
                        runSpacing: ZplaySpacing.s8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _HeroPressable(
                            child: Builder(
                              builder: (context) {
                                return PillButton(
                                  // A second autofocus on a television, deliberately.
                                  //
                                  // Removing this in favour of "the rail owns starting
                                  // focus" was tried and measured worse: with focus
                                  // starting on the rail the first directional press had
                                  // no dependable destination and landed on a node with
                                  // no ring drawn anywhere, so the arrow keys looked
                                  // simply dead. The rail's autofocus and this one do
                                  // contend, and which wins depends on mount order, but
                                  // having the hero's call to action focused is worth
                                  // that: it is the one control on the screen that says
                                  // what the page is for, and DOWN from it reaches the
                                  // first rail.
                                  //
                                  // The contention is not left as a surprise -
                                  // `_settleAtHeroCta` in the traversal test requests this
                                  // node explicitly rather than trusting which
                                  // autofocus won, so the test exercises the path a
                                  // user is actually on.
                                  // Television only: on a pointer device the
                                  // ring on a button nobody chose is noise.
                                  autofocus: FormFactorService.hasRemoteInput,
                                  focusNode: widget.playFocusNode,
                                  label: 'Play',
                                  icon: Icons.play_arrow_rounded,
                                  onPressed: () => _play(context),
                                );
                              },
                            ),
                          ),
                          _HeroPressable(
                            child: Builder(
                              builder: (context) {
                                return PillButton(
                                  label: 'More Info',
                                  icon: Icons.info_outline_rounded,
                                  variant: PillVariant.secondary,
                                  onPressed: () => _openDetails(context),
                                );
                              },
                            ),
                          ),
                          // The trailer control, only where there is a trailer.
                          //
                          // TMDb hands back a YouTube *key*, not a playable file, and
                          // nothing in this app can play a youtube.com watch URL - so
                          // the key goes to the trailer modal, which embeds it. It is
                          // an affordance, not a second hero: same pill height as the
                          // two beside it, and it only appears when a key exists.
                          if (movie.trailerKey != null &&
                              movie.trailerKey!.isNotEmpty)
                            _HeroPressable(
                              child: Builder(
                                builder: (context) => _TrailerButton(
                                  trailerKey: movie.trailerKey!,
                                  title: movie.name,
                                ),
                              ),
                            ),
                          // Last of the actions, before the sound control: Right
                          // from More Info (or Trailer) reaches it.
                          _HeroPressable(child: _AddToListButton(movie: movie)),
                          // The sound control, in the row with the actions it
                          // belongs to.
                          //
                          // It is here rather than floating over the picture
                          // because the hero's own layers are painted above
                          // the preview: a button drawn over the video would
                          // render *under* them and the click would never
                          // reach it. In the row it is at the same level as
                          // Play and Trailer, which is where a control the
                          // user can press belongs.
                          //
                          // It appears once the preview is up, which is not the
                          // same as the title carrying a key: a title whose key
                          // was resolved on demand has a preview and no pill,
                          // and the control has to be there for it.
                          if (_previewUp)
                            _HeroPressable(
                              child: Builder(
                                builder: (context) => TrailerMuteButton(
                                  muted: _muted,
                                  onPressed: _toggleSound,
                                ),
                              ),
                            ),
                        ],
                      ),
                    )),
                  ],
                ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),

        // ── Maturity badge ──
        //
        // Pinned to the right edge like the reference: a hairline box reading
        // the certification where one exists, the type word otherwise. Painted
        // over the scrim on the dots row, so it never collides with the
        // content column's width cap.
        //
        // **Inset by the safe area, not pinned to the window edge.** At
        // `right: 0` this box landed in the last ten dp of a 960 dp canvas -
        // inside a television's 5% overscan, on the very pixels a panel is most
        // likely not to show, and the earlier "right edge like the reference"
        // reading of it put the only media-type label in the app somewhere a
        // ten-foot user may never see. The inset is the content column's own
        // (`ZplaySpacing.s48`, exactly 5% of the television canvas), which is
        // still far outside the 560 dp column above it, so a long title still
        // cannot reach this box.
        if (heroStyle != HeroStyle.minimalist)
          Positioned(
            right: ZplaySpacing.s48,
            bottom: ZplaySpacing.s12,
            child: _HeroMaturityBadge(
              certification: null,
              mediaType: movie.type,
            ),
          ),
      ],
    );
  }
}

/// Opens a hero title's trailer in the app's own modal.
///
/// TMDb resolves a trailer to a YouTube video *key*, and neither Media3 nor
/// mpv can play a `youtube.com/watch` URL - there is no extractor in this app and
/// no dependency that would provide one. So the key goes to [TrailerModal],
/// which embeds it in a webview; where this build has no webview to embed it in,
/// the modal hands the key to YouTube, which is what this button used to do
/// itself.
///
/// A third [PillButton] rather than a Material one, so the row is three pills
/// of one height and one shape rather than two pills beside an outlined
/// rectangle. `ActivateIntent` - which is what the remote's centre key sends -
/// comes from [FocusableCard] inside it.
class _TrailerButton extends StatelessWidget {
  final String trailerKey;

  /// The title the trailer belongs to, so the modal can state what it is
  /// playing.
  final String? title;

  const _TrailerButton({required this.trailerKey, this.title});

  @override
  Widget build(BuildContext context) {
    return PillButton(
      label: 'Trailer',
      icon: Icons.play_circle_outline_rounded,
      variant: PillVariant.secondary,
      onPressed: () =>
          TrailerModal.show(context, trailerKey: trailerKey, title: title),
    );
  }
}

/// Icon-only add/remove toggle for the title on My List.
///
/// Rebuilt from [MyListService.items], so the glyph follows the list however
/// it changed (this button, the details page, a sync).
class _AddToListButton extends StatelessWidget {
  final Movie movie;

  const _AddToListButton({required this.movie});

  @override
  Widget build(BuildContext context) {
    final item = MyListItem.fromMovie(
      id: movie.id,
      name: movie.name,
      poster: movie.poster,
      year: movie.year,
      type: movie.type,
    );
    return ValueListenableBuilder<List<MyListItem>>(
      valueListenable: MyListService.items,
      builder: (context, items, _) {
        final inList = MyListService.isInList(item);
        return PillButton(
          label: inList ? 'Remove from My List' : 'Add to My List',
          icon: inList ? Icons.check_rounded : Icons.add_rounded,
          variant: PillVariant.secondary,
          iconOnly: true,
          onPressed: () => MyListService.toggle(item),
        );
      },
    );
  }
}

/// The hero's press feedback: a 0.98 scale while the pointer is down.
///
/// `PillButton` deliberately keeps its own box identical in every state so
/// focus arriving cannot shift the layout (see its doc). The press still
/// needs an answer, so it comes from the wrapper instead: a `Listener` above
/// the pill's own tap recognizer brackets the same gesture, and the
/// `AnimatedScale` answers it. The the focus ring the pill draws is
/// untouched. No-op under reduced motion: the ring alone carries the state.
class _HeroPressable extends StatelessWidget {
  final Widget child;

  const _HeroPressable({required this.child});

  @override
  Widget build(BuildContext context) {
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduceMotion) return child;
    return _HeroPressScale(child: child);
  }
}

/// Watches the pointer above the pill and scales while it is down.
///
/// Split from [_HeroPressable] so the reduced-motion branch above stays a
/// pure build choice: this widget owns the press state, and a rebuild from
/// the carousel's timer never clears a press mid-gesture because the state
/// lives here rather than in the slide.
class _HeroPressScale extends StatefulWidget {
  final Widget child;

  const _HeroPressScale({required this.child});

  @override
  State<_HeroPressScale> createState() => _HeroPressScaleState();
}

class _HeroPressScaleState extends State<_HeroPressScale> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => setState(() => _pressed = true),
      onPointerUp: (_) => setState(() => _pressed = false),
      onPointerCancel: (_) => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? 0.98 : 1.0,
        duration: ZplayMotion.fast,
        curve: ZplayMotion.standard,
        child: widget.child,
      ),
    );
  }
}

/// The hero's two-line synopsis with a soft fade at its tail.
///
/// The pitch the reference carries under its metadata: two lines, never more,
/// in `textEmphasis` over the left scrim. `ShaderMask` fades the second
/// line's tail so a truncated sentence reads as fading rather than cut. Kept
/// out of the compact band (see the call site): the name and the actions win
/// there.
class _HeroSynopsis extends StatelessWidget {
  final String text;
  final bool centred;

  const _HeroSynopsis({required this.text, this.centred = false});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return ShaderMask(
      shaderCallback: (bounds) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: [0.0, 0.62, 1.0],
        colors: [Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0x00FFFFFF)],
      ).createShader(bounds),
      blendMode: BlendMode.dstIn,
      child: Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: centred ? TextAlign.center : TextAlign.start,
        style: ZplayType.body.toStyle(color: tokens.textEmphasis),
      ),
    );
  }
}

/// The reference's right-edge maturity box: a hairline frame with a short
/// label, parked outside the content column so long titles never reach it.
///
/// There is no certification in the catalog to show (see the call site), so
/// the box reads the media kind: series and anime land on a TV word, movies
/// on a film word. One accent, so the box is a hairline in `borderStrong`
/// over the scrim rather than a second colored chip.
class _HeroMaturityBadge extends StatelessWidget {
  final String? certification;
  final String mediaType;

  const _HeroMaturityBadge({this.certification, required this.mediaType});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final label = (certification != null && certification!.trim().isNotEmpty)
        ? certification!.trim()
        : (mediaType == 'series' || mediaType == 'anime' ? 'TV' : 'Film');
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: ZplaySpacing.s12,
        vertical: ZplaySpacing.s4,
      ),
      decoration: BoxDecoration(
        color: tokens.bg.withValues(alpha: 0.45),
        border: Border(left: BorderSide(color: tokens.borderStrong, width: 2)),
      ),
      child: Text(
        label,
        style: ZplayType.caption.toStyle(color: tokens.textEmphasis),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Hero Title — the clearlogo when it decodes, the plain title the rest of the
// time. One or the other, never both: see `_HeroLogoSlot` for why that has to
// be decided above the image widget.
// ─────────────────────────────────────────────────────────────────────────────
class _HeroTitle extends StatelessWidget {
  final String title;
  final String? logoUrl;
  final bool isCompact;

  /// One step down from the full display size, for a band too short to hold the
  /// rest of the slide. The name is the one thing a hero cannot lose, so it is
  /// what gives way in size rather than in existence.
  final bool shrink;

  const _HeroTitle({
    required this.title,
    required this.logoUrl,
    required this.isCompact,
    this.shrink = false,
    this.centred = false,
  });

  /// Spotlight: the name glides to the centre line and centres its lines.
  final bool centred;

  /// Either the title as text or the title's own logo - **never both at once.**
  ///
  /// The text is this widget's resting state and the logo replaces it. Which one
  /// is showing is owned here, because a `CachedNetworkImage` cannot express
  /// "show me the text *instead of* the image once the image is on screen": its
  /// `placeholder` is drawn *while* loading and its `errorWidget` only on a
  /// failure, so passing the text to both leaves the framework choosing, and a
  /// logo that loads leaves nothing in this widget able to take the text back
  /// off the screen.
  @override
  Widget build(BuildContext context) {
    // A shrunk title is one line at 32 px rather than two at 46, which is what
    // lets the name survive in a band that cannot hold the full column.
    final small = isCompact || shrink;
    final maxHeight = small ? 76.0 : 118.0;
    final textStyle = ZplayType.display
        .copyWith(size: small ? 32 : 46)
        .toStyle(color: context.tokens.textPrimary);

    final titleText = Text(
      title,
      maxLines: small ? 1 : 2,
      overflow: TextOverflow.ellipsis,
      textAlign: centred ? TextAlign.center : TextAlign.start,
      style: textStyle,
    );

    // The logo is a *slot*, filled or not - never both filled and not.
    final logoSlot = _HeroLogoSlot(
      logoUrl: logoUrl,
      fallback: titleText,
      centred: centred,
    );

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: AnimatedAlign(
        alignment: centred ? Alignment.bottomCenter : Alignment.bottomLeft,
        duration: ZplayMotion.of(context, ZplayMotion.heroMorph),
        curve: ZplayMotion.emphasized,
        child: logoUrl == null || logoUrl!.isEmpty ? titleText : logoSlot,
      ),
    );
  }
}

/// Holds the text title until a logo has actually decoded, then shows the logo
/// alone.
///
/// This exists because of how `cached_network_image` composes its slots, which is
/// the whole of the double-rendered-title report. With a `placeholder` set, the
/// package passes the placeholder to `OctoImage` as `placeholderBuilder`, and
/// `OctoImage` wires that into `Image.frameBuilder`. On the frame where the
/// image completes, octo_image's frame builder does **not** return the image
/// alone - it returns a `Stack`:
///
/// ```dart
/// return _stack(
///   _image(context, child),   // the logo, fading in
///   _placeholder(context),    // the text, fading out over fadeOutDuration
/// );
/// ```
///
/// with `fadeOutDuration` defaulting to a full second. The text is therefore
/// still in the tree, still painting at decreasing opacity, for that second
/// after the logo is already on screen - and for the whole of that second the
/// clear logo's white wordmark sits *inside* the text of the same title, which
/// is exactly the "title drawn twice, boxy outline on top of the other" that was
/// reported. The text then disappears on its own, so the fault was visible for
/// about a second and never on a static screenshot.
///
/// Nothing in that package can suppress the crossfade: `fadeOutDuration` and
/// `fadeOutCurve` are the only handles and both are the transition, not the
/// removal - `FadeWidget` collapses to `SizedBox.shrink()` on completion, not at
/// the start. So the decision is taken above the image instead: this widget
/// builds the text, and swaps it for the image once the image is ready.
class _HeroLogoSlot extends StatefulWidget {
  final String? logoUrl;

  /// Drawn for the whole of loading, and kept for good if the logo never
  /// arrives.
  final Widget fallback;

  const _HeroLogoSlot({
    required this.logoUrl,
    required this.fallback,
    this.centred = false,
  });

  /// Spotlight: the wordmark sits on the centre line of its box.
  final bool centred;

  @override
  State<_HeroLogoSlot> createState() => _HeroLogoSlotState();
}

class _HeroLogoSlotState extends State<_HeroLogoSlot> {
  /// Built once per URL rather than per build: the provider holds the decoded
  /// frame, so re-creating it on every rebuild of the rotating carousel would
  /// re-resolve a logo that is already in memory.
  ImageProvider? _provider;

  /// Set once the logo has failed, so a dead URL stops costing a request on
  /// every rebuild. The band rebuilds several times a minute while it rotates.
  bool _failed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _provider ??= _providerFor(widget.logoUrl);
  }

  @override
  void didUpdateWidget(covariant _HeroLogoSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.logoUrl != widget.logoUrl) {
      _provider = _providerFor(widget.logoUrl);
      _failed = false;
    }
  }

  /// 512 physical pixels, matching the `memCacheWidth` the logo used to be
  /// fetched at: a clear logo is a wordmark, so the decode is small.
  ///
  /// `maxWidth`, not `memCacheWidth` - the widget spells the bound the second
  /// way and hands it to its own provider, which spells it the first. The
  /// provider is what this widget needs, because it is what has to be resolved
  /// *outside* the build for the text to be swapped out rather than stacked
  /// under the logo.
  static ImageProvider? _providerFor(String? url) {
    if (url == null || url.isEmpty) return null;
    return CachedNetworkImageProvider(
      url,
      cacheManager: AppImageCache.manager,
      maxWidth: 512,
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = _provider;
    if (provider == null || _failed) return widget.fallback;

    return Image(
      image: provider,
      fit: BoxFit.contain,
      alignment: widget.centred
          ? Alignment.bottomCenter
          : Alignment.bottomLeft,
      filterQuality: FilterQuality.medium,
      // The only line here that decides what is on screen. Until a frame has
      // decoded the text is the whole answer; the moment one exists the text is
      // not in the tree at all. There is no frame on which both are painted,
      // which is what `placeholder` + octo_image's `Stack` could not promise.
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (frame == null && !wasSynchronouslyLoaded) return widget.fallback;
        // `wasSynchronouslyLoaded` is a disk-cache hit: the frame is already
        // decoded, so the logo replaces the text on this very frame.
        return child;
      },
      errorBuilder: (context, error, stackTrace) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _failed) return;
          setState(() => _failed = true);
        });
        return widget.fallback;
      },
    );
  }
}
