import 'package:flutter/material.dart';

import '../../models/iptv/m3u_models.dart';
import '../../services/iptv/iptv_controller.dart';
import '../../services/theme/design_tokens.dart';
import '../../widgets/common/focusable_card.dart';
import '../../widgets/common/pill_button.dart';
import 'iptv_portal_browser_page.dart';
import 'widgets/iptv_empty_state.dart';
import 'widgets/iptv_fields_dialog.dart';

/// Live TV → Playlists: add M3U lists by URL or pasted text, browse their
/// channels in the existing portal browser, and remove them.
class IptvPlaylistsTab extends StatefulWidget {
  const IptvPlaylistsTab({super.key, required this.topInset});

  final double topInset;

  @override
  State<IptvPlaylistsTab> createState() => _IptvPlaylistsTabState();
}

class _IptvPlaylistsTabState extends State<IptvPlaylistsTab> {
  final IptvController _ctrl = IptvController.instance;

  Future<void> _add({required bool fromUrl}) async {
    final values = await showIptvFieldsDialog(
      context,
      title: fromUrl ? 'Add playlist' : 'Paste playlist',
      confirm: 'Add',
      fields: [
        const (
          label: 'Name',
          hint: 'My channels',
          obscure: false,
          multiline: false,
        ),
        (
          label: fromUrl ? 'Playlist URL' : 'M3U contents',
          hint: fromUrl ? 'https://example.com/playlist.m3u' : '#EXTM3U …',
          obscure: false,
          multiline: !fromUrl,
        ),
      ],
    );
    if (values == null || values[1].isEmpty) return;
    final name = values[0].isEmpty ? 'Playlist' : values[0];
    try {
      if (fromUrl) {
        await _ctrl.addM3uFromUrl(name, values[1]);
      } else {
        await _ctrl.addM3uFromContent(name, values[1]);
      }
    } catch (e) {
      if (!mounted) return;
      final reason = e is FormatException ? e.message : "Couldn't load that playlist";
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(reason)));
    }
  }

  Future<void> _confirmDeleteAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.tokens.surfaceOverlay,
        title: Text(
          'Delete all playlists?',
          style: ZplayType.subtitle.toStyle(
            color: context.tokens.textPrimary,
          ),
        ),
        content: Text(
          'This removes every saved M3U playlist from this device.',
          style: ZplayType.body.toStyle(color: context.tokens.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              'Delete',
              style: TextStyle(color: context.tokens.danger),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true) await _ctrl.deleteAllM3uPlaylists();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _ctrl,
      builder: (context, _) {
        final lists = _ctrl.m3uPlaylists;
        return ListView(
          padding: EdgeInsets.only(top: widget.topInset),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: ZplaySpacing.s24,
                vertical: ZplaySpacing.s8,
              ),
              child: Wrap(
                spacing: ZplaySpacing.s8,
                runSpacing: ZplaySpacing.s8,
                children: [
                  PillButton(
                    label: 'Add from URL',
                    icon: Icons.link_rounded,
                    variant: PillVariant.secondary,
                    onPressed: _ctrl.isM3uLoading ? null : () => _add(fromUrl: true),
                  ),
                  PillButton(
                    label: 'Paste M3U',
                    icon: Icons.content_paste_rounded,
                    variant: PillVariant.secondary,
                    onPressed: _ctrl.isM3uLoading ? null : () => _add(fromUrl: false),
                  ),
                  if (lists.isNotEmpty)
                    PillButton(
                      label: 'Delete all',
                      icon: Icons.delete_sweep_outlined,
                      variant: PillVariant.secondary,
                      onPressed: _confirmDeleteAll,
                    ),
                ],
              ),
            ),
            if (_ctrl.isM3uLoading)
              const Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: ZplaySpacing.s24,
                  vertical: ZplaySpacing.s8,
                ),
                child: IptvStatusLine(text: 'Loading playlist…', busy: true),
              ),
            if (lists.isEmpty && !_ctrl.isM3uLoading)
              const IptvEmptyState(
                icon: Icons.playlist_add_rounded,
                title: 'No playlists',
                body: 'Add an M3U / M3U8 playlist by URL, or paste its contents.',
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  ZplaySpacing.s24,
                  ZplaySpacing.s8,
                  ZplaySpacing.s24,
                  ZplaySpacing.s16,
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth < 700
                        ? constraints.maxWidth
                        : (constraints.maxWidth - ZplaySpacing.s12) / 2;
                    return Wrap(
                      spacing: ZplaySpacing.s12,
                      runSpacing: ZplaySpacing.s12,
                      children: [
                        for (final list in lists)
                          SizedBox(
                            width: width,
                            child: _PlaylistCard(playlist: list),
                          ),
                      ],
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}

class _PlaylistCard extends StatelessWidget {
  const _PlaylistCard({required this.playlist});

  final M3uPlaylist playlist;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return FocusableCard(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => IptvPortalBrowserPage(m3uPlaylist: playlist),
        ),
      ),
      builder: (context, state) => AnimatedContainer(
        duration: ZplayMotion.fast,
        padding: const EdgeInsets.fromLTRB(
          ZplaySpacing.s16,
          ZplaySpacing.s12,
          ZplaySpacing.s8,
          ZplaySpacing.s12,
        ),
        decoration: BoxDecoration(
          color: state.hovered ? tokens.fillHover : tokens.surface,
          borderRadius: BorderRadius.circular(ZplayLookRadius.card),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    playlist.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ZplayType.label
                        .copyWith(weight: FontWeight.w600)
                        .toStyle(color: tokens.textPrimary),
                  ),
                  const SizedBox(height: ZplaySpacing.s4),
                  Text(
                    playlist.sourceUrl ?? 'Pasted playlist',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ZplayType.caption.toStyle(color: tokens.textMuted),
                  ),
                  const SizedBox(height: ZplaySpacing.s4),
                  Text(
                    '${playlist.channels.length} channels',
                    style: ZplayType.caption.toStyle(
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Delete',
              icon: Icon(
                Icons.delete_outline_rounded,
                size: 19,
                color: tokens.textMuted,
              ),
              onPressed: () => IptvController.instance.deleteM3uPlaylist(
                playlist.id,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
