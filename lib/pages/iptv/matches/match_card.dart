import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../services/theme/design_tokens.dart';
import '../../../widgets/common/focusable_card.dart';
import 'sports_schedule.dart';

/// One fixture: league and status on top, crests and score in the middle,
/// the channels carrying it along the bottom. No glow and no zoom — the ring
/// from [FocusableCard] is the only edge focus adds.
class MatchCard extends StatelessWidget {
  const MatchCard({
    super.key,
    required this.match,
    required this.onTap,
  });

  final Match match;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final live = match.state == MatchState.live;

    return FocusableCard(
      onTap: onTap,
      builder: (context, state) => AnimatedContainer(
        duration: ZplayMotion.fast,
        curve: ZplayMotion.standard,
        width: 330,
        height: 176,
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: ZplayRadius.smAll,
          border: Border.all(
            color: state.hovered
                ? tokens.borderStrong.withValues(alpha: 0.8)
                : Colors.transparent,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(ZplaySpacing.s12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (match.leagueLogo != null && match.leagueLogo!.isNotEmpty)
                    ClipRRect(
                      borderRadius: ZplayRadius.xsAll,
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CachedNetworkImage(
                          imageUrl: match.leagueLogo!,
                          fit: BoxFit.contain,
                          errorWidget: (_, __, ___) => const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  const SizedBox(width: ZplaySpacing.s8),
                  Expanded(
                    child: Text(
                      match.league.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ZplayType.caption.toStyle(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                  if (live)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: ZplaySpacing.s8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.danger,
                        borderRadius: ZplayRadius.xsAll,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.circle, size: 6, color: Colors.white),
                          const SizedBox(width: 4),
                          Text(
                            'LIVE · ${match.status}',
                            style: ZplayType.caption
                                .copyWith(weight: FontWeight.w700)
                                .toStyle(color: tokens.onAccent),
                          ),
                        ],
                      ),
                    )
                  else
                    Text(
                      match.state == MatchState.finished
                          ? 'Final'
                          : match.status,
                      style: ZplayType.caption.toStyle(
                        color: tokens.textMuted,
                      ),
                    ),
                ],
              ),
              const Spacer(),
              if (match.hasTeams)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(child: _Side(team: match.home)),
                    const SizedBox(width: ZplaySpacing.s8),
                    Text(
                      match.state == MatchState.upcoming
                          ? formatKickoff(context, match.start)
                          : '${match.home?.score ?? '-'} – ${match.away?.score ?? '-'}',
                      style: ZplayType.titleLarge.toStyle(
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(width: ZplaySpacing.s8),
                    Expanded(child: _Side(team: match.away, alignEnd: true)),
                  ],
                )
              else
                Text(
                  match.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: ZplayType.subtitle.toStyle(color: tokens.textPrimary),
                ),
              const Spacer(),
              Text(
                match.channels.map((channel) => channel.name).join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ZplayType.caption.toStyle(color: tokens.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Side extends StatelessWidget {
  const _Side({required this.team, this.alignEnd = false});

  final Team? team;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Column(
      crossAxisAlignment:
          alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 32,
          height: 32,
          child: team?.logo != null && team!.logo!.isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: team!.logo!,
                  fit: BoxFit.contain,
                  errorWidget: (_, __, ___) => _Initials(team: team),
                )
              : _Initials(team: team),
        ),
        const SizedBox(height: ZplaySpacing.s4),
        Text(
          team?.short ?? 'TBD',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: ZplayType.bodySmall
              .copyWith(weight: FontWeight.w600)
              .toStyle(color: tokens.textEmphasis),
        ),
      ],
    );
  }
}

class _Initials extends StatelessWidget {
  const _Initials({required this.team});

  final Team? team;

  @override
  Widget build(BuildContext context) => Center(
        child: Text(
          (team?.short ?? '?').substring(
            0,
            (team?.short ?? '?').length > 3 ? 3 : (team?.short ?? '?').length,
          ),
          style: ZplayType.label
              .copyWith(weight: FontWeight.w700)
              .toStyle(color: context.tokens.textMuted),
        ),
      );
}
