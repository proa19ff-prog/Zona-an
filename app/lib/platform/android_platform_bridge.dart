import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// Platform channel bridge for Android ForegroundService (P2P keep-alive +
/// Stop notification button), WakeLock/WifiLock, PiP, and external player
/// Intent launcher.
class AndroidPlatformBridge {
  AndroidPlatformBridge({VoidCallback? onStopRequested}) {
    if (Platform.isAndroid) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onStopRequested') {
          onStopRequested?.call();
        }
      });
    }
  }

  static const _channel = MethodChannel('org.zonan.zonan/platform');

  Future<void> startForegroundService({
    required String title,
    String subtitle = 'Активен локальный поток',
  }) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('startService', {
      'title': title,
      'subtitle': subtitle,
    });
  }

  Future<void> stopForegroundService() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('stopService');
  }

  /// Launches an external video player via Android `ACTION_VIEW` Intent.
  Future<bool> openExternalPlayer({
    required String url,
    required String mime,
    String? title,
  }) async {
    if (!Platform.isAndroid) return false;
    final ok = await _channel.invokeMethod<bool>('openExternalPlayer', {
      'url': url,
      'mime': mime,
      'title': title ?? '',
    });
    return ok ?? false;
  }

  Future<bool> enterPip() async {
    if (!Platform.isAndroid) return false;
    final ok = await _channel.invokeMethod<bool>('enterPip');
    return ok ?? false;
  }

  Future<void> setKeepScreenOn(bool enabled) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('setKeepScreenOn', {'enabled': enabled});
  }

  Future<String?> getDataDir() async {
    if (!Platform.isAndroid) return null;
    return _channel.invokeMethod<String>('getDataDir');
  }

  void dispose() {
    if (Platform.isAndroid) {
      _channel.setMethodCallHandler(null);
    }
  }
}
