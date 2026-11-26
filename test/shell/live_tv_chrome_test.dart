/// Guards that Live TV keeps the shared shell chrome.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/pages/browse/browse_page.dart';
import 'package:zplay/pages/iptv/iptv_page.dart';
import 'package:zplay/services/layout/device_profile.dart';
import 'package:zplay/shell/app_shell.dart';
import 'package:zplay/shell/app_shell_scope.dart';
import 'package:zplay/shell/side_rail.dart';
import 'package:zplay/widgets/common/tab_strip.dart';

Finder _browseVerticals() => find.byWidgetPredicate(
  (w) => w is TabStrip && w.semanticsLabel == 'Browse verticals',
  skipOffstage: false,
);

AppShellController _shell(WidgetTester tester) =>
    tester.widget<AppShellScope>(find.byType(AppShellScope)).controller;

Future<void> _openLiveTv(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  DeviceProfile.debugSetTelevision(value: true);
  tester.view.devicePixelRatio = 2.0;
  tester.view.physicalSize = const Size(960, 540) * 2.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(() => DeviceProfile.debugSetTelevision(value: false));
  FocusManager.instance.highlightStrategy =
      FocusHighlightStrategy.alwaysTraditional;
  await tester.pumpWidget(const MaterialApp(home: AppShell()));
  await tester.pump(const Duration(seconds: 2));
  _shell(tester).goBrowseVertical(BrowseVertical.liveTv);
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('Live TV keeps the shared rail mounted', (tester) async {
    await _openLiveTv(tester);

    // The shared menu stays painted, and the page under it is the Live TV
    // vertical rather than a separate app with its own chrome.
    expect(find.byType(SideRail), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(SideRail),
        matching: find.byIcon(BrowseVertical.liveTv.icon),
      ),
      findsOneWidget,
      reason: 'the shared rail still carries the destination it opened',
    );
    expect(find.byType(IptvPage, skipOffstage: false), findsWidgets);
    expect(
      tester.widget<TabStrip<BrowseVertical>>(_browseVerticals()).selected,
      BrowseVertical.liveTv,
    );
    // Live TV draws no second back button: the shell's own back guard is the
    // way out, so a stray press returns to the previous slot instead of
    // exiting the app.
    expect(
      find.descendant(
        of: find.byType(IptvPage),
        matching: find.byTooltip('Back'),
      ),
      findsNothing,
    );
  });

}
