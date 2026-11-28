import 'package:flutter/material.dart';

import '../../../services/theme/design_tokens.dart';

/// The Live TV tabs' shared "nothing here" surface: one quiet disc, a title,
/// a sentence that says what to do next, and an optional action.
class IptvEmptyState extends StatelessWidget {
  const IptvEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Padding(
      padding: const EdgeInsets.symmetric(
        vertical: ZplaySpacing.s48,
        horizontal: ZplaySpacing.s24,
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: tokens.surface,
              ),
              child: Icon(icon, size: 28, color: tokens.textMuted),
            ),
            const SizedBox(height: ZplaySpacing.s16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: ZplayType.subtitle.toStyle(color: tokens.textEmphasis),
            ),
            const SizedBox(height: ZplaySpacing.s4),
            Text(
              body,
              textAlign: TextAlign.center,
              style: ZplayType.body.toStyle(color: tokens.textMuted),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: ZplaySpacing.s16),
              TextButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

/// A quiet status line for work in progress or a non-blocking failure.
class IptvStatusLine extends StatelessWidget {
  const IptvStatusLine({
    super.key,
    required this.text,
    this.busy = false,
    this.onAction,
    this.actionLabel,
  });

  final String text;
  final bool busy;
  final VoidCallback? onAction;
  final String? actionLabel;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Row(
      children: [
        if (busy) ...[
          const SizedBox.square(
            dimension: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: ZplaySpacing.s8),
        ] else
          Icon(Icons.info_outline_rounded, size: 16, color: tokens.textMuted),
        const SizedBox(width: ZplaySpacing.s8),
        Expanded(
          child: Text(
            text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: ZplayType.bodySmall.toStyle(color: tokens.textSecondary),
          ),
        ),
        if (onAction != null && actionLabel != null)
          TextButton(onPressed: onAction, child: Text(actionLabel!)),
      ],
    );
  }
}
