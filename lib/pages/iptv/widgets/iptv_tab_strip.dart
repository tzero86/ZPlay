import 'package:flutter/material.dart';

import '../../../services/layout/form_factor.dart';
import '../../../services/theme/design_tokens.dart';
import '../../../widgets/common/tab_strip.dart';

/// The four jobs the Live TV page splits into. Matches is the landing tab;
/// Channels keeps the original page content; Portals and Playlists own the
/// management that used to sit in a modal.
enum LiveTvTab { matches, channels, portals, playlists }

extension LiveTvTabLabel on LiveTvTab {
  String get label => switch (this) {
        LiveTvTab.matches => 'Matches',
        LiveTvTab.channels => 'Channels',
        LiveTvTab.portals => 'Portals',
        LiveTvTab.playlists => 'Playlists',
      };

  IconData get icon => switch (this) {
        LiveTvTab.matches => Icons.sports_soccer_rounded,
        LiveTvTab.channels => Icons.live_tv_rounded,
        LiveTvTab.portals => Icons.dns_rounded,
        LiveTvTab.playlists => Icons.playlist_play_rounded,
      };
}

/// The shared Live TV tab row: the app's own [TabStrip], so a tab is a muted
/// label with an accent bar underneath when selected, and the focus ring is
/// the only edge any chip draws. Counts ride in the label, not in a chip badge.
class IptvTabStrip extends StatelessWidget {
  const IptvTabStrip({
    super.key,
    required this.selected,
    required this.onSelected,
    this.portalCount = 0,
    this.playlistCount = 0,
  });

  final LiveTvTab selected;
  final ValueChanged<LiveTvTab> onSelected;
  final int portalCount;
  final int playlistCount;

  @override
  Widget build(BuildContext context) {
    final television =
        FormFactorService.of(context) == FormFactor.television;

    String count(int value) => value > 0 ? ' · $value' : '';

    return TabStrip<LiveTvTab>(
      options: [
        for (final tab in LiveTvTab.values)
          TabStripOption<LiveTvTab>(
            value: tab,
            label: '${tab.label}${tab == LiveTvTab.portals ? count(portalCount) : ''}'
                '${tab == LiveTvTab.playlists ? count(playlistCount) : ''}',
            icon: tab.icon,
          ),
      ],
      selected: selected,
      onSelected: onSelected,
      semanticsLabel: 'Live TV sections',
      height: television ? ZplaySpacing.s48 : 44,
    );
  }
}
