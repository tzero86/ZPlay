import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/services/subtitles/subtitle_parser.dart';
import 'package:zplay/widgets/common/focusable_card.dart';
import 'package:zplay/widgets/player/player_panel_kit.dart';
import 'package:zplay/widgets/player/subtitle_cue_sync_panel.dart';

import '../dpad/support/focus_probe.dart';

List<SubCue> _cues(int n, {double step = 4}) => [
  for (var i = 0; i < n; i++)
    SubCue(start: i * step, end: i * step + 3, text: 'Line $i'),
];

class _Host {
  _Host(this.cues, {Duration pos = Duration.zero, double delay = 0})
    : position = ValueNotifier(pos),
      delayN = ValueNotifier(delay);
  List<SubCue> cues;
  final ValueNotifier<Duration> position;
  final ValueNotifier<double> delayN;
  double get delay => delayN.value;
  final changes = <double>[];
  var backs = 0;
  late StateSetter set;

  Widget build() => StatefulBuilder(
    builder: (context, setState) {
      set = setState;
      return SubtitleCueSyncPanel(
        cues: cues,
        position: position,
        delay: delayN,
        onDelayChanged: (v) {
          changes.add(v);
          delayN.value = v;
        },
        onBack: () => backs++,
      );
    },
  );
}

Future<void> _mount(
  WidgetTester tester,
  _Host h, {
  Size size = const Size(400, 640),
  double textScale = 1,
  bool disableAnimations = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    dpadHost(
      MediaQuery(
        data: MediaQueryData(
          size: size,
          textScaler: TextScaler.linear(textScale),
          disableAnimations: disableAnimations,
        ),
        child: Scaffold(
          body: SizedBox(width: size.width, height: size.height, child: h.build()),
        ),
      ),
    ),
  );
  await enterRemoteMode(tester);
  await tester.pump(const Duration(milliseconds: 50));
}

/// The row text of the one row marked Now.
String? _nowRowText(WidgetTester t) {
  final now = find.text('Now');
  if (now.evaluate().length != 1) return null;
  final row = find.ancestor(of: now, matching: find.byType(Row)).first;
  final texts = find.descendant(of: row, matching: find.byType(Text));
  return t.widgetList<Text>(texts).map((w) => w.data).whereType<String>().join('|');
}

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

void main() {
  testWidgets('lists cues lazily and builds only the visible rows for 5000 cues', (t) async {
    final h = _Host(_cues(5000));
    await _mount(t, h);
    expect(find.byType(FocusableCard, skipOffstage: false).evaluate().length, lessThan(40));
    expect(find.text('Line 0'), findsOneWidget);
    expect(find.text('Line 4999'), findsNothing);
  });

  testWidgets('highlights the cue at the current position and moves the highlight', (t) async {
    final h = _Host(_cues(50), pos: const Duration(seconds: 9));
    await _mount(t, h);
    expect(_nowRowText(t), contains('Line 2'));
    h.position.value = const Duration(seconds: 13);
    await t.pump(const Duration(milliseconds: 400));
    expect(_nowRowText(t), contains('Line 3'));
  });

  testWidgets('the highlight accounts for the applied delay', (t) async {
    final h = _Host(_cues(50), pos: const Duration(seconds: 19), delay: 10);
    await _mount(t, h);
    expect(_nowRowText(t), contains('Line 2'));
  });

  testWidgets('selecting a row calls onDelayChanged with position minus cue start', (t) async {
    final h = _Host(_cues(50), pos: const Duration(seconds: 20));
    await _mount(t, h);
    await t.tap(find.text('Line 3'));
    await t.pump();
    expect(h.changes.single, 8.0);
  });

  testWidgets('a pick uses the position at tap time', (t) async {
    final h = _Host(_cues(50), pos: const Duration(seconds: 20));
    await _mount(t, h);
    h.position.value = const Duration(milliseconds: 20500);
    await t.tap(find.text('Line 3'));
    await t.pump();
    expect(h.changes.single, 8.5);
  });

  testWidgets('each row chip shows the signed change if picked', (t) async {
    final h = _Host(_cues(50), pos: const Duration(seconds: 20));
    await _mount(t, h);
    // Line 3 starts at 12 s: picking it sets the delay to 8.0 from 0.
    expect(find.text('+8.0'), findsOneWidget);
  });

  testWidgets('search filters rows and shows the no-match text', (t) async {
    final h = _Host(_cues(50));
    await _mount(t, h);
    await t.enterText(find.byType(TextField), 'Line 33');
    await t.pump(const Duration(milliseconds: 250));
    expect(find.descendant(of: find.byType(ListView), matching: find.text('Line 33')), findsOneWidget);
    expect(find.text('Line 4'), findsNothing);
    await t.enterText(find.byType(TextField), 'zzzz');
    await t.pump(const Duration(milliseconds: 250));
    expect(find.text('No lines match'), findsOneWidget);
  });

  testWidgets('an empty cue list shows the no-lines text and focuses Back', (t) async {
    final h = _Host(const []);
    await _mount(t, h);
    expect(find.text('No lines to sync to for this subtitle.'), findsOneWidget);
    expect(_focusedText(), contains('Sync to a line'));
  });

  testWidgets('nudge buttons call onDelayChanged with plus and minus 0.1 rounded', (t) async {
    final h = _Host(_cues(5), delay: 0.2);
    await _mount(t, h);
    await t.tap(find.byIcon(Icons.add_rounded));
    await t.pump();
    await t.tap(find.byIcon(Icons.remove_rounded));
    await t.pump();
    await t.tap(find.byIcon(Icons.remove_rounded));
    await t.pump();
    expect(h.changes, [0.3, 0.2, 0.1]);
    expect(find.text('Offset 0.1'), findsOneWidget);
  });

  testWidgets('two plus nudges with no host setState give 0.2', (t) async {
    final h = _Host(_cues(5));
    await _mount(t, h);
    await t.tap(find.byIcon(Icons.add_rounded));
    await t.pump();
    await t.tap(find.byIcon(Icons.add_rounded));
    await t.pump();
    expect(h.changes, [0.1, 0.2]);
    expect(find.text('Offset 0.2'), findsOneWidget);
  });

  testWidgets('chips follow the position about once a second', (t) async {
    final h = _Host(_cues(50), pos: const Duration(seconds: 20));
    await _mount(t, h);
    expect(find.text('+8.0'), findsOneWidget);
    h.position.value = const Duration(milliseconds: 20400);
    await t.pump();
    expect(find.text('+8.0'), findsOneWidget);
    h.position.value = const Duration(seconds: 22);
    await t.pump();
    expect(find.text('+10.0'), findsOneWidget);
  });

  testWidgets('Undo puts focus on the nudge button and a nudge clears the undo', (t) async {
    final h = _Host(_cues(50), pos: const Duration(seconds: 20));
    await _mount(t, h);
    await t.tap(find.text('Line 3'));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('Undo'));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(h.delay, 0);
    final f = FocusManager.instance.primaryFocus!.context!;
    expect(find.descendant(of: find.byWidget(f.widget), matching: find.byIcon(Icons.remove_rounded)), findsOneWidget);
    await t.tap(find.text('Line 3'));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byIcon(Icons.add_rounded));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Undo'), findsNothing);
  });

  testWidgets('a far pick shows the confirmation with Undo and Undo restores the previous delay', (t) async {
    final h = _Host(_cues(50), pos: const Duration(seconds: 700), delay: 1.5);
    await _mount(t, h);
    await t.tap(find.text('Line 49'));
    await t.pump(const Duration(milliseconds: 300));
    expect(h.changes.single, 504.0);
    expect(find.text('Synced to the selected line'), findsOneWidget);
    await t.tap(find.text('Undo'));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(h.changes.last, 1.5);
    expect(find.text('Synced to the selected line'), findsNothing);
  });

  testWidgets('a new cue list identity resets the highlight and selection', (t) async {
    final h = _Host(_cues(50), pos: const Duration(seconds: 9));
    await _mount(t, h);
    await t.tap(find.text('Line 3'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Synced to the selected line'), findsOneWidget);
    h.set(() {
      h.cues = [
        for (var i = 0; i < 50; i++)
          SubCue(start: i * 4.0 + 8, end: i * 4.0 + 11, text: 'New $i'),
      ];
      h.delayN.value = 0;
    });
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Synced to the selected line'), findsNothing);
    expect(_nowRowText(t), contains('New 0'));
  });

  testWidgets('overlapping cues highlight exactly one row', (t) async {
    final h = _Host([
      const SubCue(start: 0, end: 100, text: 'Long'),
      const SubCue(start: 5, end: 50, text: 'Mid'),
      const SubCue(start: 6, end: 40, text: 'Short'),
    ], pos: const Duration(seconds: 10));
    await _mount(t, h);
    expect(find.text('Now'), findsOneWidget);
    expect(_nowRowText(t), contains('Short'));
  });

  testWidgets('no overflow at 360x640 with 200 percent text and a 1000-char line', (t) async {
    final h = _Host([
      SubCue(start: 0, end: 5, text: 'x' * 1000),
      ..._cues(20).skip(1),
    ], pos: const Duration(seconds: 1));
    await _mount(t, h, size: const Size(360, 640), textScale: 2);
    await t.tap(find.byIcon(Icons.add_rounded));
    await t.pump(const Duration(milliseconds: 300));
    expect(t.takeException(), isNull);
  });

  testWidgets('reduced motion jumps instead of animating the follow scroll', (t) async {
    final h = _Host(_cues(500), pos: const Duration(seconds: 1));
    await _mount(t, h, disableAnimations: true);
    h.position.value = const Duration(seconds: 1200);
    await t.pump();
    await t.pump();
    final pos = t.state<ScrollableState>(find.byType(Scrollable).last).position;
    expect(pos.pixels, greaterThan(1000));
  });

  testWidgets('initial focus lands on the active row and Up reaches search then Back', (t) async {
    final h = _Host(_cues(50), pos: const Duration(seconds: 9));
    await _mount(t, h);
    expect(_focusedText(), contains('Line 2'));
    var guard = 0;
    while (guard++ < 12 &&
        FocusManager.instance.primaryFocus?.context
                ?.findAncestorStateOfType<EditableTextState>() ==
            null &&
        !_focusedText().contains('Sync to a line')) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(
      FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>(),
      isNotNull,
    );
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pump(const Duration(milliseconds: 100));
    expect(_focusedText(), contains('Sync to a line'));
  });

  testWidgets('the list does not chase the spoken line while the remote is on another row', (t) async {
    final h = _Host(_cues(500), pos: const Duration(seconds: 1));
    await _mount(t, h, disableAnimations: true);
    double px() => t.state<ScrollableState>(find.byType(Scrollable).last).position.pixels;
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump(const Duration(milliseconds: 100));
    final before = px();
    h.position.value = const Duration(seconds: 1200);
    await t.pump();
    await t.pump();
    await t.pump(const Duration(seconds: 6));
    expect(px(), before);
  });

  testWidgets('a scroll holds the follow for a few seconds, then it resumes', (t) async {
    final h = _Host(_cues(500), pos: const Duration(seconds: 1));
    await _mount(t, h, disableAnimations: true);
    double px() => t.state<ScrollableState>(find.byType(Scrollable).last).position.pixels;
    await t.drag(find.byType(ListView), const Offset(0, -100));
    await t.pump(const Duration(milliseconds: 100));
    final before = px();
    h.position.value = const Duration(seconds: 1200);
    await t.pump();
    await t.pump();
    expect(px(), before);
    await t.pump(const Duration(seconds: 6));
    await t.pump();
    expect(px(), greaterThan(before + 1000));
  });

  testWidgets('Back calls onBack', (t) async {
    final h = _Host(_cues(5));
    await _mount(t, h);
    await t.tap(find.byType(PanelRow));
    expect(h.backs, 1);
  });
}
