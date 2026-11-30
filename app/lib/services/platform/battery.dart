import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A battery reading, shown on the other device while connected.
@immutable
class BatteryLevel {
  const BatteryLevel(this.percent, {required this.charging});

  /// 0 to 100.
  final int percent;
  final bool charging;

  /// Parses an untrusted message from the other device.
  static BatteryLevel? fromJson(Object? level, Object? charging) {
    if (level is! int || level < 0 || level > 100 || charging is! bool) {
      return null;
    }
    return BatteryLevel(level, charging: charging);
  }

  @override
  bool operator ==(Object other) =>
      other is BatteryLevel &&
      other.percent == percent &&
      other.charging == charging;

  @override
  int get hashCode => Object.hash(percent, charging);
}

/// This device's battery, on Android phones and tablets.
abstract final class Battery {
  static const _ch = MethodChannel('beamx/input');

  /// Null where there's no battery to report (computers, iOS for now).
  static Future<BatteryLevel?> read() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      final m = await _ch.invokeMapMethod<String, Object?>('battery');
      return m == null
          ? null
          : BatteryLevel.fromJson(m['level'], m['charging']);
    } catch (_) {
      return null;
    }
  }
}
