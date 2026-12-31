import 'package:flutter/foundation.dart';

import '../core/core_bridge.dart';
import '../integrations/scrobbler.dart';
import '../player/playback_profile.dart';
import '../player/track_selector.dart';
import '../ui/theme.dart';

class CatalogEntry {
  const CatalogEntry({
    required this.source,
    required this.kind,
    required this.id,
    required this.title,
    this.year,
    this.description = '',
    this.genres = const [],
    this.season,
    this.episode,
    this.quality,
    this.qualities = const [],
    this.hdr = false,
    this.officialUrl,
    this.attribution,
    this.license,
  });

  final String source;
  final String kind;
  final String id;
  final String title;
  final int? year;
  final String description;
  final List<String> genres;
  final int? season;
  final int? episode;
  final String? quality;
  final List<String> qualities;

  String get compactCaption => [
    if (season != null && episode != null)
      'S${season}E$episode'
    else if (year != null)
      '$year',
    if (quality != null && source != 'open-demo')
      quality!
    else if (genres.isNotEmpty)
      _genreLabel(genres.last),
    if (hdr) 'HDR',
  ].join('  ·  ');

  static String _genreLabel(String genre) => switch (genre) {
    'animation' => 'Анимация',
    'fantasy' => 'Фэнтези',
    'comedy' => 'Комедия',
    _ => genre,
  };

  String get caption => [
    if (year != null) '$year',
    if (season != null) 'Сезон $season',
    if (episode != null) 'Серия $episode',
    for (final genre in genres.reversed) _genreLabel(genre),
    if (source != 'open-demo' && quality != null) quality!,
    if (hdr) 'HDR',
  ].join('  ·  ');
  final bool hdr;
  final String? officialUrl;
  final String? attribution;
  final String? license;

  String get scopeKey =>
      season != null ? '$source:series:$title' : '$source:$id';

  String get badgeLine => [
    if (year != null) '$year',
    if (season != null && episode != null)
      'S${season.toString().padLeft(2, '0')}E${episode.toString().padLeft(2, '0')}',
    if (quality != null && quality!.isNotEmpty) quality!,
    if (hdr) 'HDR',
    if (license != null && license!.isNotEmpty) license!,
  ].join(' · ');

  factory CatalogEntry.fromJson(
    String source,
    String kind,
    Map<String, Object?> json,
  ) => CatalogEntry(
    source: source,
    kind: kind,
    id: json['id'] as String? ?? '',
    title: json['title'] as String? ?? '',
    year: (json['year'] as num?)?.toInt(),
    description: json['description'] as String? ?? '',
    genres:
        (json['genres'] as List?)?.whereType<String>().toList(
          growable: false,
        ) ??
        const [],
    season: (json['season'] as num?)?.toInt(),
    episode: (json['episode'] as num?)?.toInt(),
    quality: json['quality'] as String?,
    qualities:
        (json['qualities'] as List?)?.whereType<String>().toList() ?? const [],
    hdr: json['hdr'] as bool? ?? false,
    officialUrl: json['official_url'] as String?,
    attribution: json['attribution'] as String?,
    license: json['license'] as String?,
  );
}

class AppController extends ChangeNotifier {
  AppController({this.core}) {
    _loadInitial();
  }

  CoreBridge? core;

  void attachCore(CoreBridge next) {
    core = next;
    statusMessage = null;
    _loadInitial();
    notifyListeners();
  }

  void setStatus(String message) {
    statusMessage = message;
    notifyListeners();
  }

  int tabIndex = 0;
  AppThemeMode themeMode = AppThemeMode.dark;
  bool? _compactCatalog;
  // Keep the original default until the viewer explicitly chooses a layout.
  bool get compactCatalog =>
      _compactCatalog ??
      (localMovies.length + localSeries.length + demoItems.length > 2);

  void toggleCatalogLayout() {
    final next = !compactCatalog;
    _compactCatalog = next;
    _saveSetting('catalog_layout', next ? 'compact' : 'large');
    notifyListeners();
  }

  PlaybackProfile profile = PlaybackProfile.balanced;
  bool normalizeVolume = false;
  bool portableMode = false;
  String searchQuery = '';
  bool searchOpen = false;
  void toggleSearch() {
    searchOpen = !searchOpen;
    if (!searchOpen) searchQuery = '';
    notifyListeners();
  }

  String? qualityFilter;
  bool hdrOnly = false;
  String? languageFilter;
  String preferredLangsRaw = 'ru,en';
  String preferredStudiosRaw = '';
  String tmdbApiKey = '';
  String whisperEndpoint = '';
  String webdavUrl = '';
  String webdavUser = '';
  String webdavPassword = '';
  String? remoteAddr;
  String? remotePin;
  bool remoteActive = false;
  String? statusMessage;

  final ScrobblerClient scrobbler = const DisabledScrobbler('Trakt / Simkl');

  List<CatalogEntry> demoItems = const [];
  List<CatalogEntry> localMovies = const [];
  List<CatalogEntry> localSeries = const [];
  List<String> libraryRoots = const [];
  List<PlaybackProgress> continueShelf = const [];
  List<PlaybackProgress> historyShelf = const [];
  List<PlaybackProgress> bookmarksShelf = const [];

  TrackSelector get trackSelector => TrackSelector(
    preferredLanguages: preferredLangsRaw
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false),
    preferredStudios: preferredStudiosRaw
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false),
  );

  bool get effectiveNormalizeVolume =>
      normalizeVolume && profile.allowVolumeNormalization;

  Iterable<CatalogEntry> get library =>
      localMovies.followedBy(localSeries).followedBy(demoItems);
  CatalogEntry? lookup(String source, String id) =>
      library.where((e) => e.source == source && e.id == id).firstOrNull;
  bool get filtered => qualityFilter != null || hdrOnly;
  void applyFilters(String? quality, bool hdr, {bool clearSearch = false}) {
    qualityFilter = quality;
    hdrOnly = hdr;
    if (clearSearch) searchQuery = '';
    notifyListeners();
  }

  List<CatalogEntry> get allCatalogItems {
    final all = library;
    final q = searchQuery.trim().toLowerCase();
    return all
        .where((item) {
          if (q.isNotEmpty && !item.title.toLowerCase().contains(q)) {
            return false;
          }
          if (hdrOnly && !item.hdr) return false;
          if (qualityFilter != null &&
              !item.qualities.contains(qualityFilter) &&
              (item.quality ?? '').toLowerCase() !=
                  qualityFilter!.toLowerCase()) {
            return false;
          }
          return true;
        })
        .toList(growable: false);
  }

  void _loadInitial() {
    final c = core;
    if (c == null) return;
    try {
      final info = c.ping();
      portableMode = info['portable'] as bool? ?? false;
      themeMode = AppThemeMode.fromId(c.getSetting('theme'));
      _compactCatalog = switch (c.getSetting('catalog_layout')) {
        'compact' => true,
        'large' => false,
        _ => null,
      };
      final savedProfile = c.getSetting('profile');
      if (savedProfile != null) {
        profile =
            PlaybackProfile.values
                .where((p) => p.name == savedProfile)
                .firstOrNull ??
            PlaybackProfile.balanced;
      }
      normalizeVolume = c.getSetting('normalize_volume') == '1';
      preferredLangsRaw = c.getSetting('preferred_langs') ?? 'ru,en';
      preferredStudiosRaw = c.getSetting('preferred_studios') ?? '';
      tmdbApiKey = c.getSetting('tmdb_api_key') ?? '';
      whisperEndpoint = c.getSetting('whisper_endpoint') ?? '';
      webdavUrl = c.getSetting('webdav_url') ?? '';
      webdavUser = c.getSetting('webdav_user') ?? '';
      refreshAll();
    } catch (e) {
      statusMessage = 'Ошибка инициализации ядра: $e';
    }
  }

  void refreshAll() {
    final c = core;
    if (c == null) return;
    try {
      demoItems = c
          .catalog(source: 'open-demo', kind: 'movie')
          .map((m) => CatalogEntry.fromJson('open-demo', 'movie', m))
          .toList(growable: false);
      localMovies = c
          .catalog(source: 'local-library', kind: 'movie')
          .map((m) => CatalogEntry.fromJson('local-library', 'movie', m))
          .toList(growable: false);
      localSeries = c
          .catalog(source: 'local-library', kind: 'series')
          .map((m) => CatalogEntry.fromJson('local-library', 'series', m))
          .toList(growable: false);
      libraryRoots = c.libraryRoots();
      continueShelf = c.shelf('continue');
      historyShelf = c.shelf('history');
      bookmarksShelf = c.shelf('bookmarks');
      final remote = c.remoteStatus();
      remoteActive = remote['active'] as bool? ?? false;
      remoteAddr = remote['addr'] as String?;
      remotePin = remote['pin'] as String?;
      notifyListeners();
    } catch (e) {
      statusMessage = 'Ошибка обновления данных: $e';
      notifyListeners();
    }
  }

  void setTab(int index) {
    if (tabIndex == index) return;
    tabIndex = index;
    notifyListeners();
  }

  void setSearch(String query) {
    searchQuery = query;
    notifyListeners();
  }

  void setTheme(AppThemeMode mode) {
    themeMode = mode;
    _saveSetting('theme', mode.id);
    notifyListeners();
  }

  void setProfile(PlaybackProfile next) {
    profile = next;
    _saveSetting('profile', next.name);
    notifyListeners();
  }

  void setNormalizeVolume(bool enabled) {
    normalizeVolume = enabled;
    _saveSetting('normalize_volume', enabled ? '1' : '0');
    notifyListeners();
  }

  void saveTrackPreferences({required String langs, required String studios}) {
    preferredLangsRaw = langs;
    preferredStudiosRaw = studios;
    _saveSetting('preferred_langs', langs);
    _saveSetting('preferred_studios', studios);
    notifyListeners();
  }

  void saveTmdbKey(String key) {
    tmdbApiKey = key.trim();
    _saveSetting('tmdb_api_key', tmdbApiKey);
    statusMessage = tmdbApiKey.isEmpty
        ? 'Ключ TMDB очищен'
        : 'Ключ TMDB сохранён локально в SQLite';
    notifyListeners();
  }

  void saveWhisperEndpoint(String value) {
    whisperEndpoint = value.trim();
    _saveSetting('whisper_endpoint', whisperEndpoint);
    statusMessage = 'Настройка Whisper сохранена';
    notifyListeners();
  }

  void addFolder(String path) {
    final c = core;
    if (c == null || path.trim().isEmpty) return;
    try {
      final count = c.addLibraryRoot(path.trim());
      statusMessage = 'Проиндексировано файлов: $count';
      refreshAll();
    } catch (e) {
      statusMessage = 'Ошибка сканирования: $e';
      notifyListeners();
    }
  }

  void removeFolder(String path) {
    final c = core;
    if (c == null) return;
    try {
      c.removeLibraryRoot(path);
      statusMessage = 'Папка удалена из библиотеки';
      refreshAll();
    } catch (e) {
      statusMessage = 'Ошибка удаления: $e';
      notifyListeners();
    }
  }

  void toggleBookmark(CatalogEntry entry) {
    final c = core;
    if (c == null) return;
    try {
      final current = c.getProgress(source: entry.source, id: entry.id);
      final next = !(current?.bookmarked ?? false);
      c.setBookmark(source: entry.source, id: entry.id, bookmarked: next);
      statusMessage = next ? 'Добавлено в закладки' : 'Удалено из закладок';
      refreshAll();
    } catch (e) {
      statusMessage = 'Ошибка закладки: $e';
      notifyListeners();
    }
  }

  bool isBookmarked(CatalogEntry entry) =>
      bookmarksShelf.any((p) => p.source == entry.source && p.id == entry.id);

  void clearCache() {
    final c = core;
    if (c == null) return;
    try {
      final removed = c.clearCache();
      statusMessage = 'Очищено временных файлов: $removed';
      notifyListeners();
    } catch (e) {
      statusMessage = 'Ошибка очистки кэша: $e';
      notifyListeners();
    }
  }

  void startRemote({bool bindLan = false}) {
    final c = core;
    if (c == null) return;
    try {
      final res = c.remoteStart(bindLan: bindLan);
      remoteActive = res['active'] as bool? ?? false;
      remoteAddr = res['addr'] as String?;
      remotePin = res['pin'] as String?;
      statusMessage = 'LAN-пульт запущен ($remoteAddr, PIN $remotePin)';
      notifyListeners();
    } catch (e) {
      statusMessage = 'Ошибка запуска пульта: $e';
      notifyListeners();
    }
  }

  void stopRemote() {
    final c = core;
    if (c == null) return;
    try {
      c.remoteStop();
      remoteActive = false;
      remoteAddr = null;
      remotePin = null;
      statusMessage = 'LAN-пульт остановлен';
      notifyListeners();
    } catch (e) {
      statusMessage = 'Ошибка остановки пульта: $e';
      notifyListeners();
    }
  }

  void runWebDavBackup({
    required String url,
    required String user,
    required String password,
  }) {
    final c = core;
    if (c == null || url.trim().isEmpty) return;
    webdavUrl = url.trim();
    webdavUser = user.trim();
    webdavPassword = password;
    _saveSetting('webdav_url', webdavUrl);
    _saveSetting('webdav_user', webdavUser);
    try {
      final res = c.webdavBackup(
        url: webdavUrl,
        username: webdavUser.isEmpty ? null : webdavUser,
        password: webdavPassword.isEmpty ? null : webdavPassword,
      );
      statusMessage =
          'Бэкап отправлен (${res['playback_items'] ?? 0} записей истории)';
    } catch (e) {
      statusMessage = 'Ошибка WebDAV-бэкапа: $e';
    }
    notifyListeners();
  }

  void runWebDavRestore({
    required String url,
    required String user,
    required String password,
  }) {
    final c = core;
    if (c == null || url.trim().isEmpty) return;
    try {
      final res = c.webdavRestore(
        url: url.trim(),
        username: user.trim().isEmpty ? null : user.trim(),
        password: password.isEmpty ? null : password,
      );
      statusMessage = 'Восстановлено записей: ${res['imported'] ?? 0}';
      refreshAll();
    } catch (e) {
      statusMessage = 'Ошибка восстановления WebDAV: $e';
      notifyListeners();
    }
  }

  void _saveSetting(String key, String value) {
    try {
      core?.setSetting(key, value);
    } catch (_) {}
  }
}
