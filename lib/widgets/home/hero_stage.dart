// Staging adapted from VyseTV (GPL-3.0, Ayman)
import 'package:flutter/material.dart';

import '../../services/theme/design_tokens.dart';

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
      duration: ZplayMotion.heroFadeFor(context),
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
