/// The root D-pad layer owns Back on the real shell: one press, one step out.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/dpad/dpad_host.dart';
import 'package:zplay/dpad/input_mode_tracker.dart';
import 'package:zplay/shell/app_shell.dart';
import 'package:zplay/shell/app_shell_scope.dart';

Future<GlobalKey<NavigatorState>> _pumpApp(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    'zplay_p2p_warning_never_show': true,
  });
  final key = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    InputModeTracker(
      child: MaterialApp(
        navigatorKey: key,
        builder: dpadBuilder(key),
        home: const AppShell(),
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 2));
  return key;
}

AppShellController _shell(WidgetTester tester) =>
    tester.widget<AppShellScope>(find.byType(AppShellScope)).controller;

void main() {
  testWidgets(
    'escape from a non-home slot goes Home and does not leave the app',
    (tester) async {
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (c) async {
          calls.add(c);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await _pumpApp(tester);
      final shell = _shell(tester);
      shell.go(ShellSlot.browse);
      await tester.pump();
      expect(shell.current.value, ShellSlot.browse);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();

      expect(shell.current.value, ShellSlot.home);
      expect(calls.any((c) => c.method == 'SystemNavigator.pop'), isFalse);
    },
  );

  testWidgets('escape closes an open dialog and nothing else', (tester) async {
    final key = await _pumpApp(tester);
    final shell = _shell(tester);
    shell.go(ShellSlot.browse);
    await tester.pump();
    showDialog<void>(
      context: key.currentContext!,
      builder: (_) => const AlertDialog(title: Text('open dialog')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('open dialog'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('open dialog'), findsNothing);
    expect(
      shell.current.value,
      ShellSlot.browse,
      reason: 'Back closed only the dialog',
    );
  });
}
