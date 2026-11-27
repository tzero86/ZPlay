/// The Subtitles pane hosted in the side panel: same callbacks as the floating
/// menu, kit rows, one scrolling column, Tools rows reachable first.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/models/subtitle/subtitle_model.dart';
import 'package:zplay/services/subtitles/subtitle_parser.dart';
import 'package:zplay/widgets/common/focusable_card.dart';
import 'package:zplay/widgets/player/player_panel_controller.dart';
import 'package:zplay/widgets/player/player_panel_kit.dart';
import 'package:zplay/widgets/player/player_sub_style_modal.dart';
import 'package:zplay/widgets/player/player_subtitle_menu.dart';

import '../dpad/support/focus_probe.dart';

SubtitleVariant _v(String title, {String lang = 'English'}) => SubtitleVariant(
  providerName: 'OpenSubtitles',
  language: lang,
  title: title,
  downloadUrl: 'https://example.invalid/$title.srt',
  format: 'srt',
);

List<SubtitleLanguageGroup> _groups({int count = 3}) => [
  SubtitleLanguageGroup(
    language: 'English',
    variants: [for (var i = 0; i < count; i++) _v('Variant $i')],
  ),
  SubtitleLanguageGroup(language: 'French', variants: [_v('Fr one', lang: 'French')]),
];

const _embedded = [
  PlayerEmbeddedSubtitle(index: 0, title: 'Track zero', language: 'eng', codec: 'subrip'),
  PlayerEmbeddedSubtitle(index: 1, title: 'Track one', language: 'fra'),
];

class _Calls {
  final selected = <SubtitleVariant?>[];
  final embedded = <PlayerEmbeddedSubtitle>[];
  var off = 0;
  var sync = 0;
  var style = 0;
  var speech = 0;
  var closed = 0;
}

PlayerSubtitleMenu _menu(
  _Calls c, {
  List<SubtitleLanguageGroup>? groups,
  List<PlayerEmbeddedSubtitle> embedded = const [],
  int? embeddedIndex,
  SubtitleVariant? selected,
  List<SubCue> cues = const [],
  ValueListenable<Duration>? position,
  ValueChanged<double>? onDelay,
  PlayerPanelController? panelController,
}) => PlayerSubtitleMenu(
  panelController: panelController,
  cues: cues,
  positionListenable: position,
  onDelayChanged: onDelay,
  groups: groups ?? _groups(),
  embeddedSubtitles: embedded,
  selectedEmbeddedIndex: embeddedIndex,
  selectedVariant: selected,
  isSubtitleEnabled: true,
  movieTitle: 'A title',
  delaySec: 0,
  onSelectVariant: c.selected.add,
  onSelectEmbedded: c.embedded.add,
  onToggleOff: () => c.off++,
  onOpenSyncBar: () => c.sync++,
  onOpenStyleBar: () => c.style++,
  onOpenTextSync: () => c.speech++,
  onClose: () => c.closed++,
);

Future<void> _mount(
  WidgetTester tester,
  Widget pane, {
  Size size = const Size(960, 540),
  double width = 400,
  Widget? above,
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    dpadHost(
      MediaQuery(
        data: MediaQueryData(size: size, textScaler: TextScaler.linear(textScale)),
        child: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              height: size.height,
              child: Column(
                children: [?above, Expanded(child: pane)],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await enterRemoteMode(tester);
}

Widget _strip(FocusNode node) => FocusableCard(
  focusNode: node,
  onTap: () {},
  builder: (_, _) => const SizedBox(height: 44, child: Text('strip')),
);

/// The text shown inside whatever holds primary focus.
String _focusedText() {
  final out = <String>[];
  void visit(Element e) {
    final w = e.widget;
    if (w is Text && w.data != null) out.add(w.data!);
    e.visitChildElements(visit);
  }

  FocusManager.instance.primaryFocus?.context?.visitChildElements(visit);
  return out.join('|');
}

Future<void> _key(WidgetTester tester, LogicalKeyboardKey k) async {
  await tester.sendKeyEvent(k);
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  testWidgets('hosted pane lists embedded tracks then groups and selecting '
      'calls the matching callback', (tester) async {
    final c = _Calls();
    await _mount(tester, _menu(c, embedded: _embedded, embeddedIndex: 0));
    // Embedded is the active category: its tracks are listed.
    expect(find.text('Track zero'), findsOneWidget);
    await tester.tap(find.text('Track one'));
    expect(c.embedded.single.index, 1);
    expect(c.closed, 1);

    // The language pills carry the groups; picking one lists its variants.
    await tester.tap(find.text('English'));
    await tester.pump();
    expect(find.text('Variant 1'), findsOneWidget);
    await tester.tap(find.text('Variant 1'));
    expect(c.selected.single!.title, 'Variant 1');
    await tester.tap(find.text('French'));
    await tester.pump();
    expect(find.text('Variant 1'), findsNothing);
    expect(find.text('Fr one'), findsOneWidget);
  });

  testWidgets('the off toggle calls onToggleOff', (tester) async {
    final c = _Calls();
    await _mount(tester, _menu(c, selected: _groups().first.variants.first));
    await tester.tap(find.text('Subtitles'));
    expect(c.off, 1);
  });

  testWidgets('Sync, Style and Speech sync rows call onOpenSyncBar, '
      'onOpenStyleBar, onOpenTextSync', (tester) async {
    final c = _Calls();
    await _mount(tester, _menu(c));
    await tester.tap(find.text('Subtitle sync'));
    await tester.tap(find.text('Subtitle appearance'));
    await tester.tap(find.text('Speech text sync'));
    expect((c.sync, c.style, c.speech), (1, 1, 1));
    expect(c.closed, 3, reason: 'each entry closes the panel as the menu did');
  });

  testWidgets('Down from the tab strip reaches the Tools rows before the '
      'list', (tester) async {
    final c = _Calls();
    final strip = FocusNode();
    addTearDown(strip.dispose);
    await _mount(
      tester,
      _menu(c),
      above: _strip(strip),
    );
    strip.requestFocus();
    await tester.pump();
    bool on(String t) => _focusedText().contains(t);
    expect(strip.hasFocus, isTrue);
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(on('Refresh online subtitles'), isTrue, reason: _focusedText());
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(on('Subtitles'), isTrue, reason: _focusedText());
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(on('Subtitle sync'), isTrue, reason: _focusedText());
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(on('Subtitle appearance'), isTrue, reason: _focusedText());
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(on('Speech text sync'), isTrue, reason: _focusedText());
  });

  testWidgets('walking Down through 60 variants scrolls the focused row into '
      'view and reaches the last', (tester) async {
    final c = _Calls();
    final strip = FocusNode();
    addTearDown(strip.dispose);
    await _mount(
      tester,
      _menu(c, groups: _groups(count: 60)),
      above: _strip(strip),
    );
    strip.requestFocus();
    await tester.pump();
    for (var i = 0; i < 90; i++) {
      await _key(tester, LogicalKeyboardKey.arrowDown);
    }
    final last = find.text('Variant 59');
    expect(last, findsOneWidget);
    expect(_focusedText(), contains('Variant 59'));
    final rect = tester.getRect(last);
    expect(rect.bottom, lessThanOrEqualTo(540));
    expect(rect.top, greaterThanOrEqualTo(0));
  });

  testWidgets('a hosted pane has one Scrollable, not two', (tester) async {
    await _mount(tester, _menu(_Calls(), groups: _groups(count: 60)));
    expect(find.byType(Scrollable), findsOneWidget);
  });

  testWidgets('the empty state and the loading state still render', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      dpadHost(
        Scaffold(body: SizedBox(width: 400, child: _menu(_Calls(), groups: const []))),
      ),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('No subtitles available.'), findsOneWidget);
    expect(find.text('Refresh online subtitles'), findsOneWidget);
  });

  PlayerSubtitleMenu custom(
    _Calls c, {
    required bool enabled,
    List<SubtitleLanguageGroup>? groups,
    SubtitleVariant? selected,
    VoidCallback? inPlace,
    FocusNode? styleNode,
  }) => PlayerSubtitleMenu(
    groups: groups ?? _groups(),
    selectedVariant: selected,
    isSubtitleEnabled: enabled,
    movieTitle: 'A title',
    delaySec: 0,
    onSelectVariant: c.selected.add,
    onSelectEmbedded: c.embedded.add,
    onToggleOff: () => c.off++,
    onOpenSyncBar: () => c.sync++,
    onOpenStyleBar: () => c.style++,
    onOpenTextSync: () => c.speech++,
    onClose: () => c.closed++,
    onOpenStyleInPlace: inPlace,
    styleRowFocusNode: styleNode,
  );

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('toggling on re-selects the last used track', (tester) async {
    final c = _Calls();
    final last = _v('Variant 1');
    final on = ValueNotifier(true);
    addTearDown(on.dispose);
    await _mount(
      tester,
      ValueListenableBuilder<bool>(
        valueListenable: on,
        builder: (_, v, _) =>
            custom(c, enabled: v, selected: v ? last : null),
      ),
    );
    await settle(tester);
    on.value = false;
    await tester.pump();
    await tester.tap(find.byType(PanelToggle));
    await tester.pump();
    expect(c.selected.single?.title, 'Variant 1');
    expect(c.closed, 1);
  });

  testWidgets('toggling on with no history picks the first available track', (
    tester,
  ) async {
    final c = _Calls();
    await _mount(tester, custom(c, enabled: false));
    await settle(tester);
    await tester.tap(find.byType(PanelToggle));
    await tester.pump();
    expect(c.selected.single?.title, 'Variant 0');
  });

  testWidgets('toggling on with nothing available stays off and says so', (
    tester,
  ) async {
    final c = _Calls();
    await _mount(tester, custom(c, enabled: false, groups: const []));
    await settle(tester);
    await tester.tap(find.byType(PanelToggle));
    await tester.pump();
    expect(c.selected, isEmpty);
    expect(c.embedded, isEmpty);
    expect(c.closed, 0);
    expect(find.text('No subtitles available.'), findsWidgets);
  });

  testWidgets('the Style row opens in place without closing the panel', (
    tester,
  ) async {
    final c = _Calls();
    var inPlace = 0;
    await _mount(tester, custom(c, enabled: true, inPlace: () => inPlace++));
    await settle(tester);
    await tester.tap(find.text('Subtitle appearance'));
    await tester.pump();
    expect(inPlace, 1);
    expect(c.closed, 0);
    expect(c.style, 0);
    await tester.tap(find.text('Subtitle sync'));
    await tester.pump();
    expect(c.closed, 1, reason: 'Sync still closes the panel');
    expect(c.sync, 1);
  });

  testWidgets('style modal returns focus to the Style row when dropped by Back', (
    tester,
  ) async {
    final onError = FlutterError.onError;
    FlutterError.onError = (d) {
      if (!d.exceptionAsString().contains('overflowed')) onError?.call(d);
    };
    addTearDown(() => FlutterError.onError = onError);
    final row = FocusNode();
    addTearDown(row.dispose);
    final showModal = ValueNotifier(false);
    addTearDown(showModal.dispose);
    final c = _Calls();
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      dpadHost(
        Scaffold(
          body: Stack(
            children: [
              SizedBox(
                width: 400,
                child: custom(c, enabled: true, styleNode: row),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: showModal,
                builder: (_, on, _) => on
                    ? PlayerSubStyleModal(onClose: () {}, returnFocus: row)
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
    await enterRemoteMode(tester);
    await settle(tester);
    expect(row.hasFocus, isFalse);
    showModal.value = true;
    await tester.pump();
    showModal.value = false;
    await tester.pump();
    await tester.pump();
    expect(row.hasFocus, isTrue);
  });

  testWidgets('style modal restores focus to returnFocus on close', (
    tester,
  ) async {
    final back = FocusNode();
    final other = FocusNode();
    addTearDown(back.dispose);
    addTearDown(other.dispose);
    var closed = 0;
    // The modal's own header overflows by a few px under the test font; that
    // is not what this test pins.
    final onError = FlutterError.onError;
    FlutterError.onError = (d) {
      if (!d.exceptionAsString().contains('overflowed')) onError?.call(d);
    };
    addTearDown(() => FlutterError.onError = onError);
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      dpadHost(
        Scaffold(
          body: Stack(
            children: [
              Focus(focusNode: back, child: const SizedBox(width: 10, height: 10)),
              Focus(focusNode: other, child: const SizedBox(width: 10, height: 10)),
              PlayerSubStyleModal(onClose: () => closed++, returnFocus: back),
            ],
          ),
        ),
      ),
    );
    await enterRemoteMode(tester);
    other.requestFocus();
    await tester.pump();
    expect(back.hasFocus, isFalse);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pump();
    expect(closed, 1);
    expect(back.hasFocus, isTrue);
  });

  testWidgets('at 360x640 and 200 percent text no row overflows', (
    tester,
  ) async {
    await _mount(
      tester,
      _menu(
        _Calls(),
        embedded: _embedded,
        embeddedIndex: 0,
        groups: _groups(count: 8),
      ),
      size: const Size(360, 640),
      width: 340,
      textScale: 2,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('English'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  group('Sync to a line', () {
    final cues = [
      for (var i = 0; i < 10; i++) SubCue(start: i * 4.0, end: i * 4.0 + 3, text: 'Line $i'),
    ];
    final pos = ValueNotifier(const Duration(seconds: 9));

    PlayerSubtitleMenu menu(_Calls c, {List<SubCue>? cs, int? embeddedIndex, ValueChanged<double>? onDelay, PlayerPanelController? pc}) =>
        _menu(
          c,
          embedded: _embedded,
          embeddedIndex: embeddedIndex,
          selected: embeddedIndex == null ? _groups().first.variants.first : null,
          cues: cs ?? cues,
          position: pos,
          onDelay: onDelay ?? (_) {},
          panelController: pc,
        );

    testWidgets('Sync to a line row appears under Subtitle sync for an external subtitle with cues', (tester) async {
      await _mount(tester, menu(_Calls()));
      expect(find.text('Sync to a line'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Sync to a line')).dy,
        greaterThan(tester.getTopLeft(find.text('Subtitle sync')).dy),
      );
      expect(
        tester.getTopLeft(find.text('Sync to a line')).dy,
        lessThan(tester.getTopLeft(find.text('Subtitle appearance')).dy),
      );
    });

    testWidgets('Sync to a line row is hidden for an embedded track and when cues are empty', (tester) async {
      await _mount(tester, menu(_Calls(), embeddedIndex: 0));
      expect(find.text('Sync to a line'), findsNothing);
      await _mount(tester, menu(_Calls(), cs: const []));
      expect(find.text('Sync to a line'), findsNothing);
    });

    testWidgets('selecting Sync to a line swaps the body and Back returns focus to the row', (tester) async {
      final calls = <double>[];
      await _mount(tester, menu(_Calls(), onDelay: calls.add));
      await tester.tap(find.text('Sync to a line'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Subtitle sync'), findsNothing);
      expect(find.text('Line 2'), findsOneWidget);
      await tester.tap(find.text('Line 3'));
      await tester.pump();
      expect(calls.single, -3.0);
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Subtitle sync'), findsOneWidget);
      expect(_focusedText(), contains('Sync to a line'));
    });

    testWidgets('system Back leaves the sub-view first and keeps the panel open', (tester) async {
      final pc = PlayerPanelController();
      var closed = 0;
      await _mount(
        tester,
        PopScope(
          canPop: false,
          onPopInvokedWithResult: (_, _) {
            if (!pc.handleBack()) closed++;
          },
          child: menu(_Calls(), pc: pc),
        ),
      );
      await tester.tap(find.text('Sync to a line'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Line 2'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 100));
      expect(closed, 0);
      expect(find.text('Subtitle sync'), findsOneWidget);
      expect(_focusedText(), contains('Sync to a line'));
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(closed, 1);
    });

    testWidgets('the sub-view resets when the cues become empty', (tester) async {
      var cs = cues;
      late StateSetter set;
      await _mount(
        tester,
        StatefulBuilder(builder: (context, s) {
          set = s;
          return menu(_Calls(), cs: cs);
        }),
      );
      await tester.tap(find.text('Sync to a line'));
      await tester.pump(const Duration(milliseconds: 100));
      set(() => cs = const []);
      await tester.pump();
      set(() => cs = cues);
      await tester.pump();
      expect(find.text('Subtitle sync'), findsOneWidget);
    });

    testWidgets('existing Sync, Style and Speech sync rows still call their callbacks', (tester) async {
      final c = _Calls();
      await _mount(tester, menu(c));
      await tester.tap(find.text('Subtitle sync'));
      await tester.tap(find.text('Subtitle appearance'));
      await tester.tap(find.text('Speech text sync'));
      expect((c.sync, c.style, c.speech), (1, 1, 1));
    });
  });
}
