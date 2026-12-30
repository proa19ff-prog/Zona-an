import 'package:flutter_test/flutter_test.dart';
import 'package:zonan/player/playback_profile.dart';

void main() {
  test('potato profile applies lightweight mpv properties and limits', () {
    final props = PlaybackProfile.potato.mpvProperties(isAndroid: true);
    expect(props['scale'], 'bilinear');
    expect(props['demuxer-max-bytes'], '24MiB');
    expect(props['demuxer-max-back-bytes'], '8MiB');
    expect(props['vd-lavc-skiploopfilter'], 'nonref');
    expect(props['hwdec'], 'mediacodec-copy');
    expect(props['af'], '');
    expect(PlaybackProfile.potato.maxPeers, 25);
    expect(PlaybackProfile.potato.allowVolumeNormalization, isFalse);
    expect(PlaybackProfile.potato.preloadNextEpisode, isFalse);
  });

  test('profiles cycle deterministically', () {
    expect(PlaybackProfile.balanced.next, PlaybackProfile.potato);
    expect(PlaybackProfile.potato.next, PlaybackProfile.quality);
    expect(PlaybackProfile.quality.next, PlaybackProfile.balanced);
  });
}
