import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Readiness snapshot for an Android wall-tablet kiosk.
class AndroidKioskSetupStatus {
  final bool isDefaultHome;
  final bool screenSaverOff;
  final bool lockScreenOff;
  final bool batteryUnrestricted;
  final bool canDrawOverlays;
  final bool canInstallApps;
  final bool micAndNotifications;

  const AndroidKioskSetupStatus({
    this.isDefaultHome = false,
    this.screenSaverOff = false,
    this.lockScreenOff = false,
    this.batteryUnrestricted = false,
    this.canDrawOverlays = false,
    this.canInstallApps = false,
    this.micAndNotifications = false,
  });

  factory AndroidKioskSetupStatus.fromMap(Map<Object?, Object?> map) {
    bool flag(String k) => map[k] == true;
    return AndroidKioskSetupStatus(
      isDefaultHome: flag('isDefaultHome'),
      screenSaverOff: flag('screenSaverOff'),
      lockScreenOff: flag('lockScreenOff'),
      batteryUnrestricted: flag('batteryUnrestricted'),
      canDrawOverlays: flag('canDrawOverlays'),
      canInstallApps: flag('canInstallApps'),
      micAndNotifications: flag('micAndNotifications'),
    );
  }

  int get completedCount => [
        isDefaultHome,
        screenSaverOff,
        lockScreenOff,
        batteryUnrestricted,
        canDrawOverlays,
        canInstallApps,
        micAndNotifications,
      ].where((v) => v).length;

  static const int totalCount = 7;

  bool get allReady => completedCount == totalCount;
}

/// Platform bridge to `KioskSetupChannel` (`io.yahk.app/kiosk_setup`).
class AndroidKioskSetup {
  static const _channel = MethodChannel('io.yahk.app/kiosk_setup');

  /// True on Android, where kiosk settings & runtime permissions apply.
  bool get supported => Platform.isAndroid;

  Future<AndroidKioskSetupStatus?> getStatus() async {
    if (!supported) return null;
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>('getStatus');
      if (raw == null) return null;
      return AndroidKioskSetupStatus.fromMap(raw);
    } catch (_) {
      return null;
    }
  }

  Future<void> openSetting(String key) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod('openSetting', {'key': key});
    } catch (_) {}
  }
}

final androidKioskSetupProvider = Provider<AndroidKioskSetup>((ref) {
  return AndroidKioskSetup();
});
