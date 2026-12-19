import 'package:flutter/material.dart';

import '../../models/addon/addon.dart';
import '../../services/addon/addon_manager.dart';
import '../../services/addon/keyless_addons.dart';
import '../../services/debrid/debrid_key_health.dart';
import '../../services/theme/design_tokens.dart';
import '../common/focusable_card.dart';

/// "Use free Torrentio instead" button for the expired-key notices.
///
/// Draws nothing unless [KeylessAddons.shouldOfferSwap] says the swap applies,
/// so it adds no focus stop when there is nothing to offer. Reads the installed
/// addons through [addons] (defaults to the live list) so it can be tested.
class UseFreeTorrentioAction extends StatefulWidget {
  const UseFreeTorrentioAction({
    super.key,
    this.addons,
    this.onSwap,
    this.compact = true,
  });

  final List<InstalledAddon> Function()? addons;

  /// Replaces the real swap, for tests.
  final Future<void> Function()? onSwap;
  final bool compact;

  @override
  State<UseFreeTorrentioAction> createState() => _UseFreeTorrentioActionState();
}

class _UseFreeTorrentioActionState extends State<UseFreeTorrentioAction> {
  bool _busy = false;
  bool _done = false;

  List<InstalledAddon> _installed() =>
      widget.addons?.call() ?? AddonManager.instance.addons;

  Future<void> _swap() async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    String message;
    try {
      final swap = widget.onSwap;
      if (swap != null) {
        await swap();
      } else {
        await AddonManager.instance.useKeylessTorrentio();
      }
      message = 'Switched to free Torrentio.';
      _done = true;
    } catch (_) {
      message = 'Could not switch to free Torrentio. Check your connection.';
    }
    messenger?.showSnackBar(SnackBar(content: Text(message)));
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DebridKeyState>(
      valueListenable: DebridKeyHealth.appKey,
      builder: (context, appKey, _) {
        if (_done ||
            !KeylessAddons.shouldOfferSwap(
              appKey: appKey,
              addons: _installed(),
              addonKeyState: DebridKeyHealth.addonKeyState,
            )) {
          return const SizedBox.shrink();
        }
        final tokens = context.tokens;
        return FocusableCard(
          onTap: _swap,
          focusRadius: ZplayLookRadius.control,
          builder: (context, state) => Container(
            padding: EdgeInsets.symmetric(
              horizontal: widget.compact ? 10 : 14,
              vertical: widget.compact ? 4 : 8,
            ),
            decoration: BoxDecoration(
              color: tokens.accent,
              borderRadius: BorderRadius.circular(ZplayLookRadius.control),
            ),
            child: Text(
              _busy ? 'Switching...' : 'Use free Torrentio instead',
              style: ZplayType.caption.toStyle(color: tokens.onAccent),
            ),
          ),
        );
      },
    );
  }
}
