import 'package:flutter/material.dart';

import '../../services/theme/design_tokens.dart';

/// The visor: VyseTV's slit of light (lib/core/look.dart, GPL-3.0, Ayman). The
/// short accent capsule that marks the open tab, the current section or the
/// active slide. It grows out of its middle when [on] and collapses back to
/// nothing when off; it ignores the gesture when the platform asks for reduced
/// motion and snaps instead.
class Visor extends StatelessWidget {
  const Visor({
    super.key,
    this.on = true,
    this.length = 22,
    this.thickness = 3,
    this.axis = Axis.horizontal,
    this.color,
  });

  /// Whether the slit is showing.
  final bool on;

  /// How long the slit is along [axis] when [on].
  final double length;

  /// How thick the slit is across [axis].
  final double thickness;

  /// Horizontal is the usual underline under a label; vertical marks a row at
  /// its leading edge.
  final Axis axis;

  /// Defaults to the active palette's accent.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final across = axis == Axis.horizontal;
    final now = on ? length : 0.0;
    final reduced = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return SizedBox(
      width: across ? length : thickness,
      height: across ? thickness : length,
      child: Center(
        child: AnimatedContainer(
          duration: reduced
              ? Duration.zero
              : const Duration(milliseconds: 320),
          curve: ZplayMotion.standard,
          width: across ? now : thickness,
          height: across ? thickness : now,
          decoration: BoxDecoration(
            color: color ?? context.tokens.accent,
            borderRadius: BorderRadius.circular(thickness / 2),
          ),
        ),
      ),
    );
  }
}
