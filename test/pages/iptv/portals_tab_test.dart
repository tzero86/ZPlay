library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/pages/iptv/iptv_portals_tab.dart';
import 'package:zplay/services/iptv/iptv_controller.dart';

Future<void> _pump(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    'pt_iptv_verified_portals': jsonEncode([
      {
        'url': 'http://panel.example:8080',
        'username': 'john',
        'password': 'secret',
        'source': 'test',
        'name': 'Test panel',
        'expiry': '2027-01-01',
        'max': '2',
        'active': '1',
      },
    ]),
  });
  await IptvController.instance.init();
  tester.view.physicalSize = const Size(1280, 1200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    const MaterialApp(
      home: Scaffold(
        body: SizedBox(height: 1000, child: IptvPortalsTab(topInset: 80)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the saved portal is shown with its details', (tester) async {
    await _pump(tester);

    expect(find.text('Test panel'), findsOneWidget);
    expect(find.text('http://panel.example:8080'), findsOneWidget);
    expect(find.textContaining('Expires 2027-01-01'), findsOneWidget);
  });

  testWidgets('add and import buttons open their forms', (tester) async {
    await _pump(tester);

    await tester.tap(find.text('Add portal'));
    await tester.pumpAndSettle();
    expect(find.text('Server URL'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Import JSON'));
    await tester.pumpAndSettle();
    expect(find.text('JSON'), findsOneWidget);
  });

  testWidgets('edit mode selects all and deletes the saved portal',
      (tester) async {
    await _pump(tester);

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    expect(find.text('Delete 1'), findsOneWidget);

    await tester.tap(find.text('Delete 1'));
    await tester.pumpAndSettle();
    expect(find.text('No portals yet'), findsOneWidget);
  });
}
