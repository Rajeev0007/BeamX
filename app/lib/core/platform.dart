import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;

/// Which kind of device BeamX runs on.
abstract final class AppPlatform {
  /// Windows, macOS or Linux.
  static bool get isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  /// Android, iPhone or iPad.
  static bool get isMobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// The platform name sent to other devices: windows, macos, linux,
  /// android or ios.
  static String get name =>
      kIsWeb ? 'web' : Platform.operatingSystem.toLowerCase();
}
