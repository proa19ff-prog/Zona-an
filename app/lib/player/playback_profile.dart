import 'dart:io';

/// Resource and decoding profiles shared between the player and P2P engine.
enum PlaybackProfile {
  balanced,
  potato,
  quality;

  String get label => switch (this) {
    PlaybackProfile.balanced => 'Баланс',
    PlaybackProfile.potato => 'Режим тапка',
    PlaybackProfile.quality => 'Качество',
  };

  String get subtitle => switch (this) {
    PlaybackProfile.balanced => 'Автовыбор железа, умеренный буфер',
    PlaybackProfile.potato => 'Bilinear, без фильтров, кэш 24 МБ, 25 пиров',
    PlaybackProfile.quality => 'Расширенный кэш, HDR/апскейл при поддержке',
  };

  int get maxPeers => switch (this) {
    PlaybackProfile.potato => 25,
    PlaybackProfile.balanced => 40,
    PlaybackProfile.quality => 64,
  };

  int get torrentCacheBytes => switch (this) {
    PlaybackProfile.potato => 256 * 1024 * 1024,
    PlaybackProfile.balanced => 512 * 1024 * 1024,
    PlaybackProfile.quality => 1024 * 1024 * 1024,
  };

  bool get preloadNextEpisode => this == PlaybackProfile.quality;

  bool get allowVolumeNormalization => this != PlaybackProfile.potato;

  PlaybackProfile get next => switch (this) {
    PlaybackProfile.balanced => PlaybackProfile.potato,
    PlaybackProfile.potato => PlaybackProfile.quality,
    PlaybackProfile.quality => PlaybackProfile.balanced,
  };

  /// Exact libmpv properties applied for the selected hardware profile.
  Map<String, String> mpvProperties({bool? isAndroid}) {
    final android = isAndroid ?? Platform.isAndroid;
    return switch (this) {
      PlaybackProfile.potato => {
        'hwdec': android ? 'mediacodec-copy' : 'auto-safe',
        'scale': 'bilinear',
        'dscale': 'bilinear',
        'cscale': 'bilinear',
        'deband': 'no',
        'correct-downscaling': 'no',
        'linear-downscaling': 'no',
        'sigmoid-upscaling': 'no',
        'demuxer-max-bytes': '24MiB',
        'demuxer-max-back-bytes': '8MiB',
        'vd-lavc-skiploopfilter': 'nonref',
        'af': '',
      },
      PlaybackProfile.balanced => {
        'hwdec': android ? 'mediacodec' : 'auto-safe',
        'scale': 'spline36',
        'dscale': 'mitchell',
        'deband': 'no',
        'demuxer-max-bytes': '64MiB',
        'demuxer-max-back-bytes': '16MiB',
        'vd-lavc-skiploopfilter': 'default',
      },
      PlaybackProfile.quality => {
        'hwdec': android ? 'mediacodec' : 'auto',
        'scale': 'spline36',
        'dscale': 'mitchell',
        'cscale': 'spline36',
        'deband': 'yes',
        'demuxer-max-bytes': '128MiB',
        'demuxer-max-back-bytes': '32MiB',
        'vd-lavc-skiploopfilter': 'none',
      },
    };
  }
}
