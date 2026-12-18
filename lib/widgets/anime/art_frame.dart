import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../dpad/dpad_platform.dart';
import '../../services/layout/device_profile.dart';
import '../../services/storage/app_image_cache.dart';
import '../../services/theme/design_tokens.dart';

// Ported from VyseTV (lib/screens/details/details_page.dart, GPL-3.0, Ayman): the 16:9
// details art frame, its settle-in scale and the poster fallback.
/// The title's artwork: a 16:9, undimmed frame that settles into place.
///
/// [url] is the backdrop; [fallback] is the poster used when the frame fails
/// to load. When both are absent the frame is an empty fill-coloured tile.
class ArtFrame extends StatelessWidget {
  const ArtFrame({super.key, required this.url, this.fallback});

  final String? url;
  final String? fallback;

  @override
  Widget build(BuildContext context) {
    final u = url;
    final lean =
        DeviceProfile.isTelevision ||
        MediaQuery.disableAnimationsOf(context) ||
        DpadPlatform.reducedMotion;

    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(
          DeviceProfile.isTelevision ? 22 : ZplayLookRadius.sheet,
        ),
        child: ColoredBox(
          color: context.tokens.fill,
          child: u == null
              ? const SizedBox.expand()
              : TweenAnimationBuilder<double>(
                  key: ValueKey(u),
                  tween: Tween(begin: lean ? 1.0 : 1.08, end: 1.0),
                  duration: lean
                      ? Duration.zero
                      : const Duration(milliseconds: 1400),
                  curve: Curves.easeOutCubic,
                  builder: (_, s, child) =>
                      Transform.scale(scale: s, child: child),
                  child: CachedNetworkImage(
                    imageUrl: u,
                    cacheManager: AppImageCache.manager,
                    fit: BoxFit.cover,
                    memCacheWidth: 1280,
                    fadeInDuration: lean
                        ? Duration.zero
                        : const Duration(milliseconds: 400),
                    errorWidget: (_, __, ___) {
                      final fb = fallback;
                      if (fb == null || fb == u) {
                        return const SizedBox.expand();
                      }
                      return CachedNetworkImage(
                        imageUrl: fb,
                        cacheManager: AppImageCache.manager,
                        fit: BoxFit.cover,
                        memCacheWidth: 1280,
                        fadeInDuration: lean
                            ? Duration.zero
                            : const Duration(milliseconds: 400),
                        errorWidget: (_, __, ___) => const SizedBox.expand(),
                      );
                    },
                  ),
                ),
        ),
      ),
    );
  }
}
