import 'package:flutter_test/flutter_test.dart';
import 'package:zonan/core/core_bridge.dart';
import 'package:zonan/player/player_backend.dart';
import 'package:zonan/player/track_selector.dart';

void main() {
  const selector = TrackSelector(
    preferredLanguages: ['ru', 'en'],
    preferredStudios: ['LostFilm', 'HDRezka'],
  );

  const tracks = [
    AudioTrackInfo(id: 'auto'),
    AudioTrackInfo(id: 'no'),
    AudioTrackInfo(id: '1', language: 'eng', title: 'Original'),
    AudioTrackInfo(id: '2', language: 'rus', title: 'Dub'),
    AudioTrackInfo(id: '3', language: 'ru', title: 'LostFilm Studio'),
    AudioTrackInfo(id: '4', language: 'ru', title: 'Kubik v Kube'),
  ];

  test('picks preferred language and studio over plain language match', () {
    expect(selector.pickAudio(tracks)?.id, '3');
  });

  test('per-series preference overrides global studio priority', () {
    const pref = TrackPreference(
      scopeKey: 'series:show',
      audioLang: 'ru',
      audioStudio: 'Kubik',
    );
    expect(selector.pickAudio(tracks, seriesPref: pref)?.id, '4');
  });

  test('falls back to ISO 639-2 alias match', () {
    const onlyEng = [
      AudioTrackInfo(id: '1', language: 'jpn', title: 'JP', isDefault: true),
      AudioTrackInfo(id: '2', language: 'eng', title: 'English'),
    ];
    expect(selector.pickAudio(onlyEng)?.id, '2');
  });

  test('respects subtitleOff preference', () {
    const subs = [
      SubtitleTrackInfo(id: 'auto'),
      SubtitleTrackInfo(id: 'no'),
      SubtitleTrackInfo(id: '1', language: 'ru', title: 'Full'),
    ];
    const pref = TrackPreference(scopeKey: 'series:x', subtitleOff: true);
    expect(selector.pickSubtitle(subs, seriesPref: pref)?.id, 'no');
    expect(selector.pickSubtitle(subs)?.id, '1');
  });
}
