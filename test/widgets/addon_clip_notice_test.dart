import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/widgets/addon/addon_clip_notice.dart';

void main() {
  testWidgets('shows the addon and a Disable button that disables it', (tester) async {
    final disabled = <String>[];
    var flagged = [(id: 'tc', name: 'TorrentClaw')];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AddonClipNotice(
            addons: () => flagged,
            onDisable: (id) async {
              disabled.add(id);
              flagged = [];
            },
          ),
        ),
      ),
    );
    expect(find.text("TorrentClaw isn't working right now"), findsOneWidget);
    expect(find.text('Disable'), findsOneWidget);
    await tester.tap(find.text('Disable'));
    await tester.pumpAndSettle();
    expect(disabled, ['tc']);
    expect(find.text('Disable'), findsNothing);
  });

  testWidgets('draws nothing when no addon is flagged', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: AddonClipNotice(addons: () => []))),
    );
    expect(find.text('Disable'), findsNothing);
  });
}
