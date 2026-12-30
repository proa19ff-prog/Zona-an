import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

/// Minimal UTF-8 helpers using only `dart:ffi` so `pubspec.lock` stays unchanged.
final class _Utf8CString {
  static String read(Pointer<Char> ptr) {
    if (ptr == nullptr) return '';
    final bytes = <int>[];
    final p = ptr.cast<Uint8>();
    var i = 0;
    while (true) {
      final b = (p + i).value;
      if (b == 0) break;
      bytes.add(b);
      i++;
    }
    return utf8.decode(bytes, allowMalformed: true);
  }
}

typedef _AbiVersionNative = Uint32 Function();
typedef _AbiVersionDart = int Function();

typedef _CreateNative = Int32 Function(
  Pointer<Uint8> dataDirUtf8,
  Uint8 portable,
  Pointer<Pointer<Void>> outHandle,
  Pointer<Pointer<Char>> outErr,
);
typedef _CreateDart = int Function(
  Pointer<Uint8> dataDirUtf8,
  int portable,
  Pointer<Pointer<Void>> outHandle,
  Pointer<Pointer<Char>> outErr,
);

typedef _DestroyNative = Void Function(Pointer<Void> handle);
typedef _DestroyDart = void Function(Pointer<Void> handle);

typedef _CallJsonNative = Int32 Function(
  Pointer<Void> handle,
  Pointer<Uint8> commandJson,
  Pointer<Pointer<Char>> outJson,
  Pointer<Pointer<Char>> outErr,
);
typedef _CallJsonDart = int Function(
  Pointer<Void> handle,
  Pointer<Uint8> commandJson,
  Pointer<Pointer<Char>> outJson,
  Pointer<Pointer<Char>> outErr,
);

typedef _StringFreeNative = Void Function(Pointer<Char> ptr);
typedef _StringFreeDart = void Function(Pointer<Char> ptr);

class CoreException implements Exception {
  CoreException(this.message);
  final String message;

  @override
  String toString() => 'CoreException: $message';
}

class CoreSession {
  const CoreSession({
    required this.sessionId,
    required this.url,
    required this.sizeBytes,
    required this.mime,
  });

  final String sessionId;
  final String url;
  final int sizeBytes;
  final String mime;

  factory CoreSession.fromJson(Map<String, Object?> json) => CoreSession(
    sessionId: json['session_id'] as String? ?? '',
    url: json['url'] as String? ?? '',
    sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
    mime: json['mime'] as String? ?? 'application/octet-stream',
  );
}

class TrackPreference {
  const TrackPreference({
    required this.scopeKey,
    this.audioLang,
    this.audioStudio,
    this.subtitleLang,
    this.subtitleOff = false,
  });

  final String scopeKey;
  final String? audioLang;
  final String? audioStudio;
  final String? subtitleLang;
  final bool subtitleOff;

  factory TrackPreference.fromJson(Map<String, Object?> json) =>
      TrackPreference(
        scopeKey: json['scope_key'] as String? ?? '',
        audioLang: json['audio_lang'] as String?,
        audioStudio: json['audio_studio'] as String?,
        subtitleLang: json['subtitle_lang'] as String?,
        subtitleOff: json['subtitle_off'] as bool? ?? false,
      );

  Map<String, Object?> toJson() => {
    'scope_key': scopeKey,
    'audio_lang': audioLang,
    'audio_studio': audioStudio,
    'subtitle_lang': subtitleLang,
    'subtitle_off': subtitleOff,
  };
}

class PlaybackProgress {
  const PlaybackProgress({
    required this.source,
    required this.id,
    required this.positionMs,
    this.durationMs,
    this.bookmarked = false,
  });

  final String source;
  final String id;
  final int positionMs;
  final int? durationMs;
  final bool bookmarked;

  factory PlaybackProgress.fromJson(Map<String, Object?> json) =>
      PlaybackProgress(
        source: json['source'] as String? ?? '',
        id: json['id'] as String? ?? '',
        positionMs: (json['position_ms'] as num?)?.toInt() ?? 0,
        durationMs: (json['duration_ms'] as num?)?.toInt(),
        bookmarked: json['bookmarked'] as bool? ?? false,
      );
}

abstract interface class CoreBridge {
  int get abiVersion;
  String get dataDir;

  Map<String, Object?> ping();
  List<Map<String, Object?>> listSources();
  List<Map<String, Object?>> catalog({
    required String source,
    required String kind,
    String search = '',
    String genre = '',
    int page = 1,
  });
  List<Map<String, Object?>> streams({
    required String source,
    required String kind,
    required String id,
  });
  int scanFolder(String path);
  PlaybackProgress? getProgress({required String source, required String id});
  void saveProgress({
    required String source,
    required String id,
    required int positionMs,
    int? durationMs,
  });
  void setBookmark({
    required String source,
    required String id,
    required bool bookmarked,
  });
  TrackPreference? getTrackPref(String scopeKey);
  void saveTrackPref(TrackPreference pref);
  CoreSession openLocalSession(int id);
  CoreSession openHttpWindowSession({
    required String source,
    required int byteOffset,
    required int sizeBytes,
    required String extension,
  });
  CoreSession openTorrentSession({
    required String torrentPath,
    required int fileIndex,
    int maxPeers = 25,
    int cacheBytes = 256 * 1024 * 1024,
    int? downloadBps,
  });
  void stopSession({String? sessionId});
  String? getSetting(String key);
  void setSetting(String key, String value);
  List<String> libraryRoots();
  int addLibraryRoot(String path);
  void removeLibraryRoot(String path);
  List<PlaybackProgress> shelf(String shelfName, {int page = 1});
  int clearCache();
  Map<String, Object?> tmdbSearch(String query, {String kind = 'movie'});
  List<Map<String, Object?>> webdavList({
    required String url,
    String? username,
    String? password,
  });
  Map<String, Object?> webdavBackup({
    required String url,
    String? username,
    String? password,
  });
  Map<String, Object?> webdavRestore({
    required String url,
    String? username,
    String? password,
  });
  Map<String, Object?> remoteStart({String? pin, bool bindLan = false});
  void remoteStop();
  Map<String, Object?> remoteStatus();
  List<Map<String, Object?>> remotePoll({Map<String, Object?>? snapshot});
  void dispose();
}

/// Allocates a temporary NUL-terminated UTF-8 buffer via `calloc`-free Dart
/// typed allocator fallback using `malloc` from C stdlib.
final class _TempBuffer {
  static Pointer<Uint8> allocateUtf8(String value) {
    final encoded = utf8.encode(value);
    final ptr = _cMalloc(encoded.length + 1).cast<Uint8>();
    if (ptr == nullptr) {
      throw CoreException('Out of native memory');
    }
    final list = ptr.asTypedList(encoded.length + 1);
    list.setAll(0, encoded);
    list[encoded.length] = 0;
    return ptr;
  }

  static Pointer<Pointer<Void>> allocHandleSlot() {
    final ptr = _cMalloc(sizeOf<Pointer<Void>>()).cast<Pointer<Void>>();
    ptr.value = nullptr;
    return ptr;
  }

  static Pointer<Pointer<Char>> allocCharPtrSlot() {
    final ptr = _cMalloc(sizeOf<Pointer<Char>>()).cast<Pointer<Char>>();
    ptr.value = nullptr;
    return ptr;
  }

  static void free(Pointer<NativeType> ptr) {
    if (ptr != nullptr) {
      _cFree(ptr.cast<Void>());
    }
  }

  static final DynamicLibrary _libc = Platform.isWindows
      ? DynamicLibrary.open('ucrtbase.dll')
      : DynamicLibrary.process();

  static final Pointer<Void> Function(int) _cMalloc = _libc
      .lookup<NativeFunction<Pointer<Void> Function(IntPtr)>>('malloc')
      .asFunction();

  static final void Function(Pointer<Void>) _cFree = _libc
      .lookup<NativeFunction<Void Function(Pointer<Void>)>>('free')
      .asFunction();
}

class NativeCoreBridge implements CoreBridge {
  NativeCoreBridge._({
    required this._handle,
    required this._callJson,
    required this._destroy,
    required this._stringFree,
    required this.abiVersion,
    required this.dataDir,
  });

  static DynamicLibrary _openLibrary() {
    if (Platform.isWindows) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      final candidate = '$exeDir${Platform.pathSeparator}core_api.dll';
      if (File(candidate).existsSync()) {
        return DynamicLibrary.open(candidate);
      }
      return DynamicLibrary.open('core_api.dll');
    }
    if (Platform.isAndroid || Platform.isLinux) {
      return DynamicLibrary.open('libcore_api.so');
    }
    if (Platform.isMacOS) {
      return DynamicLibrary.open('libcore_api.dylib');
    }
    return DynamicLibrary.process();
  }

  static NativeCoreBridge open({String? dataDir, bool portable = false}) {
    final lib = _openLibrary();
    final abiFn = lib
        .lookup<NativeFunction<_AbiVersionNative>>('zonan_core_abi_version')
        .asFunction<_AbiVersionDart>();
    final createFn = lib
        .lookup<NativeFunction<_CreateNative>>('zonan_core_create')
        .asFunction<_CreateDart>();
    final destroyFn = lib
        .lookup<NativeFunction<_DestroyNative>>('zonan_core_destroy')
        .asFunction<_DestroyDart>();
    final callFn = lib
        .lookup<NativeFunction<_CallJsonNative>>('zonan_core_call_json')
        .asFunction<_CallJsonDart>();
    final freeStrFn = lib
        .lookup<NativeFunction<_StringFreeNative>>('zonan_core_string_free')
        .asFunction<_StringFreeDart>();

    final abiVersion = abiFn();
    if (abiVersion != 1) {
      throw CoreException('Неподдерживаемая версия ABI ядра: $abiVersion');
    }

    final handleSlot = _TempBuffer.allocHandleSlot();
    final errSlot = _TempBuffer.allocCharPtrSlot();
    Pointer<Uint8> dirPtr = nullptr;
    try {
      if (dataDir != null && dataDir.isNotEmpty) {
        dirPtr = _TempBuffer.allocateUtf8(dataDir);
      }
      final code = createFn(dirPtr, portable ? 1 : 0, handleSlot, errSlot);
      if (code != 0) {
        final err = _readAndFree(errSlot.value, freeStrFn);
        throw CoreException(err.isEmpty ? 'Ошибка запуска ядра ($code)' : err);
      }
      final handle = handleSlot.value;
      if (handle == nullptr) {
        throw CoreException('Ядро вернуло пустой дескриптор');
      }
      final bridge = NativeCoreBridge._(
        handle: handle,
        callJson: callFn,
        destroy: destroyFn,
        stringFree: freeStrFn,
        abiVersion: abiVersion,
        dataDir: '',
      );
      final info = bridge.ping();
      return NativeCoreBridge._(
        handle: handle,
        callJson: callFn,
        destroy: destroyFn,
        stringFree: freeStrFn,
        abiVersion: (info['abi_version'] as num?)?.toInt() ?? abiVersion,
        dataDir: info['data_dir'] as String? ?? '',
      );
    } finally {
      _TempBuffer.free(dirPtr);
      _TempBuffer.free(handleSlot);
      _TempBuffer.free(errSlot);
    }
  }

  static String _readAndFree(Pointer<Char> ptr, _StringFreeDart freeFn) {
    if (ptr == nullptr) return '';
    try {
      return _Utf8CString.read(ptr);
    } finally {
      freeFn(ptr);
    }
  }

  Pointer<Void> _handle;
  final _CallJsonDart _callJson;
  final _DestroyDart _destroy;
  final _StringFreeDart _stringFree;

  @override
  final int abiVersion;

  @override
  final String dataDir;

  Object? _call(Map<String, Object?> command) {
    if (_handle == nullptr) {
      throw CoreException('Ядро уже остановлено');
    }
    final cmdPtr = _TempBuffer.allocateUtf8(jsonEncode(command));
    final outSlot = _TempBuffer.allocCharPtrSlot();
    final errSlot = _TempBuffer.allocCharPtrSlot();
    try {
      final code = _callJson(_handle, cmdPtr, outSlot, errSlot);
      if (code != 0) {
        final err = _readAndFree(errSlot.value, _stringFree);
        throw CoreException(err.isEmpty ? 'Ошибка ядра ($code)' : err);
      }
      final raw = _readAndFree(outSlot.value, _stringFree);
      if (raw.isEmpty) return null;
      return jsonDecode(raw);
    } finally {
      _TempBuffer.free(cmdPtr);
      _TempBuffer.free(outSlot);
      _TempBuffer.free(errSlot);
    }
  }

  Map<String, Object?> _callMap(Map<String, Object?> cmd) {
    final res = _call(cmd);
    if (res is Map<String, Object?>) return res;
    if (res is Map) return res.cast<String, Object?>();
    throw CoreException('Ожидался JSON-объект от ядра');
  }

  List<Map<String, Object?>> _callList(Map<String, Object?> cmd) {
    final res = _call(cmd);
    if (res is List) {
      return res
          .whereType<Map>()
          .map((e) => e.cast<String, Object?>())
          .toList(growable: false);
    }
    throw CoreException('Ожидался JSON-массив от ядра');
  }

  @override
  Map<String, Object?> ping() => _callMap({'op': 'ping'});

  @override
  List<Map<String, Object?>> listSources() => _callList({'op': 'list_sources'});

  @override
  List<Map<String, Object?>> catalog({
    required String source,
    required String kind,
    String search = '',
    String genre = '',
    int page = 1,
  }) => _callList({
    'op': 'catalog',
    'source': source,
    'kind': kind,
    'search': search,
    'genre': genre,
    'page': page,
  });

  @override
  List<Map<String, Object?>> streams({
    required String source,
    required String kind,
    required String id,
  }) => _callList({'op': 'streams', 'source': source, 'kind': kind, 'id': id});

  @override
  int scanFolder(String path) {
    final map = _callMap({'op': 'scan', 'path': path});
    return (map['indexed'] as num?)?.toInt() ?? 0;
  }

  @override
  PlaybackProgress? getProgress({required String source, required String id}) {
    final res = _call({'op': 'get_progress', 'source': source, 'id': id});
    if (res is Map) {
      return PlaybackProgress.fromJson(res.cast<String, Object?>());
    }
    return null;
  }

  @override
  void saveProgress({
    required String source,
    required String id,
    required int positionMs,
    int? durationMs,
  }) {
    _call({
      'op': 'save_progress',
      'source': source,
      'id': id,
      'position_ms': positionMs,
      'duration_ms': durationMs,
    });
  }

  @override
  void setBookmark({
    required String source,
    required String id,
    required bool bookmarked,
  }) {
    _call({
      'op': 'set_bookmark',
      'source': source,
      'id': id,
      'bookmarked': bookmarked,
    });
  }

  @override
  TrackPreference? getTrackPref(String scopeKey) {
    final res = _call({'op': 'get_track_pref', 'scope_key': scopeKey});
    if (res is Map) {
      return TrackPreference.fromJson(res.cast<String, Object?>());
    }
    return null;
  }

  @override
  void saveTrackPref(TrackPreference pref) {
    _call({'op': 'save_track_pref', ...pref.toJson()});
  }

  @override
  CoreSession openLocalSession(int id) => CoreSession.fromJson(
    _callMap({'op': 'open_session', 'kind': 'local', 'id': id}),
  );

  @override
  CoreSession openHttpWindowSession({
    required String source,
    required int byteOffset,
    required int sizeBytes,
    required String extension,
  }) => CoreSession.fromJson(
    _callMap({
      'op': 'open_session',
      'kind': 'http_window',
      'source': source,
      'byte_offset': byteOffset,
      'size_bytes': sizeBytes,
      'extension': extension,
    }),
  );

  @override
  CoreSession openTorrentSession({
    required String torrentPath,
    required int fileIndex,
    int maxPeers = 25,
    int cacheBytes = 256 * 1024 * 1024,
    int? downloadBps,
  }) => CoreSession.fromJson(
    _callMap({
      'op': 'open_session',
      'kind': 'torrent',
      'torrent_path': torrentPath,
      'file_index': fileIndex,
      'use_trackers': true,
      'max_peers': maxPeers,
      'cache_bytes': cacheBytes,
      'download_bps': ?downloadBps,
    }),
  );

  @override
  void stopSession({String? sessionId}) {
    _call({'op': 'stop_session', 'session_id': ?sessionId});
  }

  @override
  String? getSetting(String key) {
    final map = _callMap({'op': 'get_setting', 'key': key});
    return map['value'] as String?;
  }

  @override
  void setSetting(String key, String value) {
    _call({'op': 'set_setting', 'key': key, 'value': value});
  }

  @override
  List<String> libraryRoots() {
    final res = _call({'op': 'library_roots'});
    if (res is List) {
      return res.whereType<String>().toList(growable: false);
    }
    return const [];
  }

  @override
  int addLibraryRoot(String path) {
    final map = _callMap({'op': 'add_library_root', 'path': path});
    return (map['indexed'] as num?)?.toInt() ?? 0;
  }

  @override
  void removeLibraryRoot(String path) {
    _call({'op': 'remove_library_root', 'path': path});
  }

  @override
  List<PlaybackProgress> shelf(String shelfName, {int page = 1}) {
    final list = _callList({'op': 'shelf', 'shelf': shelfName, 'page': page});
    return list.map(PlaybackProgress.fromJson).toList(growable: false);
  }

  @override
  int clearCache() {
    final map = _callMap({'op': 'clear_cache'});
    return (map['removed_files'] as num?)?.toInt() ?? 0;
  }

  @override
  Map<String, Object?> tmdbSearch(String query, {String kind = 'movie'}) =>
      _callMap({'op': 'tmdb_search', 'query': query, 'kind': kind});

  @override
  List<Map<String, Object?>> webdavList({
    required String url,
    String? username,
    String? password,
  }) => _callList({
    'op': 'webdav_list',
    'url': url,
    'username': ?username,
    'password': ?password,
  });

  @override
  Map<String, Object?> webdavBackup({
    required String url,
    String? username,
    String? password,
  }) => _callMap({
    'op': 'webdav_backup',
    'url': url,
    'username': ?username,
    'password': ?password,
  });

  @override
  Map<String, Object?> webdavRestore({
    required String url,
    String? username,
    String? password,
  }) => _callMap({
    'op': 'webdav_restore',
    'url': url,
    'username': ?username,
    'password': ?password,
  });

  @override
  Map<String, Object?> remoteStart({String? pin, bool bindLan = false}) =>
      _callMap({'op': 'remote_start', 'pin': ?pin, 'bind_lan': bindLan});

  @override
  void remoteStop() {
    _call({'op': 'remote_stop'});
  }

  @override
  Map<String, Object?> remoteStatus() => _callMap({'op': 'remote_status'});

  @override
  List<Map<String, Object?>> remotePoll({Map<String, Object?>? snapshot}) {
    final map = _callMap({'op': 'remote_poll', 'snapshot': ?snapshot});
    final cmds = map['commands'];
    if (cmds is List) {
      return cmds
          .whereType<Map>()
          .map((e) => e.cast<String, Object?>())
          .toList(growable: false);
    }
    return const [];
  }

  @override
  void dispose() {
    if (_handle != nullptr) {
      final h = _handle;
      _handle = nullptr;
      _destroy(h);
    }
  }
}
