import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/iptv/iptv_models.dart';
import '../../services/iptv/iptv_controller.dart';
import '../../services/iptv/iptv_network.dart' show CatalogSource;
import '../../services/theme/design_tokens.dart';
import '../../widgets/common/focusable_card.dart';
import '../../widgets/common/pill_button.dart';
import 'iptv_portal_browser_page.dart';
import 'widgets/iptv_empty_state.dart';
import 'widgets/iptv_fields_dialog.dart';

/// Live TV → Portals. Everything the old modal offered, on its own surface:
/// add, find, import, favourite, copy login and bulk delete.
class IptvPortalsTab extends StatefulWidget {
  const IptvPortalsTab({super.key, required this.topInset});

  final double topInset;

  @override
  State<IptvPortalsTab> createState() => _IptvPortalsTabState();
}

class _IptvPortalsTabState extends State<IptvPortalsTab> {
  final IptvController _ctrl = IptvController.instance;

  bool _editMode = false;
  final Set<String> _selected = {};

  Future<void> _addPortal() async {
    final values = await showIptvFieldsDialog(
      context,
      title: 'Add a portal',
      message: 'Xtream Codes login from your provider.',
      confirm: 'Add',
      fields: const [
        (
          label: 'Server URL',
          hint: 'http://example.com:8080',
          obscure: false,
          multiline: false,
        ),
        (
          label: 'Username',
          hint: 'username',
          obscure: false,
          multiline: false,
        ),
        (
          label: 'Password',
          hint: 'password',
          obscure: true,
          multiline: false,
        ),
      ],
    );
    if (values == null || values[0].isEmpty) return;
    final added = await _ctrl.addManual(
      url: values[0],
      username: values[1],
      password: values[2],
    );
    if (!mounted) return;
    _toast(
      added ? 'Portal added' : (_ctrl.addError ?? "Couldn't verify that portal"),
      success: added,
    );
  }

  Future<void> _importJson() async {
    final values = await showIptvFieldsDialog(
      context,
      title: 'Import portals',
      message: 'Paste a JSON export of portals.',
      confirm: 'Import',
      fields: const [
        (
          label: 'JSON',
          hint: '[{"url": …, "username": …, "password": …}]',
          obscure: false,
          multiline: true,
        ),
      ],
    );
    if (values == null || values[0].isEmpty) return;
    final result = await _ctrl.importFromJsonString(values[0]);
    if (!mounted) return;
    _toast(
      result.error ?? 'Added ${result.added} · skipped ${result.skipped} · failed ${result.failed}',
      success: result.error == null,
    );
  }

  void _toast(String message, {required bool success}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 3),
        backgroundColor: success
            ? context.tokens.surfaceOverlay
            : context.tokens.danger,
      ),
    );
  }

  Future<void> _deleteSelected() async {
    final keys = Set<String>.from(_selected);
    if (keys.isEmpty) return;
    setState(() {
      _selected.clear();
      _editMode = false;
    });
    await _ctrl.deletePortalsByKeys(keys);
    if (mounted) _toast('Removed ${keys.length} portal(s)', success: true);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _ctrl,
      builder: (context, _) {
        final portals = _ctrl.verified;
        final busy = _ctrl.isScraping || _ctrl.isImporting || _ctrl.isAdding;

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
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  PillButton(
                    label: 'Add portal',
                    icon: Icons.add_rounded,
                    variant: PillVariant.secondary,
                    onPressed: _ctrl.isAdding ? null : _addPortal,
                  ),
                  _SourcePicker(source: _ctrl.scrapeSource),
                  PillButton(
                    label: 'Find portals',
                    icon: Icons.travel_explore_rounded,
                    variant: PillVariant.secondary,
                    onPressed: busy ? null : _ctrl.scrape,
                  ),
                  PillButton(
                    label: 'Import JSON',
                    icon: Icons.file_upload_outlined,
                    variant: PillVariant.secondary,
                    onPressed: _ctrl.isImporting ? null : _importJson,
                  ),
                  PillButton(
                    label: _editMode ? 'Done' : 'Edit',
                    icon: _editMode ? Icons.check_rounded : Icons.edit_rounded,
                    variant: PillVariant.secondary,
                    onPressed: portals.isEmpty
                        ? null
                        : () => setState(() {
                              _editMode = !_editMode;
                              if (!_editMode) _selected.clear();
                            }),
                  ),
                ],
              ),
            ),
            if (_editMode)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: ZplaySpacing.s24,
                  vertical: ZplaySpacing.s8,
                ),
                child: Wrap(
                  spacing: ZplaySpacing.s8,
                  children: [
                    PillButton(
                      label: 'Select all',
                      icon: Icons.select_all_rounded,
                      variant: PillVariant.secondary,
                      onPressed: () => setState(
                        () => _selected.addAll(portals.map((p) => p.key)),
                      ),
                    ),
                    PillButton(
                      label: 'Select none',
                      icon: Icons.deselect_rounded,
                      variant: PillVariant.secondary,
                      onPressed: () => setState(() => _selected.clear()),
                    ),
                    PillButton(
                      label: 'Delete ${_selected.length}',
                      icon: Icons.delete_outline_rounded,
                      variant: PillVariant.secondary,
                      onPressed: _selected.isEmpty ? null : _deleteSelected,
                    ),
                  ],
                ),
              ),
            if (busy || _ctrl.statusText.isNotEmpty || _ctrl.addError != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: ZplaySpacing.s24,
                  vertical: ZplaySpacing.s8,
                ),
                child: IptvStatusLine(
                  text: _ctrl.addError ??
                      (_ctrl.statusText.isEmpty ? 'Working…' : _ctrl.statusText),
                  busy: busy,
                ),
              ),
            if (portals.isEmpty && !busy)
              const IptvEmptyState(
                icon: Icons.dns_outlined,
                title: 'No portals yet',
                body: 'Add one with its URL and login, import a JSON list, '
                    'or let ZPlay find some.',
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
                        for (final portal in portals)
                          SizedBox(
                            width: width,
                            child: _PortalCard(
                              portal: portal,
                              selected: _selected.contains(portal.key),
                              editMode: _editMode,
                              onTap: () {
                                if (_editMode) {
                                  setState(() {
                                    if (!_selected.add(portal.key)) {
                                      _selected.remove(portal.key);
                                    }
                                  });
                                } else {
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => IptvPortalBrowserPage(
                                        portal: portal,
                                      ),
                                    ),
                                  );
                                }
                              },
                            ),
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

class _SourcePicker extends StatelessWidget {
  const _SourcePicker({required this.source});

  final CatalogSource source;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<CatalogSource>(
      tooltip: 'Where to look for portals',
      color: context.tokens.surfaceOverlay,
      onSelected: IptvController.instance.setScrapeSource,
      itemBuilder: (_) => [
        for (final option in CatalogSource.values)
          PopupMenuItem<CatalogSource>(
            value: option,
            height: 40,
            child: Text(
              _label(option.name),
              style: ZplayType.label.toStyle(
                color: option == source
                    ? context.tokens.accent
                    : context.tokens.textPrimary,
              ),
            ),
          ),
      ],
      child: IgnorePointer(
        child: ExcludeFocus(
          child: PillButton(
            label: 'Source: ${_label(source.name)}',
            icon: Icons.tune_rounded,
            variant: PillVariant.secondary,
            onPressed: () {},
          ),
        ),
      ),
    );
  }

  static String _label(String name) {
    final text = name.replaceAllMapped(
      RegExp('([a-z])([A-Z])'),
      (match) => '${match[1]} ${match[2]}',
    );
    if (text.isEmpty) return text;
    return text[0].toUpperCase() + text.substring(1).toLowerCase();
  }
}

class _PortalCard extends StatelessWidget {
  const _PortalCard({
    required this.portal,
    required this.selected,
    required this.editMode,
    required this.onTap,
  });

  final VerifiedPortal portal;
  final bool selected;
  final bool editMode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final controller = IptvController.instance;
    final favorite = controller.isFavoritePortal(portal.key);
    final meta = [
      if (portal.expiry.isNotEmpty) 'Expires ${portal.expiry}',
      if (portal.maxConnections.isNotEmpty)
        '${portal.activeConnections}/${portal.maxConnections} connections',
    ].join('  ·  ');

    return FocusableCard(
      onTap: onTap,
      builder: (context, state) => AnimatedContainer(
        duration: ZplayMotion.fast,
        padding: const EdgeInsets.fromLTRB(
          ZplaySpacing.s16,
          ZplaySpacing.s12,
          ZplaySpacing.s8,
          ZplaySpacing.s12,
        ),
        decoration: BoxDecoration(
          color: selected
              ? tokens.fillStrong
              : (state.hovered ? tokens.fillHover : tokens.surface),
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
                    portal.name.isEmpty ? portal.portal.url : portal.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ZplayType.label
                        .copyWith(weight: FontWeight.w600)
                        .toStyle(color: tokens.textPrimary),
                  ),
                  const SizedBox(height: ZplaySpacing.s4),
                  Text(
                    portal.portal.url,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ZplayType.caption.toStyle(color: tokens.textMuted),
                  ),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: ZplaySpacing.s4),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ZplayType.caption
                          .toStyle(color: tokens.textSecondary),
                    ),
                  ],
                ],
              ),
            ),
            if (editMode)
              Padding(
                padding: const EdgeInsets.all(ZplaySpacing.s8),
                child: Icon(
                  selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                  size: 20,
                  color: selected ? tokens.accent : tokens.textMuted,
                ),
              )
            else
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Copy login (url:username:password)',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      Icons.copy_rounded,
                      size: 18,
                      color: tokens.textMuted,
                    ),
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(
                          text: '${portal.portal.url}:'
                              '${portal.portal.username}:'
                              '${portal.portal.password}',
                        ),
                      );
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Portal login copied')),
                        );
                      }
                    },
                  ),
                  IconButton(
                    tooltip: favorite ? 'Unfavorite' : 'Favorite',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      favorite ? Icons.star_rounded : Icons.star_border_rounded,
                      size: 20,
                      color: favorite ? tokens.accent : tokens.textMuted,
                    ),
                    onPressed: () => controller.toggleFavoritePortal(portal.key),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
