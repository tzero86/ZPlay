// Staging adapted from VyseTV (GPL-3.0, Ayman)
import 'package:flutter/material.dart';

import '../../services/layout/surface_budget.dart';

/// Timing shared by every layer of the home hero so a slide change reads as
/// one gesture.
abstract final class HeroStaging {
  static const Duration morph = Duration(milliseconds: 720);
  static const Duration backdropFade = Duration(milliseconds: 1000);
  static const Duration backdropFadeStill = Duration(milliseconds: 500);
  static const Duration poster = Duration(milliseconds: 600);
  static const Duration text = Duration(milliseconds: 520);
  static const Curve curve = Curves.easeInOutCubic;

  static Duration backdropFor(BuildContext c) {
    if (MediaQuery.disableAnimationsOf(c)) return Duration.zero;
    return SurfaceBudget.allowsAmbientMotion(c) ? backdropFade : backdropFadeStill;
  }
}

/// Cross-fades between hero slides; the old slide stays until the fade ends.
class HeroSlideStage extends StatelessWidget {
  const HeroSlideStage({
    super.key,
    required this.slideKey,
    required this.child,
  });

  final Object slideKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: HeroStaging.backdropFor(context),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      layoutBuilder: (current, previous) => Stack(
        fit: StackFit.expand,
        children: [...previous, ?current],
      ),
      child: KeyedSubtree(key: ValueKey(slideKey), child: child),
    );
  }
}
