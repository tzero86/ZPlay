import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:zplay/models/subtitle/subtitle_model.dart';
import 'package:zplay/services/subtitles/subtitle_parser.dart';
import 'package:zplay/services/subtitles/subtitle_service.dart';
import '../../dpad/dpad_traversal.dart';
import '../../l10n/l10n.dart';
import '../../services/theme/app_theme_service.dart';
import '../../services/theme/design_tokens.dart';
import 'player_glass.dart';
import 'player_panel_controller.dart';
import 'player_panel_kit.dart';
import 'subtitle_cue_sync_panel.dart';

/// The side panel's Subtitles pane: the on/off toggle, sync and style tools,
/// language pills, filters and the subtitle list, with online search.
class PlayerSubtitleMenu extends StatefulWidget {
  final List<SubtitleLanguageGroup> groups;
  final List<PlayerEmbeddedSubtitle> embeddedSubtitles;
  final int? selectedEmbeddedIndex;
  final SubtitleVariant? selectedVariant;
  final bool isSubtitleEnabled;
  final String movieTitle;
  final String? imdbId;
  final int? season;
  final int? episode;
  final int? year;
  final double delaySec;
  final ValueChanged<SubtitleVariant?> onSelectVariant;
  final ValueChanged<PlayerEmbeddedSubtitle> onSelectEmbedded;
  final VoidCallback onToggleOff;
  final VoidCallback onOpenSyncBar;
  final VoidCallback onOpenStyleBar;
  final VoidCallback onOpenTextSync;
  final VoidCallback onClose;

  /// Opens the Style modal while the panel stays mounted under
  /// it. Null falls back to closing the panel and calling [onOpenStyleBar].
  final VoidCallback? onOpenStyleInPlace;

  /// The Style row's node, so the modal can hand focus back to it.
  final FocusNode? styleRowFocusNode;

  /// The loaded external subtitle's lines, for "Sync to a line". Empty hides
  /// the row, as does an embedded track (its text never reaches the app).
  final List<SubCue> cues;

  /// The playback position, read when a line is picked.
  final ValueListenable<Duration>? positionListenable;

  /// Applies a new subtitle delay in seconds (live), from the cue panel.
  final ValueChanged<double>? onDelayChanged;

  /// The live delay, so the cue panel follows changes the pane's own
  /// [delaySec] would only show on the next rebuild. Null uses [delaySec].
  final ValueListenable<double>? delayListenable;

  /// Lets Back leave the cue sub-view before the panel closes.
  final PlayerPanelController? panelController;

  const PlayerSubtitleMenu({
    super.key,
    required this.groups,
    this.embeddedSubtitles = const [],
    this.selectedEmbeddedIndex,
    this.selectedVariant,
    required this.isSubtitleEnabled,
    required this.movieTitle,
    this.imdbId,
    this.season,
    this.episode,
    this.year,
    required this.delaySec,
    required this.onSelectVariant,
    required this.onSelectEmbedded,
    required this.onToggleOff,
    required this.onOpenSyncBar,
    required this.onOpenStyleBar,
    required this.onOpenTextSync,
    required this.onClose,
    this.onOpenStyleInPlace,
    this.styleRowFocusNode,
    this.cues = const [],
    this.positionListenable,
    this.onDelayChanged,
    this.delayListenable,
    this.panelController,
  });

  @override
  State<PlayerSubtitleMenu> createState() => _PlayerSubtitleMenuState();
}

class _PlayerSubtitleMenuState extends State<PlayerSubtitleMenu> {
  String? _selectedLanguage;
  bool _filterHI = false;
  bool _filterForced = false;
  List<SubtitleLanguageGroup> _dynamicGroups = [];
  bool _isLoadingSearch = false;
  SubtitleVariant? _lastVariant;
  PlayerEmbeddedSubtitle? _lastEmbedded;
  bool _noTracksNotice = false;
  bool _syncView = false;
  final FocusNode _syncRowNode = FocusNode(debugLabel: 'syncToLineRow');

  bool get _canSyncToLine =>
      widget.selectedEmbeddedIndex == null &&
      widget.cues.isNotEmpty &&
      widget.positionListenable != null &&
      widget.onDelayChanged != null;

  late final ValueNotifier<double> _fallbackDelay = ValueNotifier(widget.delaySec);

  void _enterSyncView() {
    setState(() => _syncView = true);
    widget.panelController?.backClaim = _leaveSyncView;
  }

  void _leaveSyncView() {
    if (widget.panelController?.backClaim == _leaveSyncView) {
      widget.panelController?.backClaim = null;
    }
    if (!_syncView) return;
    setState(() => _syncView = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Dpad.giveFocus(_syncRowNode);
    });
  }

  @override
  void dispose() {
    if (widget.panelController?.backClaim == _leaveSyncView) {
      widget.panelController?.backClaim = null;
    }
    _fallbackDelay.dispose();
    _syncRowNode.dispose();
    super.dispose();
  }

  void _remember() {
    if (widget.selectedVariant != null) {
      _lastVariant = widget.selectedVariant;
      _lastEmbedded = null;
    }
    final at = widget.selectedEmbeddedIndex;
    if (at != null) {
      for (final t in widget.embeddedSubtitles) {
        if (t.index == at) {
          _lastEmbedded = t;
          _lastVariant = null;
        }
      }
    }
  }

  /// Turns subtitles back on from the toggle: the track last used, else the
  /// first one there is. False when there is nothing to turn on.
  bool _turnOn() {
    if (_lastVariant != null) {
      widget.onSelectVariant(_lastVariant);
      return true;
    }
    if (_lastEmbedded != null) {
      widget.onSelectEmbedded(_lastEmbedded!);
      return true;
    }
    for (final g in _dynamicGroups) {
      if (g.variants.isNotEmpty) {
        widget.onSelectVariant(g.variants.first);
        return true;
      }
    }
    if (widget.embeddedSubtitles.isNotEmpty) {
      widget.onSelectEmbedded(widget.embeddedSubtitles.first);
      return true;
    }
    return false;
  }

  static String cleanMediaTitle(String raw) {
    var name = raw;
    name = name.replaceAll(
      RegExp(r'\.(mkv|mp4|avi|webm|ts|mov|m4v|srt|vtt)$', caseSensitive: false),
      '',
    );
    name = name.replaceAll(RegExp(r'[._]'), ' ');
    name = name.replaceAll(
      RegExp(
        r'\b(2160p|1080p|720p|480p|4k|uhd|ds4k|webrip|web-dl|bluray|brrip|h264|x264|h265|x265|hevc|10bit|ddp5\.1|dd5\.1|atmos|aac|ac3|dts|flac|remux|hdr|dv|proper|repack|hdtv)\b',
        caseSensitive: false,
      ),
      ' ',
    );
    name = name.replaceAll(RegExp(r'-[a-zA-Z0-9]+$'), '');
    return name.trim().replaceAll(RegExp(r'\s+'), ' ');
  }

  @override
  void initState() {
    super.initState();
    _dynamicGroups = List.from(widget.groups);
    _remember();
    if (widget.selectedEmbeddedIndex != null) {
      _selectedLanguage = '__embedded__';
    } else if (widget.selectedVariant != null) {
      _selectedLanguage = widget.selectedVariant!.language;
    } else if (_dynamicGroups.isNotEmpty) {
      final hasEn = _dynamicGroups
          .where(
            (g) =>
                g.language.toLowerCase() == 'english' ||
                g.language.toLowerCase() == 'en',
          )
          .firstOrNull;
      _selectedLanguage = hasEn?.language ?? _dynamicGroups.first.language;
    } else if (widget.embeddedSubtitles.isNotEmpty) {
      _selectedLanguage = '__embedded__';
    } else {
      _selectedLanguage = '__all__';
    }

    if (_dynamicGroups.isEmpty && widget.embeddedSubtitles.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchOnline();
      });
    }
  }

  @override
  void didUpdateWidget(PlayerSubtitleMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    _remember();
    _fallbackDelay.value = widget.delaySec;
    if (_syncView && !_canSyncToLine) {
      _syncView = false;
      if (widget.panelController?.backClaim == _leaveSyncView) {
        widget.panelController?.backClaim = null;
      }
    }
    if (widget.groups.isNotEmpty && widget.groups != oldWidget.groups) {
      setState(() {
        _dynamicGroups = _mergeGroups(_dynamicGroups, widget.groups);
        if (_selectedLanguage == null ||
            _selectedLanguage == '__all__' ||
            (_selectedLanguage == '__embedded__' &&
                widget.selectedEmbeddedIndex == null)) {
          final hasEn = _dynamicGroups
              .where(
                (g) =>
                    g.language.toLowerCase() == 'english' ||
                    g.language.toLowerCase() == 'en',
              )
              .firstOrNull;
          _selectedLanguage = hasEn?.language ?? _dynamicGroups.first.language;
        }
      });
    }
  }

  static List<SubtitleLanguageGroup> _mergeGroups(
    List<SubtitleLanguageGroup> base,
    List<SubtitleLanguageGroup> additional,
  ) {
    final Map<String, List<SubtitleVariant>> map = {};
    for (final g in base) {
      map.putIfAbsent(g.language, () => []).addAll(g.variants);
    }
    for (final g in additional) {
      final list = map.putIfAbsent(g.language, () => []);
      for (final v in g.variants) {
        if (!list.any((existing) => existing.downloadUrl == v.downloadUrl)) {
          list.add(v);
        }
      }
    }
    final sortedKeys = map.keys.toList()..sort((a, b) => a.compareTo(b));
    return sortedKeys
        .map(
          (lang) => SubtitleLanguageGroup(language: lang, variants: map[lang]!),
        )
        .toList();
  }

  Future<void> _searchOnline() async {
    setState(() => _isLoadingSearch = true);
    try {
      int? year = widget.year;
      final rawTitle = widget.movieTitle;
      if (year == null) {
        final yMatch = RegExp(r'\b(19\d\d|20\d\d)\b').firstMatch(rawTitle);
        if (yMatch != null) year = int.tryParse(yMatch.group(1)!);
      }

      final query = cleanMediaTitle(rawTitle);

      debugPrint(
        '[PlayerSubtitleMenu] Searching subtitles online for: "$query" (year: $year, imdb: ${widget.imdbId})',
      );
      final results = await SubtitleService().fetchAllSubtitles(
        query,
        imdbId: widget.imdbId,
        season: widget.season,
        episode: widget.episode,
        year: year,
      );
      debugPrint(
        '[PlayerSubtitleMenu] Found ${results.length} subtitle language groups',
      );
      if (mounted) {
        setState(() {
          _dynamicGroups = _mergeGroups(widget.groups, results);
          if (_dynamicGroups.isNotEmpty && _selectedLanguage == null) {
            _selectedLanguage = _dynamicGroups.first.language;
          }
        });
      }
    } catch (e) {
      debugPrint('[PlayerSubtitleMenu] search error: $e');
    } finally {
      if (mounted) setState(() => _isLoadingSearch = false);
    }
  }

  /// The flag for a language label.
  ///
  /// The labels arriving here are English names since the subtitle providers
  /// moved onto one shared reader (`utils/language_names.dart`), so a leader
  /// table comes first: a substring test on prose is wrong — "Bulgarian" and
  /// "Hungarian" both contain `ar`, and a Bulgarian track would wear the Saudi
  /// flag. Short codes still fall through to the prefix table, which is what an
  /// embedded track's own `eng` / `ara` tag needs.
  static const Map<String, String> _flagByLanguage = {
    'english': '🇺🇸',
    'arabic': '🇸🇦',
    'spanish': '🇪🇸',
    'french': '🇫🇷',
    'german': '🇩🇪',
    'italian': '🇮🇹',
    'portuguese': '🇧🇷',
    'portuguese (br)': '🇧🇷',
    'russian': '🇷🇺',
    'japanese': '🇯🇵',
    'korean': '🇰🇷',
    'chinese': '🇨🇳',
    'hindi': '🇮🇳',
    'turkish': '🇹🇷',
  };

  static const Map<String, String> _flagByCodePrefix = {
    'en': '🇺🇸',
    'ar': '🇸🇦',
    'es': '🇪🇸',
    'fr': '🇫🇷',
    'de': '🇩🇪',
    'it': '🇮🇹',
    'pt': '🇧🇷',
    'ru': '🇷🇺',
    'ja': '🇯🇵',
    'ko': '🇰🇷',
    'zh': '🇨🇳',
    'hi': '🇮🇳',
    'tr': '🇹🇷',
  };

  String _getLanguageEmoji(String lang) {
    final l = lang.trim().toLowerCase();
    final named = _flagByLanguage[l];
    if (named != null) return named;
    if (l.isNotEmpty && l.length <= 3) {
      for (final entry in _flagByCodePrefix.entries) {
        if (l.startsWith(entry.key)) return entry.value;
      }
    }
    return '🌐';
  }

  List<SubtitleVariant> _getFilteredVariants() {
    List<SubtitleVariant> all = [];
    if (_selectedLanguage == '__all__' || _selectedLanguage == null) {
      all = _dynamicGroups.expand((g) => g.variants).toList();
    } else {
      final g = _dynamicGroups.firstWhere(
        (group) => group.language == _selectedLanguage,
        orElse: () => SubtitleLanguageGroup(language: '', variants: []),
      );
      all = g.variants;
    }

    return all.where((v) {
      if (_filterHI &&
          !(v.title.contains('[CC]') ||
              v.title.contains('SDH') ||
              v.title.contains('HI'))) {
        return false;
      }
      if (_filterForced && !v.title.toLowerCase().contains('forced')) {
        return false;
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final totalVariantsCount = _dynamicGroups.fold<int>(
      0,
      (sum, g) => sum + g.variants.length,
    );
    final isOff =
        !widget.isSubtitleEnabled ||
        (widget.selectedVariant == null &&
            widget.selectedEmbeddedIndex == null);
    final filteredVariants = _getFilteredVariants();
    return _buildHosted(isOff, filteredVariants, totalVariantsCount);
  }

  void _closeThen(VoidCallback open) {
    widget.onClose();
    open();
  }

  static void _noop() {}

  Widget _buildHosted(
    bool isOff,
    List<SubtitleVariant> filteredVariants,
    int totalVariantsCount,
  ) {
    final embeddedSelected = widget.selectedEmbeddedIndex != null;
    if (_syncView && _canSyncToLine) {
      return SubtitleCueSyncPanel(
        cues: widget.cues,
        position: widget.positionListenable!,
        delay: widget.delayListenable ?? _fallbackDelay,
        onDelayChanged: widget.onDelayChanged!,
        onBack: _leaveSyncView,
      );
    }
    final entries = _languageEntries(totalVariantsCount: totalVariantsCount);
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: ZplaySpacing.s8),
      children: [
        PanelRow(
          icon: Icons.refresh_rounded,
          label: 'Refresh online subtitles',
          value: _isLoadingSearch ? 'Searching...' : null,
          onTap: () {
            if (!_isLoadingSearch) _searchOnline();
          },
        ),
        PanelToggle(
          label: 'Subtitles',
          value: !isOff,
          onChanged: (_) {
            if (!isOff) {
              widget.onToggleOff();
              widget.onClose();
            } else if (_turnOn()) {
              widget.onClose();
            } else {
              setState(() => _noTracksNotice = true);
            }
          },
        ),
        if (_noTracksNotice && isOff)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: ZplaySpacing.s12,
              vertical: ZplaySpacing.s4,
            ),
            child: Text(
              'No subtitles available.',
              style: ZplayType.bodySmall
                  .copyWith(size: 12.5)
                  .toStyle(color: PlayerTheme.inkMuted),
            ),
          ),
        const PanelCaption('TOOLS'),
        if (!embeddedSelected)
          PanelRow(
            icon: Icons.timer_outlined,
            label: 'Subtitle sync',
            value: widget.delaySec != 0
                ? '${widget.delaySec.toStringAsFixed(1)}s'
                : null,
            onTap: () => _closeThen(widget.onOpenSyncBar),
          ),
        if (_canSyncToLine)
          PanelRow(
            icon: Icons.format_list_bulleted_rounded,
            label: l10nOf(context).playerSyncToLine,
            focusNode: _syncRowNode,
            onTap: _enterSyncView,
          ),
        PanelRow(
          icon: Icons.tune_rounded,
          label: 'Subtitle appearance',
          focusNode: widget.styleRowFocusNode,
          onTap: () => widget.onOpenStyleInPlace != null
              ? widget.onOpenStyleInPlace!()
              : _closeThen(widget.onOpenStyleBar),
        ),
        if (!embeddedSelected)
          PanelRow(
            icon: Icons.text_fields_rounded,
            label: 'Speech text sync',
            onTap: () => _closeThen(widget.onOpenTextSync),
          ),
        if (entries.isNotEmpty) ...[
          const PanelCaption('LANGUAGE'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: ZplaySpacing.s12),
            child: Wrap(spacing: 6, runSpacing: 6, children: entries),
          ),
        ],
        if (_selectedLanguage != '__embedded__') ...[
          const SizedBox(height: ZplaySpacing.s8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: ZplaySpacing.s8),
            child: Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [
                PlayerToggleChip(
                  active: _filterHI,
                  label: 'HI / CC',
                  onClick: () => setState(() => _filterHI = !_filterHI),
                ),
                PlayerToggleChip(
                  active: _filterForced,
                  label: 'Forced',
                  onClick: () =>
                      setState(() => _filterForced = !_filterForced),
                ),
              ],
            ),
          ),
        ],
        const PanelCaption('SUBTITLES'),
        if (_selectedLanguage == '__embedded__')
          for (final track in widget.embeddedSubtitles)
            PanelRow(
                label: track.title,
                value: [
                  if (track.language != null && track.language!.isNotEmpty)
                    track.language!.toUpperCase(),
                  if (track.codec != null && track.codec!.isNotEmpty)
                    track.codec!.toUpperCase(),
                ].join(' · '),
                selected:
                    widget.isSubtitleEnabled &&
                    widget.selectedEmbeddedIndex == track.index,
                onTap: () {
                  widget.onSelectEmbedded(track);
                  widget.onClose();
                },
              )
        else if (_isLoadingSearch && filteredVariants.isEmpty)
          Padding(
            padding: const EdgeInsets.all(ZplaySpacing.s16),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(
                    color: PlayerTheme.accent,
                    strokeWidth: 2.5,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Searching subtitles...',
                    style: ZplayType.bodySmall.toStyle(
                      color: PlayerTheme.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
          )
        else if (filteredVariants.isEmpty)
          Padding(
            padding: const EdgeInsets.all(ZplaySpacing.s16),
            child: Center(
              child: Text(
                'No subtitles available.',
                style: ZplayType.bodySmall
                    .copyWith(size: 12.5)
                    .toStyle(color: PlayerTheme.inkMuted),
              ),
            ),
          )
        else ...[
          if (_isLoadingSearch)
            const PanelRow(
              label: 'Searching additional subtitles online...',
              onTap: _noop,
            ),
          for (final variant in filteredVariants)
            PanelRow(
                label: variant.title,
                value: [
                  variant.providerName.toUpperCase(),
                  if (variant.format.isNotEmpty) variant.format.toUpperCase(),
                  if (_selectedLanguage == '__all__' &&
                      variant.language.isNotEmpty)
                    variant.language,
                ].join(' · '),
                selected:
                    widget.isSubtitleEnabled &&
                    widget.selectedVariant?.downloadUrl == variant.downloadUrl,
                onTap: () {
                  widget.onSelectVariant(variant);
                  widget.onClose();
                },
              ),
        ],
      ],
    );
  }

  /// Embedded, All, then one pill per detected language.
  List<Widget> _languageEntries({required int totalVariantsCount}) {
    return [
      if (widget.embeddedSubtitles.isNotEmpty)
        _languageItem(
          label: 'Embedded',
          selected: _selectedLanguage == '__embedded__',
          icon: _emojiIcon('⚡'),
          count: widget.embeddedSubtitles.length,
          onTap: () => setState(() => _selectedLanguage = '__embedded__'),
        ),
      if (_dynamicGroups.isNotEmpty) ...[
        _languageItem(
          label: 'All',
          selected: _selectedLanguage == '__all__',
          icon: _emojiIcon('🌐'),
          count: totalVariantsCount,
          onTap: () => setState(() => _selectedLanguage = '__all__'),
        ),
        for (final g in _dynamicGroups)
          _languageItem(
            label: g.language,
            selected: _selectedLanguage == g.language,
            icon: _emojiIcon(_getLanguageEmoji(g.language)),
            count: g.variants.length,
            onTap: () => setState(() => _selectedLanguage = g.language),
          ),
      ],
    ];
  }

  Widget _emojiIcon(String emoji) =>
      Text(emoji, style: ZplayType.caption.toStyle());

  /// One language pill, with its count badge.
  Widget _languageItem({
    required String label,
    required bool selected,
    Widget? icon,
    int? count,
    required VoidCallback onTap,
  }) {
    final tokens = AppThemeService.currentTokens;

    return FocusableInkWell(
      borderRadius: ZplayRadius.lgAll,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? PlayerTheme.accent.withValues(alpha: 0.35)
              : PlayerTheme.raised,
          borderRadius: ZplayRadius.lgAll,
          border: Border.all(
            color: selected ? PlayerTheme.accent : PlayerTheme.edgeSoft,
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[icon, const SizedBox(width: 5)],
            Text(
              label,
              style: ZplayType.caption
                  .copyWith(
                    size: 11.5,
                    weight: selected ? FontWeight.w700 : FontWeight.w500,
                  )
                  .toStyle(
                    color: selected ? PlayerTheme.ink : PlayerTheme.inkMuted,
                  ),
            ),
            if (count != null) ...[
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 5,
                  vertical: 1,
                ),
                decoration: BoxDecoration(
                  color: selected
                      ? PlayerTheme.accent
                      : PlayerTheme.surfaceHover,
                  borderRadius: ZplayRadius.fullAll,
                ),
                child: Text(
                  '$count',
                  style: ZplayType.overline
                      .copyWith(size: 9.5, weight: FontWeight.w700)
                      .toStyle(
                        color: selected
                            ? tokens.onAccent
                            : PlayerTheme.inkSubtle,
                      ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
