import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../services/iptv/hardcoded_channels.dart';
import '../../../services/theme/design_tokens.dart';
import '../../../widgets/common/focusable_card.dart';
import '../../../widgets/common/section_header.dart';
import 'sports_schedule.dart';

/// Fixture detail: the score large, then every channel carrying it. Tapping a
/// channel uses the same sheet the Channels tab uses, so stream search and
/// playback stay in one place.
class MatchDetailPage extends StatelessWidget {
  const MatchDetailPage({
    super.key,
    required this.match,
    required this.onChannelTap,
  });

  final Match match;
  final void Function(HardcodedChannel channel) onChannelTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final channels = match.channels;
    final date = '${match.start.year}-'
        '${match.start.month.toString().padLeft(2, '0')}-'
        '${match.start.day.toString().padLeft(2, '0')} '
        '${match.start.hour.toString().padLeft(2, '0')}:'
        '${match.start.minute.toString().padLeft(2, '0')}';

    return Scaffold(
      backgroundColor: tokens.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            ZplaySpacing.s24,
            ZplaySpacing.s16,
            ZplaySpacing.s24,
            ZplaySpacing.s32,
          ),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.chevron_left_rounded),
                label: const Text('Back'),
              ),
            ),
            const SizedBox(height: ZplaySpacing.s16),
            Row(
              children: [
                if (match.leagueLogo != null && match.leagueLogo!.isNotEmpty)
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: CachedNetworkImage(
                      imageUrl: match.leagueLogo!,
                      fit: BoxFit.contain,
                      errorWidget: (_, __, ___) => const SizedBox.shrink(),
                    ),
                  ),
                const SizedBox(width: ZplaySpacing.s8),
                Text(
                  match.league.name,
                  style: ZplayType.body.toStyle(color: tokens.textSecondary),
                ),
                const SizedBox(width: ZplaySpacing.s12),
                if (match.state == MatchState.live)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: ZplaySpacing.s8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.danger,
                      borderRadius: ZplayRadius.xsAll,
                    ),
                    child: Text(
                      'LIVE · ${match.status}',
                      style: ZplayType.caption
                          .copyWith(weight: FontWeight.w700)
                          .toStyle(color: Colors.white),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: ZplaySpacing.s24),
            if (match.hasTeams)
              Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _BigSide(team: match.home!),
                      const SizedBox(width: ZplaySpacing.s24),
                      Text(
                        match.state == MatchState.upcoming
                            ? _kickoff(match.start)
                            : '${match.home!.score ?? '-'}  –  '
                                '${match.away!.score ?? '-'}',
                        style: ZplayType.display.toStyle(
                          color: tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(width: ZplaySpacing.s24),
                      _BigSide(team: match.away!),
                    ],
                  ),
                  const SizedBox(height: ZplaySpacing.s12),
                  Text(
                    match.state == MatchState.upcoming
                        ? 'Kick-off'
                        : match.status,
                    style: ZplayType.body.toStyle(color: tokens.textMuted),
                  ),
                ],
              )
            else
              Text(
                match.name,
                style: ZplayType.titleLarge.toStyle(
                  color: tokens.textPrimary,
                ),
              ),
            const SizedBox(height: ZplaySpacing.s16),
            Text(
              [date, ?match.venue].join('  ·  '),
              style: ZplayType.body.toStyle(color: tokens.textSecondary),
            ),
            const SizedBox(height: ZplaySpacing.s32),
            SectionHeader(title: 'Where to watch', count: channels.length),
            const SizedBox(height: ZplaySpacing.s12),
            if (channels.isEmpty)
              const IptvNoChannels()
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth < 700
                      ? (constraints.maxWidth - ZplaySpacing.s12) / 2
                      : 200.0;
                  return Wrap(
                    spacing: ZplaySpacing.s12,
                    runSpacing: ZplaySpacing.s12,
                    children: [
                      for (final channel in channels)
                        SizedBox(
                          width: width,
                          child: FocusableCard(
                            onTap: () => onChannelTap(channel),
                            builder: (context, state) => AnimatedContainer(
                              duration: ZplayMotion.fast,
                              padding: const EdgeInsets.all(ZplaySpacing.s12),
                              decoration: BoxDecoration(
                                color: tokens.surface,
                                borderRadius: ZplayRadius.smAll,
                                border: Border.all(
                                  color: state.hovered
                                      ? tokens.borderStrong
                                      : Colors.transparent,
                                ),
                              ),
                              child: Row(
                                children: [
                                  if (channel.backdropUrl != null)
                                    ClipRRect(
                                      borderRadius: ZplayRadius.xsAll,
                                      child: SizedBox(
                                        width: 44,
                                        height: 32,
                                        child: CachedNetworkImage(
                                          imageUrl: channel.backdropUrl!,
                                          fit: BoxFit.cover,
                                          errorWidget: (_, __, ___) =>
                                              const SizedBox.shrink(),
                                        ),
                                      ),
                                    ),
                                  const SizedBox(width: ZplaySpacing.s12),
                                  Expanded(
                                    child: Text(
                                      channel.name,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: ZplayType.label.toStyle(
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            const SizedBox(height: ZplaySpacing.s24),
            Text(
              'Fixtures and US listings from ESPN. Broadcasters added by ZPlay.',
              style: ZplayType.caption.toStyle(color: tokens.textMuted),
            ),
          ],
        ),
      ),
    );
  }

  static String _kickoff(DateTime start) =>
      '${start.hour.toString().padLeft(2, '0')}:'
      '${start.minute.toString().padLeft(2, '0')}';
}

class _BigSide extends StatelessWidget {
  const _BigSide({required this.team});

  final Team team;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SizedBox(
          width: 56,
          height: 56,
          child: team.logo != null && team.logo!.isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: team.logo!,
                  fit: BoxFit.contain,
                  errorWidget: (_, __, ___) => _Fallback(team: team),
                )
              : _Fallback(team: team),
        ),
        const SizedBox(height: ZplaySpacing.s8),
        SizedBox(
          width: 88,
          child: Text(
            team.short,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: ZplayType.label
                .copyWith(weight: FontWeight.w600)
                .toStyle(color: context.tokens.textEmphasis),
          ),
        ),
      ],
    );
  }
}

class _Fallback extends StatelessWidget {
  const _Fallback({required this.team});

  final Team team;

  @override
  Widget build(BuildContext context) => Center(
        child: Text(
          team.short,
          style: ZplayType.label
              .copyWith(weight: FontWeight.w700)
              .toStyle(color: context.tokens.textMuted),
        ),
      );
}

class IptvNoChannels extends StatelessWidget {
  const IptvNoChannels({super.key});

  @override
  Widget build(BuildContext context) => Text(
        'No broadcaster is listed for this fixture yet.',
        style: ZplayType.body.toStyle(color: context.tokens.textMuted),
      );
}
