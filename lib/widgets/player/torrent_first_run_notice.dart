import 'package:flutter/material.dart';

import '../../services/player/torrent_notice.dart';
import '../../services/theme/design_tokens.dart';

/// Shows the one-time torrent notice over the player. Playback carries on behind
/// it; the OK button takes focus first so a remote only needs one press.
Future<void> showTorrentFirstRunNotice(BuildContext context) async {
  if (!await TorrentNotice.claim()) return;
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (context) {
      final tokens = context.tokens;
      return AlertDialog(
        backgroundColor: tokens.surfaceOverlay,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(ZplayLookRadius.panel)),
        ),
        title: const Text('Torrent streams'),
        content: Text(
          TorrentNotice.message,
          style: ZplayType.body.toStyle(color: tokens.textSecondary),
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      );
    },
  );
}
