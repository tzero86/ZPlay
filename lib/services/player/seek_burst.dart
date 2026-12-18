// Adapted from VyseTV (GPL-3.0, Ayman): lib/screens/player/seek_burst.dart.
//
// A run of skips as the video engine gets it. Ten taps on a skip button, or a TV remote's Right
// held down (about thirty key repeats a second), used to be ten or more exact seeks: each one
// flushes the decoder and cancels the piece being fetched, and testers got a black screen. The
// bar follows every press at once; the engine gets one seek, to where the presses ended, once
// they pause. The first press of a run still goes at once, so a single skip is as quick as before.
import 'dart:async';

/// Hands the engine one seek at a time, the newest target winning.
///
/// - A press while nothing is moving goes to the engine at once.
/// - Presses that follow while that seek is still on its way, or within [quiet] of the press
///   before, only move the target.
/// - Once the presses have paused for [quiet], and the seek before has landed ([landed], or
///   [positionAt] near it) or [settleCap] has gone by, the newest target goes, once.
class SeekBurst {
  SeekBurst(
    this._send, {
    this.quiet = const Duration(milliseconds: 500),
    this.settleCap = const Duration(seconds: 2),
    this.arrival = const Duration(milliseconds: 1500),
  });

  final void Function(Duration to) _send;

  /// How long the presses must pause before the target they ended on goes.
  final Duration quiet;

  /// How long a seek may take to land before the next one goes anyway.
  final Duration settleCap;

  /// How near the target the playhead must be for a seek to count as landed.
  final Duration arrival;

  Duration? _pending; // where the presses are now, not yet handed over
  Duration? _sent; // the last target handed over
  bool _inFlight = false; // handed over and not landed yet
  Timer? _pressing; // runs for [quiet] after each press
  Timer? _landing; // runs for [settleCap] after each seek handed over

  /// Where the presses have got to: the newest target while a run is under way (the base the
  /// next relative skip adds to), null when nothing moves.
  Duration? get target {
    if (_pending != null) return _pending;
    return _inFlight || _pressing != null ? _sent : null;
  }

  /// A seek to [to] is asked for (a skip, a key, the bar, a chapter).
  void request(Duration to) {
    final calm = !_inFlight && _pending == null && _pressing == null;
    _pressing?.cancel();
    _pressing = Timer(quiet, () {
      _pressing = null;
      _check();
    });
    if (calm) return _go(to);
    _pending = to;
  }

  /// The engine has shown its first frame since the last seek it was handed.
  void landed() {
    if (!_inFlight) return;
    _inFlight = false;
    _landing?.cancel();
    _landing = null;
    _check();
  }

  /// The playhead is at [position]: near the seek in flight, that seek has landed.
  void positionAt(Duration position) {
    final sent = _sent;
    if (!_inFlight || sent == null) return;
    if ((position - sent).abs() <= arrival) landed();
  }

  /// A new video, or the page is going: nothing waits any more.
  void cancel() {
    _pressing?.cancel();
    _landing?.cancel();
    _pressing = _landing = null;
    _pending = _sent = null;
    _inFlight = false;
  }

  void _check() {
    final to = _pending;
    if (to == null || _pressing != null || _inFlight) return;
    _pending = null;
    // (the presses came back to where the engine already went)
    if (to == _sent) return;
    _go(to);
  }

  void _go(Duration to) {
    _inFlight = true;
    _sent = to;
    _landing?.cancel();
    _landing = Timer(settleCap, () {
      _landing = null;
      _inFlight = false;
      _check();
    });
    _send(to);
  }
}
