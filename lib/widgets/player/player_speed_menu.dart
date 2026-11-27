import 'package:flutter/material.dart';
import '../../services/theme/design_tokens.dart';
import 'player_panel_kit.dart';

/// The side panel's Speed pane: one row per preset rate.
class PlayerSpeedMenu extends StatelessWidget {
  final double currentRate;
  final ValueChanged<double> onRateSelected;

  /// Kept for callers. A pick leaves the panel open, so rates can be compared;
  /// the panel itself owns closing.
  final VoidCallback onClose;

  const PlayerSpeedMenu({
    super.key,
    required this.currentRate,
    required this.onRateSelected,
    required this.onClose,
  });

  static const List<double> _presets = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

  static String _label(double rate) => rate == 1.0
      ? 'Normal (1.0×)'
      : '${rate.toStringAsFixed(rate == rate.roundToDouble() ? 0 : 2)}×';

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: ZplaySpacing.s8),
      children: [
        for (final rate in _presets)
          PanelRow(
            label: _label(rate),
            selected: (currentRate - rate).abs() < 0.01,
            onTap: () => onRateSelected(rate),
          ),
      ],
    );
  }
}
