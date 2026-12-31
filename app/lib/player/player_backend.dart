import 'package:flutter/widgets.dart';

import 'playback_profile.dart';

class MediaSource {
  const MediaSource({
    required this.uri,
    required this.title,
    this.sourceId = 'direct',
    this.mediaId = '',
    this.scopeKey,
    this.mime = 'video/mp4',
    this.resumePosition = Duration.zero,
    this.sessionId,
    this.headers = const {},
  });

  factory MediaSource.direct(String input, {int positionMs = 0}) {
    final raw = input.trim();
    final parsed = Uri.tryParse(raw);
    final address = raw.contains('://');
    // History keys are included in backups. Do not persist possible credentials.
    final privateAddress =
        address &&
        (parsed == null ||
            parsed.userInfo.isNotEmpty ||
            parsed.hasQuery ||
            parsed.hasFragment);
    return MediaSource(
      uri: raw,
      title: address
          ? (parsed?.host.isNotEmpty == true ? parsed!.host : 'Видео')
          : raw.split(RegExp(r'[\\/]')).last,
      mediaId: privateAddress ? '' : raw,
      resumePosition: Duration(milliseconds: positionMs),
    );
  }

  final String uri;
  final String title;
  final String sourceId;
  final String mediaId;
  final String? scopeKey;
  final String mime;
  final Duration resumePosition;
  final String? sessionId;
  final Map<String, String> headers;
}

class AudioTrackInfo {
  const AudioTrackInfo({
    required this.id,
    this.title,
    this.language,
    this.codec,
    this.channels,
    this.isDefault = false,
  });

  final String id;
  final String? title;
  final String? language;
  final String? codec;
  final String? channels;
  final bool isDefault;

  bool get isSpecial => id == 'auto' || id == 'no';

  String get displayLabel {
    if (id == 'auto') return 'Авто';
    if (id == 'no') return 'Без звука';
    final parts = <String>[
      if (language != null && language!.isNotEmpty) language!.toUpperCase(),
      if (title != null && title!.isNotEmpty) title!,
      if (codec != null && codec!.isNotEmpty) codec!,
      if (channels != null && channels!.isNotEmpty) channels!,
    ];
    return parts.isEmpty ? 'Дорожка $id' : parts.join(' · ');
  }
}

class SubtitleTrackInfo {
  const SubtitleTrackInfo({
    required this.id,
    this.title,
    this.language,
    this.isDefault = false,
  });

  final String id;
  final String? title;
  final String? language;
  final bool isDefault;

  bool get isSpecial => id == 'auto' || id == 'no';

  String get displayLabel {
    if (id == 'auto') return 'Авто';
    if (id == 'no') return 'Выкл.';
    final parts = <String>[
      if (language != null && language!.isNotEmpty) language!.toUpperCase(),
      if (title != null && title!.isNotEmpty) title!,
    ];
    return parts.isEmpty ? 'Субтитры $id' : parts.join(' · ');
  }
}

class ChapterInfo {
  const ChapterInfo({
    required this.title,
    required this.start,
    required this.end,
  });

  final String title;
  final Duration start;
  final Duration end;
}

class SubtitleStyle {
  const SubtitleStyle({
    this.fontFamily = 'sans-serif',
    this.fontSize = 42,
    this.colorHex = '#FFFFFFFF',
    this.borderSize = 2.5,
    this.borderColorHex = '#FF000000',
    this.delayMs = 0,
  });

  final String fontFamily;
  final double fontSize;
  final String colorHex;
  final double borderSize;
  final String borderColorHex;
  final int delayMs;

  SubtitleStyle copyWith({
    String? fontFamily,
    double? fontSize,
    String? colorHex,
    double? borderSize,
    String? borderColorHex,
    int? delayMs,
  }) => SubtitleStyle(
    fontFamily: fontFamily ?? this.fontFamily,
    fontSize: fontSize ?? this.fontSize,
    colorHex: colorHex ?? this.colorHex,
    borderSize: borderSize ?? this.borderSize,
    borderColorHex: borderColorHex ?? this.borderColorHex,
    delayMs: delayMs ?? this.delayMs,
  );
}

class PlayerSnapshot {
  const PlayerSnapshot({
    this.playing = false,
    this.buffering = false,
    this.completed = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.volume = 100,
    this.muted = false,
    this.rate = 1.0,
    this.audioTracks = const [],
    this.selectedAudioId,
    this.subtitleTracks = const [],
    this.selectedSubtitleId,
    this.chapters = const [],
    this.error,
  });

  final bool playing;
  final bool buffering;
  final bool completed;
  final Duration position;
  final Duration duration;
  final double volume;
  final bool muted;
  final double rate;
  final List<AudioTrackInfo> audioTracks;
  final String? selectedAudioId;
  final List<SubtitleTrackInfo> subtitleTracks;
  final String? selectedSubtitleId;
  final List<ChapterInfo> chapters;
  final String? error;

  PlayerSnapshot copyWith({
    bool? playing,
    bool? buffering,
    bool? completed,
    Duration? position,
    Duration? duration,
    double? volume,
    bool? muted,
    double? rate,
    List<AudioTrackInfo>? audioTracks,
    String? selectedAudioId,
    List<SubtitleTrackInfo>? subtitleTracks,
    String? selectedSubtitleId,
    List<ChapterInfo>? chapters,
    String? error,
  }) => PlayerSnapshot(
    playing: playing ?? this.playing,
    buffering: buffering ?? this.buffering,
    completed: completed ?? this.completed,
    position: position ?? this.position,
    duration: duration ?? this.duration,
    volume: volume ?? this.volume,
    muted: muted ?? this.muted,
    rate: rate ?? this.rate,
    audioTracks: audioTracks ?? this.audioTracks,
    selectedAudioId: selectedAudioId ?? this.selectedAudioId,
    subtitleTracks: subtitleTracks ?? this.subtitleTracks,
    selectedSubtitleId: selectedSubtitleId ?? this.selectedSubtitleId,
    chapters: chapters ?? this.chapters,
    error: error,
  );
}

/// Extension point for an external Whisper CLI or remote endpoint.
/// No models are bundled inside the application.
abstract interface class WhisperHook {
  Future<String?> transcribeToSrt({
    required String mediaUri,
    required String language,
  });
}

/// Common playback boundary implemented by libmpv (`media_kit`) today and
/// optional Media3 / AVPlayer / External Intent adapters later.
abstract interface class PlayerBackend {
  Stream<PlayerSnapshot> get snapshots;
  PlayerSnapshot get current;

  Widget buildVideoView({BoxFit fit = BoxFit.contain});

  Future<void> applyProfile(PlaybackProfile profile);
  Future<void> applySubtitleStyle(SubtitleStyle style);
  Future<void> open(MediaSource source, {bool autoPlay = true});
  Future<void> playOrPause();
  Future<void> pause();
  Future<void> play();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
  Future<void> setMuted(bool muted);
  Future<void> setRate(double rate);
  Future<void> selectAudioTrack(String id);
  Future<void> selectSubtitleTrack(String id);
  Future<void> stop();
  Future<void> dispose();
}
