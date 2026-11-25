// ZPlay addition: how the app mounts the ported D-pad layer (VyseTV, GPL-3.0, Ayman).
import 'package:flutter/widgets.dart';

import 'dpad_root.dart';

/// `MaterialApp.builder` that puts [DpadRoot] above every route. Back that nothing on top
/// closed by itself goes to the root navigator's `maybePop`, so the shell's own pop policy
/// (slot to Home, then the exit window) applies. Wrap the `MaterialApp` in an
/// `InputModeTracker`.
TransitionBuilder dpadBuilder(GlobalKey<NavigatorState> navigatorKey, {TransitionBuilder? inner}) {
  return (context, child) {
    final app = inner != null ? inner(context, child) : (child ?? const SizedBox.shrink());
    return DpadRoot(onBack: () => navigatorKey.currentState?.maybePop(), child: app);
  };
}
