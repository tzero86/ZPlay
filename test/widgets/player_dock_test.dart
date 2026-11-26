/// The bottom dock: [PlayerTransport] restyled after VyseTV's `PlayerDock`, with
/// ZPlay's left-to-right control order kept for the D-pad sweep, a solid play
/// key, the tools in one capsule, and a height the screen can reserve.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';

import 'package:zplay/models/player/player_chapter.dart';
import 'package:zplay/services/theme/glass_settings.dart';
import 'package:zplay/widgets/common/focusable_card.dart';
import 'package:zplay/widgets/player/player_seek_bar.dart';
import 'package:zplay/widgets/player/player_transport.dart';

class _Dock {
  final FocusNode entry = FocusNode(debugLabel: 'PlayerHudEntry');
  final ValueNotifier<Duration> position = ValueNotifier(
    const Duration(minutes: 1),
  );
  final ValueNotifier<Duration?> buffered = ValueNotifier(null);

  void dispose() {
    entry.dispose();
    position.dispose();
    buffered.dispose();
  }

  /// Every optional callback set, as `player_transport_focus_test.dart`'s
  /// series harness passes them.
  Widget widget({
    bool isPlaying = true,
    List<PlayerChapter> chapters = const <PlayerChapter>[],
    bool ticking = true,
  }) => PlayerTransport(
    isPlaying: isPlaying,
    positionListenable: position,
    duration: const Duration(minutes: 10),
    bufferedListenable: buffered,
    volume: 1.0,
    isMuted: false,
    playbackRate: 1.0,
    isSubtitlesActive: false,
    isSubSyncActive: false,
    isAudioActive: false,
    isFullscreen: false,
    hasPrevEpisode: true,
    hasNextEpisode: true,
    entryFocusNode: entry,
    chapters: chapters,
    ticking: ticking,
    onPlayPause: () {},
    onSeek: (_) {},
    onSeekBack10: () {},
    onSeekForward10: () {},
    onVolumeChanged: (_) {},
    onToggleMute: () {},
    onToggleEpisodes: () {},
    onToggleAspectMenu: () {},
    onToggleSpeedMenu: () {},
    onToggleAudioMenu: () {},
    onToggleSubtitleMenu: () {},
    onToggleSubSync: () {},
    onToggleFullscreen: () {},
    onPrevEpisode: () {},
    onNextEpisode: () {},
  );
}

Widget _host(Widget dock) => MaterialApp(
  home: Scaffold(
    body: Column(mainAxisAlignment: MainAxisAlignment.end, children: [dock]),
  ),
);

Future<_Dock> _pump(
  WidgetTester tester, {
  double width = 960,
  bool isPlaying = true,
  List<PlayerChapter> chapters = const <PlayerChapter>[],
  bool ticking = true,
}) async {
  tester.view.physicalSize = Size(width * 2, 1080);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  final dock = _Dock();
  addTearDown(dock.dispose);
  await tester.pumpWidget(
    _host(dock.widget(isPlaying: isPlaying, chapters: chapters, ticking: ticking)),
  );
  await tester.pump();
  return dock;
}

const _tools = <String>[
  'Episodes',
  'Aspect Ratio (C)',
  'Playback Speed',
  'Audio Tracks',
  'Subtitles',
  'Subtitle Sync',
  'Fullscreen (F)',
];

Finder _playKey(_Dock dock) => find.byWidgetPredicate(
  (w) => w is FocusableCard && w.focusNode == dock.entry,
);

void main() {
  testWidgets('the dock keeps its controls in left-to-right order', (
    tester,
  ) async {
    final dock = await _pump(tester);

    final lefts = [
      for (final label in ['Seek -10s', 'Seek +10s', 'Mute', ..._tools])
        tester.getRect(find.byTooltip(label)).left,
    ];
    for (var i = 1; i < lefts.length; i++) {
      expect(lefts[i], greaterThan(lefts[i - 1]), reason: 'control $i');
    }
    expect(
      tester.getRect(_playKey(dock)).right,
      lessThanOrEqualTo(tester.getRect(find.byTooltip('Seek -10s')).left),
      reason: 'the play key leads the row',
    );
  });

  testWidgets('the play key keeps the HUD entry node and swaps its icon', (
    tester,
  ) async {
    final dock = await _pump(tester);
    expect(_playKey(dock), findsOneWidget);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);

    await tester.pumpWidget(_host(dock.widget(isPlaying: false)));
    await tester.pump(const Duration(milliseconds: 130));
    await tester.pump();
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
  });

  testWidgets('the play key draws no glass lens even with glass on', (
    tester,
  ) async {
    final glassWas = GlassSettings.enabled.value;
    GlassSettings.enabled.value = true;
    addTearDown(() => GlassSettings.enabled.value = glassWas);

    final dock = await _pump(tester);
    expect(
      find.descendant(
        of: _playKey(dock),
        matching: find.byType(LiquidGlassLens),
      ),
      findsNothing,
    );
  });

  testWidgets('the tools sit in one capsule', (tester) async {
    await _pump(tester);
    final capsule = find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_ToolCapsule',
    );
    Element capsuleOf(String tooltip) => find
        .ancestor(of: find.byTooltip(tooltip), matching: capsule)
        .evaluate()
        .single;

    final shared = capsuleOf('Subtitles');
    for (final tool in _tools) {
      expect(capsuleOf(tool), same(shared), reason: tool);
    }
  });

  testWidgets('reservedHeight covers the rendered dock', (tester) async {
    await _pump(tester);
    expect(
      tester.getSize(find.byType(PlayerTransport)).height,
      lessThanOrEqualTo(PlayerTransport.reservedHeight(compact: false)),
    );

    await _pump(tester, width: 600);
    expect(
      tester.getSize(find.byType(PlayerTransport)).height,
      lessThanOrEqualTo(PlayerTransport.reservedHeight(compact: true)),
    );
  });

  testWidgets('the dock passes chapters and ticking to the rail', (
    tester,
  ) async {
    final chapters = [
      const PlayerChapter(Duration.zero, 'Opening'),
      const PlayerChapter(Duration(minutes: 5), 'Middle'),
    ];
    await _pump(tester, chapters: chapters, ticking: false);
    final bar = tester.widget<PlayerSeekBar>(find.byType(PlayerSeekBar));
    expect(bar.chapters, same(chapters));
    expect(bar.ticking, isFalse);
  });
}
