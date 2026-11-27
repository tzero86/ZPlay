import 'package:flutter/material.dart';
import '../../services/theme/design_tokens.dart';
import 'player_panel_kit.dart';

class PlayerAudioTrack {
  final int index;
  final String title;
  final String? language;
  final String? codec;
  final int? channels;
  final bool isDefault;

  const PlayerAudioTrack({
    required this.index,
    required this.title,
    this.language,
    this.codec,
    this.channels,
    this.isDefault = false,
  });
}

/// The side panel's Audio pane: track rows and the audio sync steppers.
class PlayerAudioMenu extends StatelessWidget {
  final List<PlayerAudioTrack> audioTracks;
  final int selectedIndex;
  final double delaySec;
  final ValueChanged<int> onTrackSelected;
  final ValueChanged<double> onDelayChanged;
  final VoidCallback onClose;

  const PlayerAudioMenu({
    super.key,
    required this.audioTracks,
    required this.selectedIndex,
    required this.delaySec,
    required this.onTrackSelected,
    required this.onDelayChanged,
    required this.onClose,
  });

  String? _getTrackSubtitle(PlayerAudioTrack track) {
    final parts = <String>[];
    if (track.language != null && track.language!.isNotEmpty) {
      parts.add(track.language!.toUpperCase());
    }
    if (track.codec != null && track.codec!.isNotEmpty) {
      parts.add(track.codec!.toUpperCase());
    }
    if (track.channels != null && track.channels! > 0) {
      parts.add(
        track.channels == 6
            ? '5.1 Surround'
            : (track.channels == 8 ? '7.1 Surround' : '${track.channels} ch'),
      );
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }

  Widget _hostedBody(BuildContext context) {
    final tokens = context.tokens;
    double step(double by) => ((delaySec + by) * 10).round() / 10.0;
    final valueText =
        '${delaySec > 0 ? "+" : ""}${delaySec.toStringAsFixed(2)}s';
    final reset = delaySec != 0 ? () => onDelayChanged(0.0) : null;
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: ZplaySpacing.s8),
      children: [
        if (audioTracks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: ZplaySpacing.s12,
              vertical: ZplaySpacing.s16,
            ),
            child: Row(
              children: [
                Icon(
                  Icons.audiotrack_rounded,
                  size: 16,
                  color: tokens.textMuted,
                ),
                const SizedBox(width: ZplaySpacing.s8),
                Expanded(
                  child: Text(
                    'Default audio stream playing.',
                    style: ZplayType.label.toStyle(color: tokens.textSecondary),
                  ),
                ),
              ],
            ),
          )
        else
          for (final track in audioTracks)
            PanelRow(
              label: track.title,
              value: _getTrackSubtitle(track),
              selected: track.index == selectedIndex,
              onTap: () => onTrackSelected(track.index),
            ),
        const PanelCaption('AUDIO SYNC'),
        PanelStepper(
          label: 'Audio Sync Offset',
          valueText: valueText,
          onMinus: () => onDelayChanged(step(-0.1)),
          onPlus: () => onDelayChanged(step(0.1)),
          onReset: reset,
        ),
        PanelStepper(
          label: 'Coarse (0.5s)',
          valueText: valueText,
          onMinus: () => onDelayChanged(step(-0.5)),
          onPlus: () => onDelayChanged(step(0.5)),
          onReset: reset,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => _hostedBody(context);
}
