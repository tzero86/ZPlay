/// The Subtitles pane hosted in the side panel: same callbacks as the floating
/// menu, kit rows, one scrolling column, Tools rows reachable first.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/models/subtitle/subtitle_model.dart';
import 'package:zplay/widgets/common/focusable_card.dart';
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
}) => PlayerSubtitleMenu(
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
  hosted: true,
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
}
