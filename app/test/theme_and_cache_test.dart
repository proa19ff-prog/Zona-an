import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zonan/ui/poster_cache.dart';
import 'package:zonan/ui/theme.dart';

void main() {
  test('OLED theme uses pure black background', () {
    final oled = buildZonanTheme(AppThemeMode.oled);
    final light = buildZonanTheme(AppThemeMode.light);
    expect(oled.scaffoldBackgroundColor, kOledBg);
    expect(light.brightness.name, 'light');
  });

  test('PosterDiskCache evicts oldest files beyond byte cap', () async {
    final tmp = await Directory.systemTemp.createTemp('zonan_poster_test_');
    addTearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });
    final cache = PosterDiskCache(directory: tmp, maxBytes: 10);
    await cache.store('a', List.filled(6, 1));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await cache.store('b', List.filled(6, 2));
    expect(await cache.lookup('a'), isNull);
    expect(await cache.lookup('b'), isNotNull);
  });
}
