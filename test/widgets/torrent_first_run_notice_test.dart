import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/services/player/torrent_notice.dart';
import 'package:zplay/widgets/player/torrent_first_run_notice.dart';

void main() {
  testWidgets('the torrent note shows once and never again', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox();
          },
        ),
      ),
    );

    unawaited(showTorrentFirstRunNotice(ctx));
    await tester.pumpAndSettle();
    expect(find.text(TorrentNotice.message), findsOneWidget);
    expect(find.text('OK'), findsOneWidget);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text(TorrentNotice.message), findsNothing);

    unawaited(showTorrentFirstRunNotice(ctx));
    await tester.pumpAndSettle();
    expect(find.text(TorrentNotice.message), findsNothing);
    expect(
      (await SharedPreferences.getInstance()).getBool(TorrentNotice.prefsKey),
      isTrue,
    );
  });
}

void unawaited(Future<void> f) {}
