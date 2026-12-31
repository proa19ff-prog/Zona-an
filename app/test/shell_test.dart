import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zonan/main.dart';
import 'package:zonan/player/playback_profile.dart';
import 'package:zonan/player/player_backend.dart';
import 'package:zonan/player/player_screen.dart';

class _FakePlayerBackend implements PlayerBackend {
  final _ctrl = StreamController<PlayerSnapshot>.broadcast();
  PlayerSnapshot _state = const PlayerSnapshot(
    playing: true,
    duration: Duration(seconds: 120),
    position: Duration(seconds: 30),
    audioTracks: [
      AudioTrackInfo(id: '1', language: 'en', title: 'Original'),
      AudioTrackInfo(id: '2', language: 'ru', title: 'LostFilm'),
    ],
    selectedAudioId: '1',
  );
  PlaybackProfile? lastProfile;
  bool disposed = false;

  @override
  Stream<PlayerSnapshot> get snapshots => _ctrl.stream;

  @override
  PlayerSnapshot get current => _state;

  @override
  Widget buildVideoView({BoxFit fit = BoxFit.contain}) =>
      const ColoredBox(color: Colors.black);

  @override
  Future<void> applyProfile(PlaybackProfile profile) async {
    lastProfile = profile;
  }

  @override
  Future<void> applySubtitleStyle(SubtitleStyle style) async {}

  @override
  Future<void> open(MediaSource source, {bool autoPlay = true}) async {
    _state = _state.copyWith(playing: autoPlay);
    _ctrl.add(_state);
  }

  @override
  Future<void> playOrPause() async {
    _state = _state.copyWith(playing: !_state.playing);
    _ctrl.add(_state);
  }

  @override
  Future<void> pause() async {
    _state = _state.copyWith(playing: false);
    _ctrl.add(_state);
  }

  @override
  Future<void> play() async {
    _state = _state.copyWith(playing: true);
    _ctrl.add(_state);
  }

  @override
  Future<void> seek(Duration position) async {
    _state = _state.copyWith(position: position);
    _ctrl.add(_state);
  }

  @override
  Future<void> setVolume(double volume) async {
    _state = _state.copyWith(volume: volume, muted: volume <= 0.01);
    _ctrl.add(_state);
  }

  @override
  Future<void> setMuted(bool muted) async {
    _state = _state.copyWith(muted: muted);
    _ctrl.add(_state);
  }

  @override
  Future<void> setRate(double rate) async {
    _state = _state.copyWith(rate: rate);
    _ctrl.add(_state);
  }

  @override
  Future<void> selectAudioTrack(String id) async {
    _state = _state.copyWith(selectedAudioId: id);
    _ctrl.add(_state);
  }

  @override
  Future<void> selectSubtitleTrack(String id) async {
    _state = _state.copyWith(selectedSubtitleId: id);
    _ctrl.add(_state);
  }

  @override
  Future<void> stop() async {
    _state = _state.copyWith(playing: false);
    _ctrl.add(_state);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _ctrl.close();
  }
}

void main() {
  test(
    'Direct playback keeps credentials out of history and notifications',
    () {
      for (final url in [
        'https://example.invalid/video?token=test',
        'https://test:secret@example.invalid/video',
        'https://example.invalid/watch#token',
      ]) {
        final source = MediaSource.direct(url);
        expect(source.uri, url);
        expect(source.title, 'example.invalid');
        expect(source.mediaId, isEmpty);
      }
      final local = MediaSource.direct(r'C:\Movies\demo.mp4', positionMs: 1234);
      expect(local.mediaId, local.uri);
      expect(local.title, 'demo.mp4');
      expect(local.resumePosition.inMilliseconds, 1234);
    },
  );
  for (final (label, size, tv) in [
    ('phone', const Size(360, 640), false),
    ('desktop', const Size(1280, 720), false),
    ('tv', const Size(960, 540), true),
  ]) {
    testWidgets('Adaptive home fits $label and goes idle', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(ZonanApp(tv: tv, enableAutoCore: false));
      await tester.pumpAndSettle();
      expect(find.text('Zonan'), findsOneWidget);
      final mobile = label == 'phone';
      expect(find.text(mobile ? 'Главная' : 'Каталог'), findsOneWidget);
      expect(find.text(mobile ? 'Моё' : 'Полки'), findsOneWidget);
      expect(find.text('Баланс'), findsNothing);
      expect(find.text('Настройки'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  }

  testWidgets('PlayerScreen auto-selects audio and responds to hotkeys', (
    tester,
  ) async {
    final backend = _FakePlayerBackend();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerScreen(
          source: const MediaSource(uri: 'file:///tmp/test.mkv', title: 'Test'),
          backend: backend,
          initialProfile: PlaybackProfile.balanced,
        ),
      ),
    );
    await tester.pump();
    // Auto-select picks 'ru' track id '2' over 'en' id '1'.
    expect(backend.current.selectedAudioId, '2');

    // Space toggles pause.
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(backend.current.playing, isFalse);

    // Right arrow seeks +10s.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(backend.current.position, const Duration(seconds: 40));

    // P cycles to Potato mode.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.pump();
    expect(backend.lastProfile, PlaybackProfile.potato);

    await tester.pumpWidget(const SizedBox.shrink());
    await backend.dispose();
    expect(backend.disposed, isTrue);
  });
}
