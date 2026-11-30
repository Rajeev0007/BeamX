import 'dart:convert';

import 'package:crypto/crypto.dart';

/// The 9-digit "Internet ID" people type to reach a device.
abstract final class InternetId {
  /// The ID for a permanent device ID. Must match the server's formula
  /// (server/beamx-signal.mjs, shortIdFor).
  static String of(String deviceId) {
    final bytes = sha256.convert(utf8.encode(deviceId)).bytes;
    var v = BigInt.zero;
    for (var i = 0; i < 8; i++) {
      v = (v << 8) | BigInt.from(bytes[i]);
    }
    return (v % BigInt.from(1000000000)).toString().padLeft(9, '0');
  }

  /// "123456789" → "123 456 789".
  static String format(String internetId) => internetId.length == 9
      ? '${internetId.substring(0, 3)} ${internetId.substring(3, 6)} '
            '${internetId.substring(6)}'
      : internetId;

  /// True for exactly nine digits.
  static bool isValid(String s) => RegExp(r'^\d{9}$').hasMatch(s);
}
