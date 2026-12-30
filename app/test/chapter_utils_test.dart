import 'package:flutter_test/flutter_test.dart';
import 'package:zonan/player/chapter_utils.dart';
import 'package:zonan/player/player_backend.dart';

void main() {
  test('classifies intro and credits chapters accurately', () {
    const intro = ChapterInfo(
      title: 'Opening Theme',
      start: Duration(seconds: 30),
      end: Duration(seconds: 120),
    );
    const body = ChapterInfo(
      title: 'Act I',
      start: Duration(seconds: 120),
      end: Duration(seconds: 600),
    );
    const credits = ChapterInfo(
      title: 'Титры',
      start: Duration(seconds: 600),
      end: Duration(seconds: 660),
    );

    expect(classifyChapter(intro), ChapterSkipKind.intro);
    expect(classifyChapter(body), isNull);
    expect(classifyChapter(credits), ChapterSkipKind.credits);

    expect(
      activeSkippableChapter([
        intro,
        body,
        credits,
      ], const Duration(seconds: 45)),
      intro,
    );
    expect(
      activeSkippableChapter([
        intro,
        body,
        credits,
      ], const Duration(seconds: 200)),
      isNull,
    );
    expect(
      activeSkippableChapter([
        intro,
        body,
        credits,
      ], const Duration(seconds: 610)),
      credits,
    );
  });
}
