// ZPlay addition. The only place the ported D-pad layer (VyseTV, GPL-3.0, Ayman) touches
// ZPlay's own platform code, so the other files in this directory stay diffable against
// upstream.
import 'package:flutter/foundation.dart';

import '../services/layout/device_profile.dart';

abstract final class DpadPlatform {
  /// Remote-driven device (Android TV).
  static bool get isTv => DeviceProfile.isTelevision;

  /// ZPlay does not ship to tvOS.
  static bool get isAppleTv => false;

  static bool get isDesktopOs =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS);

  /// Skips focus glow and animation. Not bound to a setting yet (Stage 2 may bind it
  /// to the low-end device setting).
  static bool get reducedMotion => false;
}
