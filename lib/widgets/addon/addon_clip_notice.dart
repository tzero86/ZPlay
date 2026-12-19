import 'package:flutter/material.dart';

import '../../services/addon/addon_clip_flag.dart';
import '../../services/addon/addon_manager.dart';
import '../../services/theme/design_tokens.dart';
import '../common/focusable_card.dart';

/// One-line notice per addon that recently served an error clip, with a
/// Disable button. Draws nothing (and adds no focus stop) when no addon is
/// flagged. [addons] and [onDisable] are replaced in tests.
class AddonClipNotice extends StatefulWidget {
  const AddonClipNotice({
    super.key,
    this.topMargin = 0,
    this.addons,
    this.onDisable,
  });

  final double topMargin;
  final List<({String id, String name})> Function()? addons;
  final Future<void> Function(String id)? onDisable;

  @override
  State<AddonClipNotice> createState() => _AddonClipNoticeState();
}

class _AddonClipNoticeState extends State<AddonClipNotice> {
  List<({String id, String name})> _flagged() {
    final custom = widget.addons;
    if (custom != null) return custom();
    return <({String id, String name})>[
      for (final a in AddonClipFlag.flaggedAddons())
        (id: a.manifest.id, name: a.manifest.name),
    ];
  }

  Future<void> _disable(String id) async {
    final custom = widget.onDisable;
    if (custom != null) {
      await custom(id);
    } else {
      await AddonManager.instance.toggleAddon(id, false);
    }
    AddonClipFlag.clear(id);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: AddonClipFlag.changes,
      builder: (context, _, _) {
        final flagged = _flagged();
        if (flagged.isEmpty) return const SizedBox.shrink();
        final tokens = context.tokens;
        return Padding(
          padding: EdgeInsets.only(top: widget.topMargin),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final addon in flagged)
                Container(
                  height: 40,
                  margin: const EdgeInsets.only(bottom: 4),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.danger.withValues(
                      alpha: ZplayOpacity.borderStrong,
                    ),
                    borderRadius: BorderRadius.circular(
                      ZplayLookRadius.control,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        color: tokens.danger,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          "${addon.name} isn't working right now",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: ZplayType.bodySmall.toStyle(
                            color: tokens.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FocusableCard(
                        onTap: () => _disable(addon.id),
                        focusRadius: ZplayLookRadius.control,
                        builder: (context, state) => Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.danger,
                            borderRadius: BorderRadius.circular(
                              ZplayLookRadius.control,
                            ),
                          ),
                          child: Text(
                            'Disable',
                            style: ZplayType.caption.toStyle(
                              color: tokens.onAccent,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
