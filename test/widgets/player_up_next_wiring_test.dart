/// Up next wiring: PlayerScreen cannot be pumped, so this mounts the real card
/// in a skeleton that mirrors the screen's _upNext/_nextRun/Back rules, with a
/// fake resolver standing in for the best-source search.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/models/movie/video.dart';
import 'package:zplay/services/player/up_next_logic.dart';
import 'package:zplay/widgets/player/player_up_next_card.dart';

import 'package:zplay/dpad/dpad_host.dart';
import 'package:zplay/dpad/input_mode_tracker.dart';

final _next = Video(id: 'e2', title: 'Two', season: 1, episode: 2);

class _Mirror extends StatefulWidget {
  const _Mirror({
    required this.auto,
    required this.resolve,
    required this.log,
    this.startShown = true,
  });
  final bool startShown;
  final bool auto;
  final Future<bool> Function() resolve; // true = a source was found
  final List<String> log;
  @override
  State<_Mirror> createState() => _MirrorState();
}

class _MirrorState extends State<_Mirror> {
  late Video? upNext = widget.startShown ? _next : null;
  final dock = FocusNode(debugLabel: 'dock');
  final playNode = FocusNode(debugLabel: 'play');
  final scope = FocusNode(canRequestFocus: false, skipTraversal: true);
  FocusNode? savedOpener;
  bool dismissed = false;
  bool chrome = true;
  bool guard = false;
  int run = 0;
  final opener = FocusNode(debugLabel: 'opener');

  Future<void> playNext() async {
    final r = ++run;
    dismissed = true;
    hide();
    final found = await widget.resolve();
    if (!mounted || r != run) return;
    widget.log.add(found ? 'play-source' : 'sources-tab');
  }

  /// Mirrors the screen's `_hideUpNext`: every path restores focus when the
  /// card held it.
  void hide({bool restore = true}) {
    if (upNext == null) return;
    final held = scope.hasFocus;
    final to = savedOpener;
    setState(() => upNext = null);
    if (restore && held) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        (to ?? dock).requestFocus();
      });
    }
  }

  void appear({bool panelOpen = false}) {
    savedOpener = FocusManager.instance.primaryFocus;
    setState(() => upNext = _next);
    if (!panelOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (upNext != null) playNode.requestFocus();
      });
    }
  }

  void cancel() {
    if (upNext == null) return;
    run++;
    dismissed = true;
    hide();
  }

  void manualPick() {
    run++;
    widget.log.add('manual');
  }

  @override
  void dispose() {
    opener.dispose();
    dock.dispose();
    playNode.dispose();
    scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: upNext == null && !guard && !chrome,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) return;
      if (upNext != null) {
        guard = true;
        Timer(const Duration(milliseconds: 400), () {
          if (mounted) setState(() => guard = false);
        });
        cancel();
      } else if (guard) {
        // second delivery of the same press
      } else if (chrome) {
        setState(() => chrome = false);
      }
    },
    child: Scaffold(
      body: Stack(
        children: [
          Focus(focusNode: opener, child: const SizedBox(key: Key('opener'))),
          Focus(focusNode: dock, child: const SizedBox(key: Key('dock'))),
          Text(chrome ? 'chrome' : 'nochrome'),
          if (upNext != null)
            Align(
              alignment: Alignment.bottomRight,
              child: Focus(
                focusNode: scope,
                child: UpNextCard(
                playFocusNode: playNode,
                episode: upNext!,
                auto: widget.auto,
                paused: false,
                onPlay: playNext,
                onCancel: cancel,
              ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _Obs extends NavigatorObserver {
  int pops = 0;
  @override
  void didPop(Route route, Route? previous) => pops++;
}

Future<_MirrorState> _mount(
  WidgetTester t, {
  bool auto = true,
  required Future<bool> Function() resolve,
  required List<String> log,
  _Obs? obs,
  bool startShown = true,
}) async {
  final key = GlobalKey<NavigatorState>();
  await t.pumpWidget(
    InputModeTracker(
      child: MaterialApp(
        navigatorKey: key,
        builder: dpadBuilder(key),
        navigatorObservers: [?obs],
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () => Navigator.of(c).push(
              MaterialPageRoute<void>(
                builder: (_) => _Mirror(
          auto: auto,
          resolve: resolve,
          log: log,
          startShown: startShown,
        ),
              ),
            ),
            child: const Text('go'),
          ),
        ),
      ),
    ),
  );
  unawaited(
    key.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => _Mirror(
          auto: auto,
          resolve: resolve,
          log: log,
          startShown: startShown,
        ),
      ),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
  final ex = t.takeException();
  if (ex != null) fail('$ex');
  return t.state<_MirrorState>(find.byType(_Mirror));
}

void main() {
  testWidgets('autoplay on plays the next episode when the trace ends', (t) async {
    final log = <String>[];
    await _mount(t, resolve: () async => true, log: log);
    await t.pump(kUpNextCountdown + const Duration(milliseconds: 100));
    await t.pump();
    expect(log, ['play-source']);
    expect(find.byType(UpNextCard), findsNothing);
  });

  testWidgets('autoplay off waits and Play now plays', (t) async {
    final log = <String>[];
    await _mount(t, auto: false, resolve: () async => true, log: log);
    await t.pump(const Duration(seconds: 10));
    expect(log, isEmpty);
    await t.tap(
      find
          .descendant(
            of: find.byType(UpNextCard),
            matching: find.byType(InkWell),
          )
          .first,
    );
    await t.pump();
    await t.pump();
    expect(log, ['play-source']);
  });

  testWidgets('Cancel hides the card and does not play', (t) async {
    final log = <String>[];
    final s = await _mount(t, resolve: () async => true, log: log);
    s.cancel();
    await t.pump();
    await t.pump(const Duration(seconds: 6));
    expect(find.byType(UpNextCard), findsNothing);
    expect(log, isEmpty);
  });

  testWidgets('Back on the card cancels once even if delivered twice', (t) async {
    final log = <String>[];
    final obs = _Obs();
    final s = await _mount(t, resolve: () async => true, log: log, obs: obs);
    await t.binding.handlePopRoute();
    await t.pump(const Duration(milliseconds: 50));
    await t.binding.handlePopRoute();
    await t.pump(const Duration(milliseconds: 50));
    expect(s.upNext, isNull);
    expect(s.chrome, isTrue);
    expect(obs.pops, 0);
    expect(find.byType(_Mirror), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('Back with the card cancelled hides the chrome next', (t) async {
    final obs = _Obs();
    final s = await _mount(t, resolve: () async => true, log: [], obs: obs);
    await t.binding.handlePopRoute();
    await t.pump(const Duration(milliseconds: 500));
    expect(s.chrome, isTrue);
    await t.binding.handlePopRoute();
    await t.pump();
    expect(s.chrome, isFalse);
    expect(obs.pops, 0);
  });

  testWidgets('no sources falls back to the Sources tab for the next episode', (t) async {
    final log = <String>[];
    await _mount(t, resolve: () async => false, log: log);
    await t.pump(kUpNextCountdown + const Duration(milliseconds: 100));
    await t.pump();
    expect(log, ['sources-tab']);
  });

  testWidgets('a manual episode pick during resolution wins over the autoplay', (t) async {
    final log = <String>[];
    final gate = Completer<bool>();
    final s = await _mount(t, resolve: () => gate.future, log: log);
    await t.pump(kUpNextCountdown + const Duration(milliseconds: 100));
    s.manualPick();
    gate.complete(true);
    await t.pump();
    expect(log, ['manual']);
  });

  testWidgets('a late resolution after cancel does nothing', (t) async {
    final log = <String>[];
    final gate = Completer<bool>();
    final s = await _mount(t, auto: false, resolve: () => gate.future, log: log);
    unawaited(s.playNext());
    await t.pump();
    s.run++; // Back-cancel while resolving bumps the run
    gate.complete(true);
    await t.pump();
    expect(log, isEmpty);
  });

  testWidgets('focus returns to the opener after Cancel', (t) async {
    final s = await _mount(t, auto: false, resolve: () async => true, log: []);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pump();
    s.savedOpener = s.opener;
    s.playNode.requestFocus();
    await t.pump();
    s.cancel();
    await t.pump();
    await t.pump();
    expect(s.opener.hasPrimaryFocus, isTrue);
  });

  testWidgets('the card appearing moves the ring from the dock to Play now', (t) async {
    final s = await _mount(t, auto: false, resolve: () async => true, log: [], startShown: false);
    s.dock.requestFocus();
    await t.pump();
    s.appear();
    await t.pump();
    await t.pump();
    expect(s.playNode.hasPrimaryFocus, isTrue);
  });

  testWidgets('with a panel open the card does not take focus', (t) async {
    final s = await _mount(t, auto: false, resolve: () async => true, log: [], startShown: false);
    s.dock.requestFocus();
    await t.pump();
    s.appear(panelOpen: true);
    await t.pump();
    await t.pump();
    expect(s.dock.hasPrimaryFocus, isTrue);
  });

  for (final path in ['cancel', 'play now', 'loading or stall', 'seek back']) {
    testWidgets('hiding by $path while the card holds focus restores the opener', (t) async {
      final s = await _mount(t, auto: false, resolve: () async => true, log: [], startShown: false);
      s.dock.requestFocus();
      await t.pump();
      s.appear();
      await t.pump();
      await t.pump();
      expect(s.playNode.hasPrimaryFocus, isTrue);
      if (path == 'cancel') {
        s.cancel();
      } else if (path == 'play now') {
        unawaited(s.playNext());
      } else {
        s.hide();
      }
      await t.pump();
      await t.pump();
      expect(s.upNext, isNull);
      expect(s.dock.hasPrimaryFocus, isTrue);
    });
  }
}
