import '../player/player_backend.dart';

enum ChapterSkipKind { intro, credits }

/// Detects skippable intro/opening or credits/outro chapters by container title.
ChapterSkipKind? classifyChapter(ChapterInfo chapter) {
  final t = chapter.title.trim().toLowerCase();
  if (t.isEmpty) return null;
  const introTokens = [
    'intro',
    'opening',
    'op',
    'recap',
    'заставка',
    'опенинг',
    'интро',
  ];
  const creditsTokens = [
    'credits',
    'outro',
    'ed',
    'ending',
    'титры',
    'эндинг',
    'аутро',
  ];
  for (final token in introTokens) {
    if (t == token || t.contains(token)) return ChapterSkipKind.intro;
  }
  for (final token in creditsTokens) {
    if (t == token || t.contains(token)) return ChapterSkipKind.credits;
  }
  return null;
}

ChapterInfo? activeSkippableChapter(
  List<ChapterInfo> chapters,
  Duration position,
) {
  for (final ch in chapters) {
    if (position >= ch.start &&
        position < ch.end &&
        classifyChapter(ch) != null) {
      return ch;
    }
  }
  return null;
}
