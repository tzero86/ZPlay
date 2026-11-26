// Adapted from VyseTV (GPL-3.0, Ayman): lib/screens/player/player_page.dart
// (_fade). Quick to appear, slower to go, on ZPlay's motion tokens.
import 'package:flutter/widgets.dart';

import '../../services/theme/design_tokens.dart';

/// The screen edge a chrome block is anchored to; it slides toward that edge
/// as it hides.
enum PlayerChromeEdge { top, bottom }

/// Fades and nudges a player chrome block in and out. Pointers are refused the
/// moment it starts hiding. Under reduced motion it switches in one frame and
/// does not slide.
class PlayerChromeFade extends StatelessWidget {
  const PlayerChromeFade({
    super.key,
    required this.visible,
    required this.edge,
    required this.child,
  });

  final bool visible;
  final PlayerChromeEdge edge;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = ZplayMotion.of(
      context,
      visible ? ZplayMotion.fast : ZplayMotion.slow,
    );
    final curve = visible ? ZplayMotion.standard : ZplayMotion.accelerate;
    final hiddenOffset = edge == PlayerChromeEdge.top
        ? const Offset(0, -0.06)
        : const Offset(0, 0.06);
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedSlide(
        offset: visible || reduced ? Offset.zero : hiddenOffset,
        duration: duration,
        curve: curve,
        child: AnimatedOpacity(
          opacity: visible ? 1.0 : 0.0,
          duration: duration,
          curve: curve,
          child: RepaintBoundary(child: child),
        ),
      ),
    );
  }
}
