/// Pins the top "now playing" strip: a very long title never pushes the actions
/// off screen, the bitrate badge follows the source, the strip mirrors in RTL,
/// and every action stays a focus stop in reading order.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/models/stream/stream_model.dart';
import 'package:zplay/widgets/player/player_glass.dart';
import 'package:zplay/widgets/player/player_top_bar.dart';
import 'package:zplay/widgets/player/stream_bitrate_badge.dart';

import '../dpad/support/focus_probe.dart';

void _noop() {}

PlayerTopBar _bar({
  String title = 'A title',
  String? subtitle,
  StreamSource? source,
}) {
  return PlayerTopBar(
    title: title,
    subtitle: subtitle,
    sourceLabel: 'Torrentio',
    source: source,
    onBack: _noop,
    onToggleEpisodes: _noop,
    onShowSources: _noop,
    onCopyStreamUrl: _noop,
    onScreenshot: _noop,
    onDownload: _noop,
    onLock: _noop,
    onCast: _noop,
  );
}

Future<void> _pump(
  WidgetTester tester,
  Widget bar, {
  required Size size,
  TextDirection direction = TextDirection.ltr,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: direction,
        child: Scaffold(
          body: Align(alignment: Alignment.topCenter, child: bar),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  for (final size in const [Size(960, 540), Size(360, 640)]) {
    testWidgets(
      'a 200-character title ellipsizes and the actions stay on screen '
      '(${size.width.toInt()}x${size.height.toInt()})',
      (tester) async {
        final title = 'A' * 200;
        await _pump(
          tester,
          _bar(title: title, subtitle: 'S1:E1 ${'B' * 200}'),
          size: size,
        );

        expect(tester.takeException(), isNull);
        final view = Offset.zero & size;
        final sources = tester.getRect(find.text('Sources'));
        final back = tester.getRect(find.byTooltip('Back'));
        expect(view.contains(sources.topLeft), isTrue);
        expect(view.contains(sources.bottomRight), isTrue);
        expect(view.contains(back.topLeft), isTrue);
        expect(view.contains(back.bottomRight), isTrue);
        expect(tester.widget<Text>(find.text(title)).maxLines, 1);
      },
    );
  }

  testWidgets('on a 360 dp phone the tools fold into More instead of shrinking',
      (tester) async {
    final calls = <String>[];
    await _pump(
      tester,
      PlayerTopBar(
        title: 'A' * 200,
        subtitle: 'S1:E1 ${'B' * 200}',
        sourceLabel: 'Torrentio',
        onBack: () => calls.add('back'),
        onToggleEpisodes: () => calls.add('episodes'),
        onShowSources: () => calls.add('sources'),
        onCopyStreamUrl: () => calls.add('copy'),
        onScreenshot: () => calls.add('screenshot'),
        onDownload: () => calls.add('download'),
        onLock: () => calls.add('lock'),
        onCast: () => calls.add('cast'),
      ),
      size: const Size(360, 640),
    );
    expect(tester.takeException(), isNull, reason: 'nothing overflows');

    final view = Offset.zero & const Size(360, 640);
    for (final target in [
      find.byTooltip('Back'),
      find.ancestor(of: find.text('Sources'), matching: find.byType(FocusableInkWell)).first,
      find.byTooltip('More'),
    ]) {
      final r = tester.getRect(target);
      expect(r.height, greaterThanOrEqualTo(36), reason: '$target stays a 36 dp target');
      expect(r.width, greaterThanOrEqualTo(36), reason: '$target stays a 36 dp target');
      expect(view.contains(r.topLeft) && view.contains(r.bottomRight), isTrue);
    }

    // Every folded action is still one tap away.
    for (final entry in const {
      'Episodes': 'episodes',
      'Copy Stream URL': 'copy',
      'Screenshot': 'screenshot',
      'Download Media': 'download',
      'Lock Screen': 'lock',
      'Cast': 'cast',
    }.entries) {
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(entry.key).last);
      await tester.pumpAndSettle();
      expect(calls.last, entry.value, reason: '${entry.key} must stay reachable');
    }
    await tester.tap(find.text('Sources'));
    expect(calls.last, 'sources');
  });

  testWidgets('a remote opens More, walks it, and Back closes only the menu',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final calls = <String>[];
    await tester.pumpWidget(
      dpadHost(
        Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: PlayerTopBar(
              title: 'A title',
              onBack: () => calls.add('back'),
              onShowSources: () => calls.add('sources'),
              onCopyStreamUrl: () => calls.add('copy'),
              onScreenshot: () => calls.add('screenshot'),
              onDownload: () => calls.add('download'),
              onLock: () => calls.add('lock'),
              onCast: () => calls.add('cast'),
            ),
          ),
        ),
      ),
    );
    await enterRemoteMode(tester);
    expect(find.byTooltip('More'), findsOneWidget);

    String? focusedItem() {
      final node = FocusManager.instance.primaryFocus;
      if (node?.context == null) return null;
      final of = find.byElementPredicate((e) => e == node!.context);
      for (final label in const ['Copy Stream URL', 'Screenshot', 'Download Media', 'Lock Screen', 'Cast']) {
        if (tester.any(find.ancestor(of: of, matching: find.widgetWithText(PopupMenuItem<Object?>, label))) ||
            tester.any(find.descendant(of: of, matching: find.text(label)))) {
          return label;
        }
      }
      return null;
    }

    final more = focusNodeOf(tester, find.byTooltip('More'));
    more.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Copy Stream URL'), findsOneWidget, reason: 'the menu opened');

    // The ring is inside the menu, on an item, and Down moves it to the next.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final first = focusedItem();
    expect(first, isNotNull, reason: 'an arrow puts the ring on a menu item');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(focusedItem(), isNot(first));

    // Back closes the menu and nothing else; the ring returns to More.
    // A remote's Back, the way Android sends it.
    await tester.sendKeyEvent(
      LogicalKeyboardKey.goBack,
      physicalKey: PhysicalKeyboardKey.digit3,
    );
    await tester.pumpAndSettle();
    expect(find.text('Copy Stream URL'), findsNothing);
    expect(calls, isEmpty, reason: 'Back picked nothing and did not leave');
    expect(more.hasPrimaryFocus, isTrue);

    // And Select on an item runs it.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final picked = focusedItem();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Copy Stream URL'), findsNothing);
    expect(calls, hasLength(1), reason: '$picked ran');
  });

  testWidgets('a wide strip keeps every tool on the bar', (tester) async {
    await _pump(tester, _bar(), size: const Size(960, 540));
    expect(find.byTooltip('More'), findsNothing);
    expect(find.byTooltip('Cast'), findsOneWidget);
    expect(find.text('Episodes'), findsOneWidget);
  });

  testWidgets('the strip shows the bitrate badge only with a source',
      (tester) async {
    await _pump(
      tester,
      _bar(
        source: StreamSource(
          addonName: 'Test',
          title: 'Movie.2024.2160p.WEB-DL 15.2 Mb/s',
        ),
      ),
      size: const Size(960, 540),
    );
    expect(find.byType(StreamBitrateBadge), findsOneWidget);
    expect(find.text('15.2 Mb/s'), findsOneWidget);

    await _pump(tester, _bar(), size: const Size(960, 540));
    expect(find.byType(StreamBitrateBadge), findsNothing);
  });

  testWidgets('in RTL the back button sits at the right edge', (tester) async {
    await _pump(
      tester,
      _bar(),
      size: const Size(960, 540),
      direction: TextDirection.rtl,
    );
    expect(
      tester.getRect(find.byTooltip('Back')).right,
      greaterThan(tester.getRect(find.text('Sources')).right),
    );
  });

  testWidgets('every action is a focus stop in order', (tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic;
    });
    await tester.pumpWidget(
      dpadHost(
        const Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: PlayerTopBar(
              title: 'A title',
              onBack: _noop,
              onToggleEpisodes: _noop,
              onShowSources: _noop,
              onCopyStreamUrl: _noop,
              onDownload: _noop,
            ),
          ),
        ),
      ),
    );
    await enterRemoteMode(tester);

    String focused() {
      final node = FocusManager.instance.primaryFocus;
      if (node == null) return 'none';
      final of = find.byElementPredicate((e) => e == node.context);
      for (final label in const ['Episodes', 'Sources']) {
        if (tester.any(find.ancestor(
          of: of,
          matching: find.widgetWithText(FocusableInkWell, label),
        ))) {
          return label;
        }
      }
      final icon = find.ancestor(of: of, matching: find.byType(PlayerIconButton));
      if (tester.any(icon)) {
        return tester.widget<PlayerIconButton>(icon.first).tooltip ?? 'icon';
      }
      return 'other';
    }

    focusNodeOf(tester, find.byTooltip('Back')).requestFocus();
    await tester.pump();
    final seen = <String>[focused()];
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      seen.add(focused());
    }
    expect(seen, [
      'Back',
      'Episodes',
      'Sources',
      'Copy Stream URL',
      'Download Media',
    ]);
  });
}
