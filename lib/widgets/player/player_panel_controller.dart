import 'package:flutter/widgets.dart';

import 'player_panel.dart';

/// Which side-panel tab is open, and the control to hand focus back to when it
/// closes. One of these replaces the screen's per-menu booleans.
class PlayerPanelController extends ChangeNotifier {
  PlayerPanelTab? _tab;
  FocusNode? _opener;

  /// The Episodes tab's chosen season; it outlives the pane that shows it, so
  /// sliding away from Episodes and back keeps the place.
  int? episodesSeason;

  PlayerPanelTab? get tab => _tab;
  bool get isOpen => _tab != null;

  /// Set by a pane that holds a sub-view, so Back leaves that first.
  VoidCallback? backClaim;

  /// Gives Back to the pane's sub-view if it claimed it; false when nothing did.
  bool handleBack() {
    final claim = backClaim;
    if (claim == null) return false;
    claim();
    return true;
  }

  /// The node [takeOpener] would return, without clearing it.
  FocusNode? get opener => _opener;

  /// Opens [tab]. [opener] is the control to return focus to; with none given
  /// it is whatever holds primary focus now.
  void open(PlayerPanelTab tab, {FocusNode? opener}) {
    // Opening again while open (focus is inside the panel now) keeps the first opener.
    _opener = opener ?? (isOpen ? _opener : FocusManager.instance.primaryFocus);
    _tab = tab;
    notifyListeners();
  }

  /// Switches tab while open. The opener is untouched.
  void select(PlayerPanelTab tab) {
    if (_tab == null || _tab == tab) return;
    // The outgoing pane's claim must not catch Back during its slide-out.
    backClaim = null;
    _tab = tab;
    notifyListeners();
  }

  /// Closes the panel. The opener stays until [takeOpener] claims it.
  void close() {
    if (_tab == null) return;
    backClaim = null;
    _tab = null;
    notifyListeners();
  }

  /// The node captured at open; clears it.
  FocusNode? takeOpener() {
    final node = _opener;
    _opener = null;
    return node;
  }
}

/// The first of [candidates] that can take focus now: still attached and
/// focusable. Where focus goes back to when the panel closes (its opener, then
/// the dock tool for the tab), so a control that is gone is skipped.
FocusNode? firstFocusable(Iterable<FocusNode?> candidates) {
  for (final n in candidates) {
    if (n != null && n.context != null && n.canRequestFocus) return n;
  }
  return null;
}
