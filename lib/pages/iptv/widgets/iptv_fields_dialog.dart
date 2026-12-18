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
}) {
  return showDialog<List<String>>(
    context: context,
    barrierColor: context.tokens.bg.withValues(alpha: 0.87),
    builder: (_) => _IptvFieldsDialog(
      title: title,
      message: message,
      confirm: confirm,
      fields: fields,
    ),
  );
}

/// Owns the field controllers so they outlive the dialog's exit animation.
class _IptvFieldsDialog extends StatefulWidget {
  const _IptvFieldsDialog({
    required this.title,
    required this.message,
    required this.confirm,
    required this.fields,
  });

  final String title;
  final String? message;
  final String confirm;
  final List<IptvField> fields;

  @override
  State<_IptvFieldsDialog> createState() => _IptvFieldsDialogState();
}

class _IptvFieldsDialogState extends State<_IptvFieldsDialog> {
  late final List<TextEditingController> controllers = [
    for (final _ in widget.fields) TextEditingController(),
  ];

  @override
  void dispose() {
    for (final controller in controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return AlertDialog(
      backgroundColor: tokens.surfaceOverlay,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ZplayLookRadius.panel),
      ),
      title: Text(
        widget.title,
        style: ZplayType.title.toStyle(color: tokens.textPrimary),
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.message != null) ...[
                Text(
                  widget.message!,
                  style: ZplayType.body.toStyle(
                    color: tokens.textSecondary,
                  ),
                ),
                const SizedBox(height: ZplaySpacing.s16),
              ],
              for (var i = 0; i < widget.fields.length; i++) ...[
                Text(
                  widget.fields[i].label,
                  style: ZplayType.label.toStyle(
                    color: tokens.textEmphasis,
                  ),
                ),
                const SizedBox(height: ZplaySpacing.s8),
                TextField(
                  controller: controllers[i],
                  obscureText: widget.fields[i].obscure,
                  minLines: widget.fields[i].multiline ? 6 : 1,
                  maxLines: widget.fields[i].multiline ? 10 : 1,
                  style: ZplayType.body.toStyle(
                    color: tokens.textPrimary,
                  ),
                  decoration: InputDecoration(
                    hintText: widget.fields[i].hint,
                    hintStyle: ZplayType.body.toStyle(
                      color: tokens.textDisabled,
                    ),
                    filled: true,
                    fillColor: tokens.fill,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: ZplaySpacing.s12,
                      vertical: ZplaySpacing.s12,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                        ZplayLookRadius.control,
                      ),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                        ZplayLookRadius.control,
                      ),
                      borderSide: BorderSide(color: tokens.accent),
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
          onPressed: () => Navigator.pop(context),
          child: Text(
            'Cancel',
            style: ZplayType.label.toStyle(
              color: tokens.textSecondary,
            ),
          ),
        ),
        PillButton(
          label: widget.confirm,
          onPressed: () => Navigator.pop(
            context,
            [for (final controller in controllers) controller.text.trim()],
          ),
        ),
      ],
    );
  }
}
