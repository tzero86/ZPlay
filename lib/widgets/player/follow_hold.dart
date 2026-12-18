// Adapted from VyseTV (GPL-3.0, Ayman): lib/widgets/follow_hold.dart
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart' show KeyUpEvent;
import 'package:flutter/widgets.dart';

/// For a list that follows something by itself (the subtitle line being spoken): tells when the
/// person has taken it into their own hands, so whatever follows leaves it where they put it.
///
/// Wrap the list in [watch]. A finger, a wheel or a trackpad scrolling it, or a key pressed with
/// focus on one of its lines (a remote moving down the rows), is a touch; for [hold] after the
/// last one [held] is true. The follower checks [held] before it moves the list, and [onResume]
/// says when the hold has run out so it can pick up again.
class FollowHold {
  FollowHold({this.hold = const Duration(seconds: 5), this.onResume});

  final Duration hold;
  final VoidCallback? onResume;
  DateTime? _until;
  Timer? _timer;

  bool get held {
    final until = _until;
    return until != null && clock.now().isBefore(until);
  }

  void touched() {
    _until = clock.now().add(hold);
    _timer?.cancel();
    _timer = Timer(hold, () {
      _timer = null;
      onResume?.call();
    });
  }

  /// Following starts again at once.
  void release() {
    _until = null;
    _timer?.cancel();
    _timer = null;
  }

  void dispose() => release();

  Widget watch({required Widget child}) => NotificationListener<UserScrollNotification>(
    onNotification: (n) {
      // (idle is the list coming to rest, also after it was moved for them)
      if (n.direction != ScrollDirection.idle) touched();
      return false;
    },
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is! KeyUpEvent) touched();
        return KeyEventResult.ignored;
      },
      child: child,
    ),
  );
}
