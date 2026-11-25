import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/widgets/common/focusable_card.dart';

import 'support/focus_probe.dart';

void main() {
  testWidgets('ringShown is true only for the focused card, and only in remote mode', (t) async {
    final a = FocusNode(), b = FocusNode();
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    final first = find.byKey(const Key('a'));
    final second = find.byKey(const Key('b'));
    await t.pumpWidget(dpadHost(Scaffold(
      body: Row(children: [
        FocusableCard(focusNode: a, onTap: () {}, builder: (_, _) => const SizedBox(key: Key('a'), width: 100, height: 60)),
        FocusableCard(focusNode: b, onTap: () {}, builder: (_, _) => const SizedBox(key: Key('b'), width: 100, height: 60)),
      ]),
    )));
    a.requestFocus();
    await t.pumpAndSettle();
    expect(ringShown(t, first), isFalse, reason: 'a mouse is in charge: no ring');

    await enterRemoteMode(t);
    await t.pumpAndSettle();
    expect(ringShown(t, first), isTrue);
    expect(ringShown(t, second), isFalse);
    expect(identical(focusNodeOf(t, first), a), isTrue);
  });
}
