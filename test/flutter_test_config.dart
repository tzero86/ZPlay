import 'dart:async';
import 'dart:ui';

import 'package:zplay/services/hero/hero_art_quality.dart';
import 'package:zplay/widgets/common/card_focus_expansion.dart';
import 'package:zplay/widgets/home/hero_banner.dart';

/// Global test setup, picked up by `flutter test` for every file under test/.
///
/// The card pop waits for focus to rest ([CardFocusExpansion.dwell]) in the
/// app; the widget tests that pin the pop's geometry predate the dwell and
/// would otherwise end with a pending timer. A test of the dwell itself sets
/// it back explicitly.
///
/// The hero only admits a title once its art has loaded sharp, and no image
/// host answers in a test, so every still reads as a sharp 1920 x 1080 by
/// default, and fixtures with no art at all are let in. The art-gate tests
/// script their own probe (or clear it to null) and switch the latter off.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  CardFocusExpansion.dwell = Duration.zero;
  HeroArtQuality.debugProbe = (_) async => const Size(1920, 1080);
  HeroBanner.debugAdmitArtless = true;
  await testMain();
}
