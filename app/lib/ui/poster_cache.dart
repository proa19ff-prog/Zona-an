import 'dart:io';

/// Lightweight on-disk LRU cache for 240–320 px WebP poster thumbnails.
/// Evicts oldest entries once total bytes exceed [maxBytes].
class PosterDiskCache {
  PosterDiskCache({required this.directory, this.maxBytes = 64 * 1024 * 1024});

  final Directory directory;
  final int maxBytes;

  Future<File?> lookup(String key) async {
    final file = _fileFor(key);
    if (!await file.exists()) return null;
    try {
      await file.setLastModified(DateTime.now());
    } catch (_) {}
    return file;
  }

  Future<File> store(String key, List<int> webpBytes) async {
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    final file = _fileFor(key);
    await file.writeAsBytes(webpBytes, flush: true);
    await evictIfNeeded();
    return file;
  }

  Future<int> evictIfNeeded() async {
    if (!await directory.exists()) return 0;
    final entries = <({File file, int bytes, DateTime mtime})>[];
    var total = 0;
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      try {
        final stat = await entity.stat();
        entries.add((file: entity, bytes: stat.size, mtime: stat.modified));
        total += stat.size;
      } catch (_) {}
    }
    if (total <= maxBytes) return 0;
    entries.sort((a, b) => a.mtime.compareTo(b.mtime));
    var removed = 0;
    for (final item in entries) {
      if (total <= maxBytes) break;
      try {
        await item.file.delete();
        total -= item.bytes;
        removed++;
      } catch (_) {}
    }
    return removed;
  }

  File _fileFor(String key) {
    final safe = key
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9._-]'), '_')
        .replaceAll('..', '_');
    final clipped = safe.length > 96 ? safe.substring(0, 96) : safe;
    return File('${directory.path}${Platform.pathSeparator}$clipped.webp');
  }
}
