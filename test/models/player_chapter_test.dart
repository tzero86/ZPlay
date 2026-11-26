import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/models/player/player_chapter.dart';

void main() {
  test('chapterAt returns null for no chapters and before the first', () {
    expect(chapterAt(const [], const Duration(seconds: 5)), isNull);
    expect(
      chapterAt(const [PlayerChapter(Duration(seconds: 10), 'A')],
          const Duration(seconds: 5)),
      isNull,
    );
  });

  test('chapterAt returns the chapter whose start is the last at or before the time', () {
    const chapters = [
      PlayerChapter(Duration.zero, 'A'),
      PlayerChapter(Duration(seconds: 60), 'B'),
      PlayerChapter(Duration(seconds: 120), 'C'),
    ];
    expect(chapterAt(chapters, const Duration(seconds: 60))!.title, 'B');
    expect(chapterAt(chapters, const Duration(seconds: 119))!.title, 'B');
    expect(chapterAt(chapters, const Duration(hours: 3))!.title, 'C');
  });

  test('chapters compare by value', () {
    expect(const PlayerChapter(Duration(seconds: 1), 'A'),
        PlayerChapter(const Duration(seconds: 1), 'A'.toString()));
    expect(const PlayerChapter(Duration(seconds: 1), 'A').hashCode,
        PlayerChapter(const Duration(seconds: 1), 'A'.toString()).hashCode);
    expect(const PlayerChapter(Duration(seconds: 1), 'A'),
        isNot(const PlayerChapter(Duration(seconds: 2), 'A')));
  });
}
