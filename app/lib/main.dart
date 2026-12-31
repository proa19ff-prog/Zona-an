import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show appFlavor;
import 'package:media_kit/media_kit.dart';

import 'core/core_bridge.dart';
import 'desktop/desktop_shell.dart';
import 'mobile/mobile_shell.dart';
import 'platform/android_platform_bridge.dart';
import 'player/media_kit_backend.dart';
import 'player/playback_profile.dart';
import 'player/player_backend.dart';
import 'player/player_screen.dart';
import 'state/app_controller.dart';
import 'tv/tv_shell.dart';
import 'ui/theme.dart';
import 'ui/title_card_screen.dart';

typedef PlayerBackendFactory = PlayerBackend Function(PlaybackProfile profile);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (!Platform.isLinux || Platform.environment['DISPLAY'] != null) {
    MediaKit.ensureInitialized();
  }
  runApp(ZonanApp(tv: appFlavor == 'tv'));
}

class ZonanApp extends StatefulWidget {
  const ZonanApp({
    super.key,
    this.tv = false,
    this.core,
    this.backendFactory,
    this.enableAutoCore = true,
  });

  final bool tv;
  final CoreBridge? core;
  final PlayerBackendFactory? backendFactory;
  final bool enableAutoCore;

  @override
  State<ZonanApp> createState() => _ZonanAppState();
}

class _ZonanAppState extends State<ZonanApp> {
  CoreBridge? _core;
  late final AppController _controller;
  late final AndroidPlatformBridge _platform;
  bool _ownsCore = false;
  final _themes = <AppThemeMode, ThemeData>{};

  @override
  void initState() {
    super.initState();
    _platform = AndroidPlatformBridge(
      onStopRequested: () {
        try {
          _core?.stopSession();
        } catch (_) {}
      },
    );
    if (widget.core != null) {
      _core = widget.core;
      _controller = AppController(core: _core);
    } else {
      _controller = AppController();
      if (widget.enableAutoCore) {
        if (Platform.isAndroid) {
          unawaited(_initAndroidCore());
        } else {
          try {
            final opened = NativeCoreBridge.open();
            _core = opened;
            _ownsCore = true;
            _controller.attachCore(opened);
          } catch (e) {
            _controller.setStatus('Ошибка запуска ядра: $e');
          }
        }
      }
    }
  }

  Future<void> _initAndroidCore() async {
    try {
      final dir = await _platform.getDataDir();
      final opened = NativeCoreBridge.open(dataDir: dir);
      if (!mounted) {
        opened.dispose();
        return;
      }
      _core = opened;
      _ownsCore = true;
      _controller.attachCore(opened);
    } catch (e) {
      if (mounted) {
        _controller.setStatus('Ошибка запуска ядра: $e');
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _platform.dispose();
    if (_ownsCore) {
      _core?.dispose();
    }
    super.dispose();
  }

  PlayerBackend _createBackend() {
    final factory = widget.backendFactory;
    if (factory != null) return factory(_controller.profile);
    return MediaKitPlayerBackend(initialProfile: _controller.profile);
  }

  Future<void> _launchPlayer(BuildContext ctx, MediaSource source) async {
    final backend = _createBackend();
    try {
      await Navigator.of(ctx).push(
        MaterialPageRoute<void>(
          builder: (_) => PlayerScreen(
            source: source,
            backend: backend,
            initialProfile: _controller.profile,
            core: _core,
            platform: _platform,
            tv: widget.tv,
            normalizeVolume: _controller.effectiveNormalizeVolume,
            trackSelector: _controller.trackSelector,
            onProfileChanged: _controller.setProfile,
          ),
        ),
      );
      _controller.refreshAll();
    } finally {
      await backend.dispose();
    }
  }

  Future<void> _openDirectPath(
    BuildContext ctx,
    String raw, {
    int positionMs = 0,
  }) async {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return;
    await _launchPlayer(
      ctx,
      MediaSource.direct(trimmed, positionMs: positionMs),
    );
  }

  Future<void> _openEntry(BuildContext ctx, CatalogEntry entry) async {
    final core = _core;
    if (core == null) return;
    List<Map<String, Object?>> streams = const [];
    try {
      streams = core.streams(
        source: entry.source,
        kind: entry.kind,
        id: entry.id,
      );
    } catch (_) {
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          const SnackBar(
            content: Text('Не удалось получить варианты просмотра'),
          ),
        );
      }
      return;
    }
    if (!ctx.mounted) return;
    await Navigator.of(ctx).push(
      MaterialPageRoute<void>(
        builder: (cardCtx) => TitleCardScreen(
          entry: entry,
          controller: _controller,
          streams: streams,
          tv: widget.tv,
          onPlayStream: (stream) =>
              unawaited(_playStream(cardCtx, entry, stream)),
        ),
      ),
    );
  }

  Future<void> _playStream(
    BuildContext ctx,
    CatalogEntry entry,
    Map<String, Object?> stream,
  ) async {
    final core = _core;
    if (core == null) return;
    try {
      final kind = stream['kind'] as String? ?? '';
      final saved = core.getProgress(source: entry.source, id: entry.id);
      CoreSession session;
      if (kind == 'file') {
        final rawId = int.tryParse(entry.id) ?? 0;
        session = core.openLocalSession(rawId);
      } else {
        session = core.openHttpWindowSession(
          source: stream['source'] as String? ?? '',
          byteOffset: (stream['byte_offset'] as num?)?.toInt() ?? 0,
          sizeBytes: (stream['size_bytes'] as num?)?.toInt() ?? 0,
          extension: stream['extension'] as String? ?? 'mp4',
        );
      }
      if (!ctx.mounted) return;
      await _launchPlayer(
        ctx,
        MediaSource(
          uri: session.url,
          title: entry.title,
          sourceId: entry.source,
          mediaId: entry.id,
          scopeKey: entry.scopeKey,
          mime: session.mime,
          sessionId: session.sessionId,
          resumePosition: Duration(
            milliseconds: saved != null && saved.durationMs != saved.positionMs
                ? saved.positionMs
                : 0,
          ),
        ),
      );
    } catch (e) {
      if (ctx.mounted) {
        ScaffoldMessenger.of(
          ctx,
        ).showSnackBar(SnackBar(content: Text('Ошибка открытия потока: $e')));
      }
    }
  }

  void _resume(BuildContext ctx, String source, String id, int positionMs) {
    if (source == 'direct') {
      unawaited(_openDirectPath(ctx, id, positionMs: positionMs));
      return;
    }
    final entry = _controller.lookup(source, id);
    if (entry != null) {
      try {
        final streams = _core?.streams(
          source: source,
          kind: entry.kind,
          id: id,
        );
        if (streams != null && streams.isNotEmpty) {
          final preferred = streams
              .where((s) => s['quality'] == _controller.qualityFilter)
              .firstOrNull;
          unawaited(_playStream(ctx, entry, preferred ?? streams.first));
          return;
        }
      } catch (_) {
        // Keep the error local to the current screen.
      }
    }
    ScaffoldMessenger.of(ctx).showSnackBar(
      const SnackBar(
        content: Text('Видео недоступно. Проверьте источник в настройках.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        return MaterialApp(
          title: 'Zonan',
          debugShowCheckedModeBanner: false,
          theme: _themes.putIfAbsent(
            _controller.themeMode,
            () => buildZonanTheme(_controller.themeMode),
          ),
          home: Builder(
            builder: (homeCtx) {
              if (widget.tv) {
                return TvShell(
                  controller: _controller,
                  onOpenEntry: (e) => unawaited(_openEntry(homeCtx, e)),
                  onOpenDirectPath: (p) =>
                      unawaited(_openDirectPath(homeCtx, p)),
                  onResume: (s, id, pos) => _resume(homeCtx, s, id, pos),
                );
              }
              return LayoutBuilder(
                builder: (layoutCtx, constraints) {
                  final narrow = constraints.maxWidth < 680;
                  if (Platform.isAndroid || Platform.isIOS || narrow) {
                    return MobileShell(
                      controller: _controller,
                      onOpenEntry: (e) => unawaited(_openEntry(homeCtx, e)),
                      onOpenDirectPath: (p) =>
                          unawaited(_openDirectPath(homeCtx, p)),
                      onResume: (s, id, pos) => _resume(homeCtx, s, id, pos),
                    );
                  }
                  return DesktopShell(
                    controller: _controller,
                    onOpenEntry: (e) => unawaited(_openEntry(homeCtx, e)),
                    onOpenDirectPath: (p) =>
                        unawaited(_openDirectPath(homeCtx, p)),
                    onResume: (s, id, pos) => _resume(homeCtx, s, id, pos),
                  );
                },
              );
            },
          ),
        );
      },
    );
  }
}
