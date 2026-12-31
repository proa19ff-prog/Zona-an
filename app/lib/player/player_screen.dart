import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/core_bridge.dart';
import '../ui/theme.dart' show kAccent;
import '../platform/android_platform_bridge.dart';
import 'chapter_utils.dart';
import 'playback_profile.dart';
import 'player_backend.dart';
import 'track_selector.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.source,
    required this.backend,
    required this.initialProfile,
    this.core,
    this.platform,
    this.tv = false,
    this.normalizeVolume = false,
    this.trackSelector = const TrackSelector(),
    this.onProfileChanged,
  });

  final MediaSource source;
  final PlayerBackend backend;
  final PlaybackProfile initialProfile;
  final CoreBridge? core;
  final AndroidPlatformBridge? platform;
  final bool tv;
  final bool normalizeVolume;
  final TrackSelector trackSelector;
  final ValueChanged<PlaybackProfile>? onProfileChanged;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  final _focusNode = FocusNode(debugLabel: 'PlayerRootFocus');
  late PlaybackProfile _profile = widget.initialProfile;
  SubtitleStyle _subtitleStyle = const SubtitleStyle();
  StreamSubscription<PlayerSnapshot>? _sub;
  Timer? _hideTimer;
  Timer? _progressTimer;
  late PlayerSnapshot _state = widget.backend.current;
  bool _controlsVisible = true;
  bool _tracksAutoApplied = false;
  bool _exiting = false;
  String? _toast;
  Timer? _toastTimer;

  @override
  void initState() {
    super.initState();
    _sub = widget.backend.snapshots.listen((snap) {
      if (!mounted) return;
      setState(() => _state = snap);
      if (!_tracksAutoApplied && snap.audioTracks.any((t) => !t.isSpecial)) {
        _tracksAutoApplied = true;
        unawaited(_applyPreferredTracks(snap));
      }
    });
    unawaited(_startPlayback());
    _progressTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _persistProgress(),
    );
    _scheduleHide();
  }

  Future<void> _startPlayback() async {
    await widget.platform?.setKeepScreenOn(true);
    await widget.platform?.startForegroundService(
      title: widget.source.title,
      subtitle: profileSubtitle(),
    );
    await widget.backend.applyProfile(_profile);
    await widget.backend.applySubtitleStyle(_subtitleStyle);
    await widget.backend.open(widget.source, autoPlay: true);
  }

  String profileSubtitle() =>
      _profile == PlaybackProfile.potato ? 'Режим тапка' : _profile.label;

  Future<void> _applyPreferredTracks(PlayerSnapshot snap) async {
    TrackPreference? pref;
    final scope = widget.source.scopeKey;
    if (scope != null && scope.isNotEmpty && widget.core != null) {
      try {
        pref = widget.core!.getTrackPref(scope);
      } catch (_) {}
    }
    final audio = widget.trackSelector.pickAudio(
      snap.audioTracks,
      seriesPref: pref,
    );
    if (audio != null && audio.id != snap.selectedAudioId) {
      await widget.backend.selectAudioTrack(audio.id);
    }
    final sub = widget.trackSelector.pickSubtitle(
      snap.subtitleTracks,
      seriesPref: pref,
    );
    if (sub != null && sub.id != snap.selectedSubtitleId) {
      await widget.backend.selectSubtitleTrack(sub.id);
    }
  }

  void _persistProgress() {
    final core = widget.core;
    if (core == null || widget.source.mediaId.isEmpty) return;
    final posMs = _state.position.inMilliseconds;
    final durMs = _state.duration.inMilliseconds;
    if (posMs <= 0) return;
    try {
      core.saveProgress(
        source: widget.source.sourceId,
        id: widget.source.mediaId,
        positionMs: durMs > 0 ? posMs.clamp(0, durMs) : posMs,
        durationMs: durMs > 0 ? durMs : null,
      );
    } catch (_) {}
  }

  void _persistTrackChoice({String? audioId, String? subtitleId}) {
    final core = widget.core;
    final scope = widget.source.scopeKey;
    if (core == null || scope == null || scope.isEmpty) return;
    final currentAudio = audioId != null
        ? _state.audioTracks.where((t) => t.id == audioId).firstOrNull
        : _state.audioTracks
              .where((t) => t.id == _state.selectedAudioId)
              .firstOrNull;
    final currentSub = subtitleId != null
        ? _state.subtitleTracks.where((t) => t.id == subtitleId).firstOrNull
        : _state.subtitleTracks
              .where((t) => t.id == _state.selectedSubtitleId)
              .firstOrNull;
    try {
      core.saveTrackPref(
        TrackPreference(
          scopeKey: scope,
          audioLang: currentAudio?.language,
          audioStudio: currentAudio?.title,
          subtitleLang: currentSub?.isSpecial == true
              ? null
              : currentSub?.language,
          subtitleOff: currentSub?.id == 'no',
        ),
      );
    } catch (_) {}
  }

  void _showToast(String message) {
    _toastTimer?.cancel();
    setState(() => _toast = message);
    _toastTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _state.playing) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _revealControls() {
    if (!_controlsVisible) {
      setState(() => _controlsVisible = true);
    }
    _scheduleHide();
  }

  Future<void> _seekBy(Duration delta) async {
    final target = _state.position + delta;
    final max = _state.duration > Duration.zero
        ? _state.duration
        : target + const Duration(seconds: 1);
    final clamped = target < Duration.zero
        ? Duration.zero
        : (target > max ? max : target);
    await widget.backend.seek(clamped);
    _showToast(
      '${delta.isNegative ? '−' : '+'}${delta.inSeconds.abs()} с → ${_fmt(clamped)}',
    );
    _revealControls();
  }

  Future<void> _cycleProfile() async {
    final next = _profile.next;
    setState(() => _profile = next);
    widget.onProfileChanged?.call(next);
    await widget.backend.applyProfile(next);
    _showToast('Профиль: ${next.label}');
    _revealControls();
  }

  Future<void> _cycleAudio() async {
    final tracks = _state.audioTracks.where((t) => !t.isSpecial).toList();
    if (tracks.isEmpty) {
      _showToast('Доступна одна аудиодорожка');
      return;
    }
    final idx = tracks.indexWhere((t) => t.id == _state.selectedAudioId);
    final next = tracks[(idx + 1) % tracks.length];
    await widget.backend.selectAudioTrack(next.id);
    _persistTrackChoice(audioId: next.id);
    _showToast('Аудио: ${next.displayLabel}');
  }

  Future<void> _cycleSubtitle() async {
    final options = [
      const SubtitleTrackInfo(id: 'no'),
      ..._state.subtitleTracks.where((t) => !t.isSpecial),
    ];
    final idx = options.indexWhere((t) => t.id == _state.selectedSubtitleId);
    final next = options[(idx + 1) % options.length];
    await widget.backend.selectSubtitleTrack(next.id);
    _persistTrackChoice(subtitleId: next.id);
    _showToast('Субтитры: ${next.displayLabel}');
  }

  Future<void> _changeRate(double delta) async {
    final next = (_state.rate + delta).clamp(0.25, 3.0);
    await widget.backend.setRate(next);
    _showToast('Скорость: ${next.toStringAsFixed(2)}×');
  }

  Future<void> _changeVolume(double delta) async {
    final next = (_state.volume + delta).clamp(0.0, 100.0);
    await widget.backend.setVolume(next);
    _showToast('Громкость: ${next.round()}%');
  }

  Future<void> _openSubtitleStyleDialog() async {
    var draft = _subtitleStyle;
    final saved = await showDialog<SubtitleStyle>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: const Color(0xFF141E26),
          title: const Text(
            'Стиль субтитров',
            style: TextStyle(color: Colors.white),
          ),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Размер шрифта: ${draft.fontSize.round()}',
                  style: const TextStyle(color: Colors.white70),
                ),
                Slider(
                  value: draft.fontSize,
                  min: 20,
                  max: 72,
                  onChanged: (v) =>
                      setLocal(() => draft = draft.copyWith(fontSize: v)),
                ),
                Text(
                  'Обводка: ${draft.borderSize.toStringAsFixed(1)}',
                  style: const TextStyle(color: Colors.white70),
                ),
                Slider(
                  value: draft.borderSize,
                  min: 0,
                  max: 6,
                  onChanged: (v) =>
                      setLocal(() => draft = draft.copyWith(borderSize: v)),
                ),
                Text(
                  'Задержка: ${draft.delayMs} мс',
                  style: const TextStyle(color: Colors.white70),
                ),
                Slider(
                  value: draft.delayMs.toDouble(),
                  min: -5000,
                  max: 5000,
                  divisions: 100,
                  onChanged: (v) => setLocal(
                    () => draft = draft.copyWith(delayMs: v.round()),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(draft),
              child: const Text('Применить'),
            ),
          ],
        ),
      ),
    );
    if (saved != null) {
      _subtitleStyle = saved;
      await widget.backend.applySubtitleStyle(saved);
      _showToast('Субтитры обновлены');
    }
  }

  Future<void> _exitPlayer() async {
    if (_exiting) return;
    _exiting = true;
    _hideTimer?.cancel();
    _progressTimer?.cancel();
    _persistProgress();
    await widget.backend.stop();
    if (widget.source.sessionId != null && widget.core != null) {
      try {
        widget.core!.stopSession(sessionId: widget.source.sessionId);
      } catch (_) {}
    }
    await widget.platform?.stopForegroundService();
    await widget.platform?.setKeepScreenOn(false);
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.keyK ||
        key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.select) {
      unawaited(widget.backend.playOrPause());
      _revealControls();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.keyJ ||
        key == LogicalKeyboardKey.mediaRewind) {
      unawaited(_seekBy(const Duration(seconds: -10)));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.keyL ||
        key == LogicalKeyboardKey.mediaFastForward) {
      unawaited(_seekBy(const Duration(seconds: 10)));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      unawaited(_changeVolume(5));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      unawaited(_changeVolume(-5));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM) {
      unawaited(widget.backend.setMuted(!_state.muted));
      _showToast(_state.muted ? 'Звук включён' : 'Без звука');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.bracketLeft) {
      unawaited(_changeRate(-0.25));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.bracketRight) {
      unawaited(_changeRate(0.25));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyA) {
      unawaited(_cycleAudio());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyS) {
      unawaited(_cycleSubtitle());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyP) {
      unawaited(_cycleProfile());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
      unawaited(_exitPlayer());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _progressTimer?.cancel();
    _toastTimer?.cancel();
    _sub?.cancel();
    _focusNode.dispose();
    if (!_exiting) {
      _persistProgress();
      unawaited(widget.backend.stop());
      unawaited(widget.platform?.stopForegroundService());
      unawaited(widget.platform?.setKeepScreenOn(false));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pad = widget.tv ? 36.0 : 14.0;
    final insets = MediaQuery.paddingOf(context);
    final durMs = _state.duration.inMilliseconds;
    final posMs = _state.position.inMilliseconds.clamp(
      0,
      durMs > 0 ? durMs : 0,
    );
    final skipChapter = activeSkippableChapter(
      _state.chapters,
      _state.position,
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_exitPlayer());
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _focusNode,
          autofocus: true,
          onKeyEvent: _handleKey,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _revealControls,
            onVerticalDragUpdate: (details) {
              if (widget.tv) return;
              final width = MediaQuery.sizeOf(context).width;
              final delta = -details.delta.dy / 3.0;
              if (details.localPosition.dx >= width / 2) {
                unawaited(_changeVolume(delta));
              }
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                widget.backend.buildVideoView(),
                if (skipChapter != null)
                  Positioned(
                    right: pad,
                    bottom: _controlsVisible ? 128 : 36,
                    child: FilledButton.icon(
                      onPressed: () {
                        unawaited(widget.backend.seek(skipChapter.end));
                        _showToast('Глава пропущена');
                      },
                      icon: const Icon(Icons.skip_next_rounded),
                      label: Text(
                        classifyChapter(skipChapter) == ChapterSkipKind.credits
                            ? 'Пропустить титры'
                            : 'Пропустить заставку',
                      ),
                    ),
                  ),
                if (_state.buffering)
                  const Center(
                    child: CircularProgressIndicator(color: kAccent),
                  ),
                if (_state.error != null)
                  Center(
                    child: Container(
                      margin: const EdgeInsets.all(24),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xE6141E26),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.redAccent),
                      ),
                      child: Text(
                        _state.error!,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                if (_toast != null)
                  Positioned(
                    top: widget.tv ? 96 : 64,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xD91C1D23),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _toast!,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (_controlsVisible)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: Container(
                      color: const Color(0xC20E0F13),
                      padding: EdgeInsets.fromLTRB(
                        pad + insets.left,
                        pad + insets.top,
                        pad + insets.right,
                        12,
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: 'Назад (Esc)',
                            onPressed: _exitPlayer,
                            icon: const Icon(
                              Icons.arrow_back_rounded,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              widget.source.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: widget.tv ? 22 : 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Сменить профиль · ${_profile.label}',
                            onPressed: _cycleProfile,
                            icon: Icon(
                              _profile == PlaybackProfile.potato
                                  ? Icons.bolt_rounded
                                  : Icons.tune_rounded,
                              color: _profile == PlaybackProfile.potato
                                  ? kAccent
                                  : Colors.white70,
                            ),
                          ),
                          if (Platform.isAndroid)
                            IconButton(
                              tooltip: 'Внешний плеер',
                              onPressed: () =>
                                  widget.platform?.openExternalPlayer(
                                    url: widget.source.uri,
                                    mime: widget.source.mime,
                                    title: widget.source.title,
                                  ),
                              icon: const Icon(
                                Icons.open_in_new_rounded,
                                color: Colors.white70,
                              ),
                            ),
                          if (Platform.isAndroid)
                            IconButton(
                              tooltip: 'Картинка в картинке',
                              onPressed: () => widget.platform?.enterPip(),
                              icon: const Icon(
                                Icons.picture_in_picture_alt_rounded,
                                color: Colors.white70,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (_controlsVisible)
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: Container(
                      color: const Color(0xCC0E0F13),
                      padding: EdgeInsets.fromLTRB(
                        pad + insets.left,
                        10,
                        pad + insets.right,
                        pad + insets.bottom,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Slider(
                            value: posMs.toDouble(),
                            min: 0,
                            max: durMs > 0 ? durMs.toDouble() : 1,
                            activeColor: kAccent,
                            inactiveColor: Colors.white24,
                            onChanged: durMs > 0
                                ? (v) => unawaited(
                                    widget.backend.seek(
                                      Duration(milliseconds: v.round()),
                                    ),
                                  )
                                : null,
                          ),
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Назад 10 с',
                                    onPressed: () =>
                                        _seekBy(const Duration(seconds: -10)),
                                    icon: const Icon(
                                      Icons.replay_10_rounded,
                                      color: Colors.white,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Пауза / Воспроизведение',
                                    onPressed: () =>
                                        widget.backend.playOrPause(),
                                    iconSize: 32,
                                    icon: Icon(
                                      _state.playing
                                          ? Icons.pause_circle_filled_rounded
                                          : Icons.play_circle_fill_rounded,
                                      color: kAccent,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Вперёд 10 с',
                                    onPressed: () =>
                                        _seekBy(const Duration(seconds: 10)),
                                    icon: const Icon(
                                      Icons.forward_10_rounded,
                                      color: Colors.white,
                                    ),
                                  ),
                                  Text(
                                    '${_fmt(_state.position)} / ${_fmt(_state.duration)}',
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Звук (M)',
                                    onPressed: () =>
                                        widget.backend.setMuted(!_state.muted),
                                    icon: Icon(
                                      _state.muted
                                          ? Icons.volume_off_rounded
                                          : Icons.volume_up_rounded,
                                      color: Colors.white70,
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () => _changeRate(
                                      _state.rate >= 2.0 ? -1.0 : 0.25,
                                    ),
                                    child: Text(
                                      '${_state.rate.toStringAsFixed(2)}×',
                                      style: const TextStyle(
                                        color: Colors.white70,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Аудиодорожка (A)',
                                    onPressed: _cycleAudio,
                                    icon: const Icon(
                                      Icons.audiotrack_rounded,
                                      color: Colors.white70,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Субтитры (S)',
                                    onPressed: _cycleSubtitle,
                                    icon: const Icon(
                                      Icons.subtitles_rounded,
                                      color: Colors.white70,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Стиль субтитров',
                                    onPressed: _openSubtitleStyleDialog,
                                    icon: const Icon(
                                      Icons.text_fields_rounded,
                                      color: Colors.white70,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _fmt(Duration d) {
    final total = d.inSeconds;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }
}
