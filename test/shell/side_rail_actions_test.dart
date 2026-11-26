/// Home lends its page actions (AI quiz, TV calendar) to the rail on the real shell.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/shell/side_rail.dart';

import '../dpad/support/tv_shell_harness.dart';

void main() {
  setUp(tvShellSetUp);
  tearDown(tvShellTearDown);

  testWidgets('home publishes the quiz and the calendar into the rail', (t) async {
    await pumpTvShell(t);
    await t.pump(const Duration(seconds: 1));
    expect(find.descendant(of: find.byType(SideRail), matching: find.byIcon(Icons.auto_awesome_rounded, skipOffstage: false)), findsOneWidget);
    expect(find.descendant(of: find.byType(SideRail), matching: find.byIcon(Icons.calendar_month_rounded, skipOffstage: false)), findsOneWidget);
  });
}
