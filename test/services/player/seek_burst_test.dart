import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/services/player/seek_burst.dart';

void main() {
  Duration sec(int n) => Duration(seconds: n);
  const tick = Duration(milliseconds: 33);

  testWidgets('the first press goes at once', (t) async {
    final sent = <Duration>[];
    final b = SeekBurst(sent.add);
    b.request(sec(10));
    expect(sent, [sec(10)]);
    await t.pump(sec(3));
  });

  testWidgets('a held key sends the first press and one seek where it ended', (t) async {
    final sent = <Duration>[];
    final b = SeekBurst(sent.add);
    b.request(sec(10));
    for (var i = 2; i <= 30; i++) {
      await t.pump(tick);
      b.request(sec(10 * i));
      expect(b.target, sec(10 * i));
    }
    expect(sent, [sec(10)]);
    b.positionAt(sec(10));
    await t.pump(const Duration(milliseconds: 600));
    expect(sent, [sec(10), sec(300)]);
    await t.pump(sec(3));
  });

  testWidgets('the settle cap releases a seek that never lands', (t) async {
    final sent = <Duration>[];
    final b = SeekBurst(sent.add);
    b.request(sec(10));
    b.request(sec(20));
    await t.pump(sec(3));
    expect(sent, [sec(10), sec(20)]);
    await t.pump(sec(3));
  });

  testWidgets('a run that returns to where the engine went sends nothing more', (t) async {
    final sent = <Duration>[];
    final b = SeekBurst(sent.add);
    b.request(sec(10));
    b.request(sec(20));
    b.request(sec(10));
    await t.pump(sec(3));
    expect(sent, [sec(10)]);
  });

  testWidgets('target is null when calm and cancel drops a waiting seek', (t) async {
    final sent = <Duration>[];
    final b = SeekBurst(sent.add);
    expect(b.target, isNull);
    b.request(sec(10));
    b.request(sec(20));
    b.cancel();
    await t.pump(sec(5));
    expect(sent, [sec(10)]);
    expect(b.target, isNull);
  });
}
