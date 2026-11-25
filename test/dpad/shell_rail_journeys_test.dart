/// The shell's bar and page are two regions of the root D-pad layer; arrows cross between them.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/shell/app_shell.dart';
import 'package:zplay/shell/app_shell_scope.dart';
import 'package:zplay/shell/shell_rail.dart';

import 'support/tv_shell_harness.dart';

bool _inBar(FocusNode? n) =>
    n?.context?.findAncestorWidgetOfExactType<ShellRail>() != null;

AppShellController _shell(WidgetTester t) =>
    t.widget<AppShellScope>(find.byType(AppShellScope)).controller;

void main() {
  setUp(tvShellSetUp);
  tearDown(tvShellTearDown);

  testWidgets(
    'down from the bar enters the page and up from the page returns to the current tab',
    (t) async {
      await pumpTvShell(t);
      // a remote starts on the bar (the shell autofocuses it on a television)
      expect(
        _inBar(FocusManager.instance.primaryFocus),
        isTrue,
        reason: 'start: ${describeFocus()}',
      );

      await press(t, LogicalKeyboardKey.arrowDown);
      expect(
        _inBar(FocusManager.instance.primaryFocus),
        isFalse,
        reason: 'down left the bar: ${describeFocus()}',
      );

      for (
        var i = 0;
        i < 12 && !_inBar(FocusManager.instance.primaryFocus);
        i++
      ) {
        await press(t, LogicalKeyboardKey.arrowUp);
      }
      expect(
        _inBar(FocusManager.instance.primaryFocus),
        isTrue,
        reason: 'up reached the bar again: ${describeFocus()}',
      );
      final row = FocusManager.instance.primaryFocus!.context!
          .findAncestorWidgetOfExactType<ShellRail>();
      expect(row!.current, ShellSlot.home);
    },
  );

  testWidgets('moving across the bar does not change the page; select does', (
    t,
  ) async {
    await pumpTvShell(t);
    final shell = _shell(t);
    await press(t, LogicalKeyboardKey.arrowRight);
    await press(t, LogicalKeyboardKey.arrowRight);
    expect(
      shell.current.value,
      ShellSlot.home,
      reason: 'passing over tabs must not switch: ${describeFocus()}',
    );

    await press(t, LogicalKeyboardKey.select);
    expect(shell.current.value, isNot(ShellSlot.home));
  });

  testWidgets(
    'the pages own top row sits under the bar: down reaches it, up returns to the same bar row',
    (t) async {
      await pumpTvShell(t);
      // walk right along the bar to its last row (Fullscreen)
      FocusNode? last;
      for (var i = 0; i < 12; i++) {
        await press(t, LogicalKeyboardKey.arrowRight);
        final now = FocusManager.instance.primaryFocus;
        if (identical(now, last)) break;
        last = now;
      }
      final barRow = FocusManager.instance.primaryFocus;
      expect(
        _inBar(barRow),
        isTrue,
        reason: 'on the last bar row: ${describeFocus()}',
      );

      await press(t, LogicalKeyboardKey.arrowDown);
      final calendar = find.byTooltip('TV Airing Calendar');
      expect(calendar, findsOneWidget);
      final calRect = t.getRect(calendar);
      final at = FocusManager.instance.primaryFocus!.rect;
      expect(
        at.overlaps(calRect.inflate(4)),
        isTrue,
        reason:
            'down from the bar lands on the pages top row: ${describeFocus()} vs $calRect',
      );

      await press(t, LogicalKeyboardKey.arrowUp);
      expect(
        identical(FocusManager.instance.primaryFocus, barRow),
        isTrue,
        reason: 'up goes back to the bar row it came from: ${describeFocus()}',
      );
    },
  );
}
