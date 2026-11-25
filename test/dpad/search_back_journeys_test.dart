/// Back on the search page of the real shell: one press closes one thing.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/pages/search/search_page.dart';
import 'package:zplay/shell/app_shell.dart';
import 'package:zplay/shell/app_shell_scope.dart';
import 'package:zplay/widgets/search/tv_on_screen_keyboard.dart';

import 'support/tv_shell_harness.dart';

FocusNode? _box() => FocusManager.instance.rootScope.descendants
    .where((n) => n.debugLabel == 'Search field box')
    .firstOrNull;

/// A remote's Back, the way Android sends it (see search_field_focus_test for the physical key).
Future<void> _back(WidgetTester t) async {
  await t.sendKeyEvent(
    LogicalKeyboardKey.goBack,
    physicalKey: PhysicalKeyboardKey.digit3,
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  setUp(tvShellSetUp);
  tearDown(tvShellTearDown);

  testWidgets(
    'back closes the keyboard first, returns to the box, and keeps the page',
    (t) async {
      await pumpTvShell(t);
      final shell = t
          .widget<AppShellScope>(find.byType(AppShellScope))
          .controller;
      shell.go(ShellSlot.search);
      await t.pump(const Duration(milliseconds: 400));
      final box = _box();
      expect(box, isNotNull);
      box!.requestFocus();
      await t.pump();
      await press(t, LogicalKeyboardKey.select);
      expect(find.byType(TvOnScreenKeyboard), findsOneWidget);

      await _back(t);

      expect(
        find.byType(TvOnScreenKeyboard),
        findsNothing,
        reason: 'back closed the keyboard',
      );
      expect(find.byType(SearchPage), findsOneWidget);
      expect(
        shell.current.value,
        ShellSlot.search,
        reason: 'and nothing else: still on Search',
      );
      expect(
        identical(FocusManager.instance.primaryFocus, box),
        isTrue,
        reason: 'the ring is back on the box: ${describeFocus()}',
      );

      await _back(t);
      expect(
        shell.current.value,
        ShellSlot.home,
        reason: 'the next back is the shell\'s: Home',
      );
    },
  );
}
