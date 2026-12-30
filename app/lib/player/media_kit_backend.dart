import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'playback_profile.dart';
import 'player_backend.dart';

/// libmpv-backed player via `media_kit`. Video frames stay strictly in the
/// native GPU/texture pipeline; Dart only receives state events.
class MediaKitPlayerBackend implements PlayerBackend {
  MediaKitPlayerBackend({
    PlaybackProfile initialProfile = PlaybackProfile.balanced,
  }) : _profile = initialProfile {
    _player = Player(
      configuration: const PlayerConfiguration(logLevel: MPVLogLevel.warn),
    );
    _controller = VideoController(
      _player,
      configuration: const VideoControllerConfiguration(
        enableHardwareAcceleration: true,
      ),
    );
    _wireStreams();
    unawaited(applyProfile(initialProfile));
  }

  late final Player _player;
  late final VideoController _controller;
  final _events = StreamController<PlayerSnapshot>.broadcast();
  final _subs = <StreamSubscription<dynamic>>[];
  PlayerSnapshot _snapshot = const PlayerSnapshot();
  PlaybackProfile _profile;
  double _lastVolume = 100;
  bool _disposed = false;

  void _emit(PlayerSnapshot next) {
    if (_disposed) return;
    _snapshot = next;
    _events.add(next);
  }

  void _wireStreams() {
    _subs.add(
      _player.stream.playing.listen(
        (v) => _emit(_snapshot.copyWith(playing: v)),
      ),
    );
    _subs.add(
      _player.stream.buffering.listen(
        (v) => _emit(_snapshot.copyWith(buffering: v)),
      ),
    );
    _subs.add(
      _player.stream.completed.listen(
        (v) => _emit(_snapshot.copyWith(completed: v)),
      ),
    );
    _subs.add(
      _player.stream.position.listen(
        (v) => _emit(_snapshot.copyWith(position: v)),
      ),
    );
    _subs.add(
      _player.stream.duration.listen(
        (v) => _emit(_snapshot.copyWith(duration: v)),
      ),
    );
    _subs.add(
      _player.stream.rate.listen((v) => _emit(_snapshot.copyWith(rate: v))),
    );
    _subs.add(
      _player.stream.volume.listen(
        (v) => _emit(_snapshot.copyWith(volume: v, muted: v <= 0.01)),
      ),
    );
    _subs.add(
      _player.stream.error.listen((msg) {
        if (msg.isNotEmpty) {
          _emit(_snapshot.copyWith(error: msg));
        }
      }),
    );
    _subs.add(
      _player.stream.tracks.listen((tracks) {
        final audio = tracks.audio
            .map(
              (t) => AudioTrackInfo(
                id: t.id,
                title: t.title,
                language: t.language,
                codec: t.codec,
                channels: t.channels,
                isDefault: t.isDefault ?? false,
              ),
            )
            .toList(growable: false);
        final sub = tracks.subtitle
            .map(
              (t) => SubtitleTrackInfo(
                id: t.id,
                title: t.title,
                language: t.language,
                isDefault: t.isDefault ?? false,
              ),
            )
            .toList(growable: false);
        _emit(_snapshot.copyWith(audioTracks: audio, subtitleTracks: sub));
      }),
    );
    _subs.add(
      _player.stream.track.listen(
        (t) => _emit(
          _snapshot.copyWith(
            selectedAudioId: t.audio.id,
            selectedSubtitleId: t.subtitle.id,
          ),
        ),
      ),
    );
  }

  @override
  Stream<PlayerSnapshot> get snapshots => _events.stream;

  @override
  PlayerSnapshot get current => _snapshot;

  @override
  Widget buildVideoView({BoxFit fit = BoxFit.contain}) {
    return Video(
      controller: _controller,
      fit: fit,
      controls: NoVideoControls,
      filterQuality: _profile == PlaybackProfile.potato
          ? FilterQuality.low
          : FilterQuality.medium,
      fill: const Color(0xFF000000),
      wakelock: true,
    );
  }

  Future<void> _setMpvProperty(String key, String value) async {
    final platform = _player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty(key, value);
    }
  }

  @override
  Future<void> applyProfile(PlaybackProfile profile) async {
    _profile = profile;
    for (final entry in profile.mpvProperties().entries) {
      await _setMpvProperty(entry.key, entry.value);
    }
  }

  @override
  Future<void> applySubtitleStyle(SubtitleStyle style) async {
    await _setMpvProperty('sub-font', style.fontFamily);
    await _setMpvProperty('sub-font-size', style.fontSize.round().toString());
    await _setMpvProperty('sub-color', style.colorHex);
    await _setMpvProperty(
      'sub-border-size',
      style.borderSize.toStringAsFixed(1),
    );
    await _setMpvProperty('sub-border-color', style.borderColorHex);
    await _setMpvProperty(
      'sub-delay',
      (style.delayMs / 1000.0).toStringAsFixed(3),
    );
  }

  @override
  Future<void> open(MediaSource source, {bool autoPlay = true}) async {
    _emit(_snapshot.copyWith(error: null, completed: false));
    await _player.open(
      Media(
        source.uri,
        httpHeaders: source.headers.isEmpty ? null : source.headers,
        start: source.resumePosition > Duration.zero
            ? source.resumePosition
            : null,
      ),
      play: autoPlay,
    );
  }

  @override
  Future<void> playOrPause() => _player.playOrPause();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> seek(Duration position) {
    final clamped = position < Duration.zero ? Duration.zero : position;
    return _player.seek(clamped);
  }

  @override
  Future<void> setVolume(double volume) {
    final clamped = volume.clamp(0.0, 100.0);
    if (clamped > 0.01) {
      _lastVolume = clamped;
    }
    return _player.setVolume(clamped);
  }

  @override
  Future<void> setMuted(bool muted) =>
      _player.setVolume(muted ? 0.0 : _lastVolume.clamp(10.0, 100.0));

  @override
  Future<void> setRate(double rate) => _player.setRate(rate.clamp(0.25, 3.0));

  @override
  Future<void> selectAudioTrack(String id) async {
    final match = _player.state.tracks.audio
        .where((t) => t.id == id)
        .firstOrNull;
    if (match != null) {
      await _player.setAudioTrack(match);
    }
  }

  @override
  Future<void> selectSubtitleTrack(String id) async {
    if (id == 'no') {
      await _player.setSubtitleTrack(SubtitleTrack.no());
      return;
    }
    final match = _player.state.tracks.subtitle
        .where((t) => t.id == id)
        .firstOrNull;
    if (match != null) {
      await _player.setSubtitleTrack(match);
    }
  }

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    await _events.close();
    await _player.dispose();
  }
}
