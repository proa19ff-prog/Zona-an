import '../core/core_bridge.dart';
import 'player_backend.dart';

/// Deterministic audio & subtitle track auto-selection.
///
/// Priority order for audio:
/// 1. Saved per-series language + studio match
/// 2. Saved per-series language match
/// 3. Saved per-series studio match
/// 4. Global preferred language + studio match
/// 5. Global preferred language order
/// 6. Global preferred studio order
/// 7. Track marked `isDefault`
/// 8. First real track
class TrackSelector {
  const TrackSelector({
    this.preferredLanguages = const ['ru', 'rus', 'en', 'eng'],
    this.preferredStudios = const [],
  });

  final List<String> preferredLanguages;
  final List<String> preferredStudios;

  AudioTrackInfo? pickAudio(
    List<AudioTrackInfo> tracks, {
    TrackPreference? seriesPref,
  }) {
    final candidates = tracks.where((t) => !t.isSpecial).toList();
    if (candidates.isEmpty) return null;

    int score(AudioTrackInfo t) {
      final lang = (t.language ?? '').toLowerCase();
      final title = (t.title ?? '').toLowerCase();

      if (seriesPref != null) {
        final sLang = seriesPref.audioLang?.toLowerCase();
        final sStudio = seriesPref.audioStudio?.toLowerCase();
        final langMatch =
            sLang != null && sLang.isNotEmpty && _langMatches(lang, sLang);
        final studioMatch =
            sStudio != null && sStudio.isNotEmpty && title.contains(sStudio);
        if (langMatch && studioMatch) return 1000;
        if (langMatch) return 800;
        if (studioMatch) return 700;
      }

      var bestLang = 0;
      for (var i = 0; i < preferredLanguages.length; i++) {
        if (_langMatches(lang, preferredLanguages[i].toLowerCase())) {
          bestLang = 500 - i * 20;
          break;
        }
      }

      var bestStudio = 0;
      for (var i = 0; i < preferredStudios.length; i++) {
        final needle = preferredStudios[i].toLowerCase();
        if (needle.isNotEmpty && title.contains(needle)) {
          bestStudio = 120 - i * 10;
          break;
        }
      }

      return bestLang + bestStudio + (t.isDefault ? 5 : 0);
    }

    candidates.sort((a, b) => score(b).compareTo(score(a)));
    return candidates.first;
  }

  SubtitleTrackInfo? pickSubtitle(
    List<SubtitleTrackInfo> tracks, {
    TrackPreference? seriesPref,
  }) {
    if (seriesPref != null && seriesPref.subtitleOff) {
      return tracks.where((t) => t.id == 'no').firstOrNull;
    }
    final candidates = tracks.where((t) => !t.isSpecial).toList();
    if (candidates.isEmpty) return null;

    final wanted = seriesPref?.subtitleLang?.toLowerCase();
    if (wanted != null && wanted.isNotEmpty) {
      for (final track in candidates) {
        if (_langMatches((track.language ?? '').toLowerCase(), wanted)) {
          return track;
        }
      }
    }

    for (final lang in preferredLanguages) {
      for (final track in candidates) {
        if (_langMatches(
          (track.language ?? '').toLowerCase(),
          lang.toLowerCase(),
        )) {
          return track;
        }
      }
    }
    return candidates.where((t) => t.isDefault).firstOrNull;
  }

  static bool _langMatches(String actual, String wanted) {
    if (actual.isEmpty || wanted.isEmpty) return false;
    if (actual == wanted ||
        actual.startsWith('$wanted-') ||
        wanted.startsWith('$actual-')) {
      return true;
    }
    // Common ISO 639-1 / 639-2 aliases.
    const groups = [
      {'ru', 'rus', 'russian'},
      {'en', 'eng', 'english'},
      {'uk', 'ukr', 'ukrainian'},
      {'ja', 'jpn', 'japanese'},
      {'de', 'deu', 'ger', 'german'},
      {'fr', 'fra', 'fre', 'french'},
      {'es', 'spa', 'spanish'},
    ];
    for (final g in groups) {
      if (g.contains(actual) && g.contains(wanted)) return true;
    }
    return false;
  }
}
