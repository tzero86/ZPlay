/// Helpers for widget tests that drive the root D-pad layer.
///
/// * [dpadHost] mounts a page the way the app does (input tracker + `DpadRoot`) and puts the app
///   in remote mode, so a focused control shows its ring and takes OK/arrows.
/// * [focusNodeOf] finds the focus node of a `FocusableCard` / `FocusableWrapper`.
/// * [ringShown] says whether a control's focus ring is up (what a person at ten feet sees).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/dpad/dpad_host.dart';
import 'package:zplay/dpad/focus_chrome.dart';
import 'package:zplay/dpad/input_mode_tracker.dart';

/// [home] inside `InputModeTracker > MaterialApp(builder: dpadBuilder)`. Call
/// [enterRemoteMode] after pumping to switch to D-pad mode.
Widget dpadHost(
  Widget home, {
  GlobalKey<NavigatorState>? navigatorKey,
  ThemeData? theme,
}) {
  final key = navigatorKey ?? GlobalKey<NavigatorState>();
  return InputModeTracker(
    child: MaterialApp(
      navigatorKey: key,
      theme: theme,
      builder: dpadBuilder(key),
      home: home,
    ),
  );
}

/// A remote or keyboard is now in charge (as after the first arrow press).
Future<void> enterRemoteMode(WidgetTester tester) async {
  InputModeTracker.reportNonPointerInput();
  await tester.pump();
}

/// The focus node of the nearest `FocusableWrapper` at or above [control] that owns one, or of the
/// first one inside it: pass the finder of a `FocusableCard`, or of anything inside one.
FocusNode focusNodeOf(WidgetTester tester, Finder control) {
  final element = control.evaluate().first;
  // inside a wrapper: nearest enclosing Focus
  final up = Focus.maybeOf(element, scopeOk: false, createDependency: false);
  if (up != null && up.context != null && up.context!.widget is! FocusScope) {
    // `Focus.maybeOf` from a descendant answers the wrapper's own node
    return up;
  }
  FocusNode? found;
  void visit(Element e) {
    if (found != null) return;
    if (e.widget is Focus) {
      e.visitChildElements(
        (c) =>
            found ??= Focus.maybeOf(c, scopeOk: false, createDependency: false),
      );
      return;
    }
    e.visitChildElements(visit);
  }

  visit(element);
  return found!;
}

/// Whether the focus ring of the control found by [control] is drawn: its `FocusChrome` is up.
bool ringShown(WidgetTester tester, Finder control) {
  final chromes = <Element>[];
  final element = control.evaluate().first;
  element.visitAncestorElements((e) {
    if (e.widget is FocusChrome) {
      chromes.add(e);
      return false;
    }
    return true;
  });
  void down(Element e) {
    if (e.widget is FocusChrome) chromes.add(e);
    e.visitChildElements(down);
  }

  down(element);
  for (final e in chromes) {
    final progress = (e.widget as FocusChrome).progress;
    if (progress != null && progress.value > 0) return true;
  }
  return false;
}
