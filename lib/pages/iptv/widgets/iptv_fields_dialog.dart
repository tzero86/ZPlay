import 'package:flutter/material.dart';

import '../../../services/theme/design_tokens.dart';
import '../../../widgets/common/pill_button.dart';

/// One field in [showIptvFieldsDialog].
typedef IptvField = ({
  String label,
  String hint,
  bool obscure,
  bool multiline,
});

/// The glass-ish, token-styled form dialog used by the management tabs: add a
/// portal, import a JSON list, add an M3U. Returns trimmed values in field
/// order, or null when cancelled.
Future<List<String>?> showIptvFieldsDialog(
  BuildContext context, {
  required String title,
  String? message,
  required String confirm,
  required List<IptvField> fields,
}) async {
  final controllers = [for (final _ in fields) TextEditingController()];
  try {
    return await showDialog<List<String>>(
      context: context,
      barrierColor: context.tokens.bg.withValues(alpha: 0.87),
      builder: (ctx) => AlertDialog(
        backgroundColor: context.tokens.surfaceOverlay,
        shape: const RoundedRectangleBorder(borderRadius: ZplayRadius.mdAll),
        title: Text(
          title,
          style: ZplayType.title.toStyle(color: context.tokens.textPrimary),
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (message != null) ...[
                  Text(
                    message,
                    style: ZplayType.body.toStyle(
                      color: context.tokens.textSecondary,
                    ),
                  ),
                  const SizedBox(height: ZplaySpacing.s16),
                ],
                for (var i = 0; i < fields.length; i++) ...[
                  Text(
                    fields[i].label,
                    style: ZplayType.label.toStyle(
                      color: context.tokens.textEmphasis,
                    ),
                  ),
                  const SizedBox(height: ZplaySpacing.s8),
                  TextField(
                    controller: controllers[i],
                    obscureText: fields[i].obscure,
                    minLines: fields[i].multiline ? 6 : 1,
                    maxLines: fields[i].multiline ? 10 : 1,
                    style: ZplayType.body.toStyle(
                      color: context.tokens.textPrimary,
                    ),
                    decoration: InputDecoration(
                      hintText: fields[i].hint,
                      hintStyle: ZplayType.body.toStyle(
                        color: context.tokens.textDisabled,
                      ),
                      filled: true,
                      fillColor: context.tokens.surface,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: ZplaySpacing.s12,
                        vertical: ZplaySpacing.s12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: ZplayRadius.smAll,
                        borderSide: context.tokens.hairline,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: ZplayRadius.smAll,
                        borderSide: BorderSide(color: context.tokens.accent),
                      ),
                    ),
                  ),
                  const SizedBox(height: ZplaySpacing.s12),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              'Cancel',
              style: ZplayType.label.toStyle(
                color: context.tokens.textSecondary,
              ),
            ),
          ),
          PillButton(
            label: confirm,
            onPressed: () => Navigator.pop(
              ctx,
              [for (final controller in controllers) controller.text.trim()],
            ),
          ),
        ],
      ),
    );
  } finally {
    for (final controller in controllers) {
      controller.dispose();
    }
  }
}
