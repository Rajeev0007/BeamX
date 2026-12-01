import 'dart:io' show Platform;

import 'package:flutter_background/flutter_background.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../l10n/strings.dart';
import 'prompts.dart';

/// Captures this device's screen as a WebRTC media stream.
class ScreenCapture {
  ScreenCapture._();

  /// iOS needs a ReplayKit broadcast extension, which is not built yet.
  static bool get supported => !Platform.isIOS;

  static String get unsupportedReason => msg(
    'Sharing an iPhone or iPad screen is not available yet. '
    'You can still view other screens from this device.',
  );

  /// Whether this platform can send its system sound while sharing.
  /// Windows uses WASAPI loopback, Linux uses PulseAudio/PipeWire monitors.
  static bool get audioSupported => Platform.isWindows || Platform.isLinux;

  /// Asks the user for permission (where the OS requires it) and starts
  /// capturing a screen at up to [fps] frames per second.
  ///
  /// `screenId` is the capture source of the chosen monitor when the
  /// computer has several, so remote control can aim at that monitor; null
  /// with a single screen.
  static Future<({MediaStream stream, String? screenId})> start({
    required int fps,
    bool audio = false,
    Prompts prompts = Prompts.dialogs,
  }) async {
    if (!supported) throw UnsupportedError(unsupportedReason);

    if (Platform.isAndroid) {
      // Android 14+ requires: user consent first, then a foreground
      // service of type mediaProjection, then the capture itself.
      final granted = await Helper.requestCapturePermission();
      if (!granted) throw CaptureDenied();
      final ok = await FlutterBackground.initialize(
        androidConfig: FlutterBackgroundAndroidConfig(
          notificationTitle: tr('BeamX is sharing your screen'),
          notificationText: tr('Open BeamX to stop sharing.'),
          notificationImportance: AndroidNotificationImportance.normal,
          notificationIcon: AndroidResource(
            name: 'ic_launcher',
            defType: 'mipmap',
          ),
          // The foreground service doesn't need it. Asking showed an extra
          // system prompt, and if it was declined the service never
          // started, Android refused the capture and the session ended.
          shouldRequestBatteryOptimizationsOff: false,
        ),
      );
      final running = ok && await FlutterBackground.enableBackgroundExecution();
      if (!running) {
        throw StateError(
          msg(
            'Android didn\'t let BeamX start its screen-sharing service. '
            'Allow notifications for BeamX in Settings → Apps → BeamX, then '
            'try again.',
          ),
        );
      }
      final stream = await navigator.mediaDevices.getDisplayMedia(
        <String, dynamic>{'video': true, 'audio': false},
      );
      return (stream: stream, screenId: null);
    }

    // Desktop: share the only screen, or ask which one if there are several.
    if (Platform.isMacOS) {
      final granted = await Helper.requestCapturePermission();
      if (!granted) throw CaptureDenied();
    }
    final sources = await desktopCapturer.getSources(
      types: [SourceType.Screen],
    );
    if (sources.isEmpty) {
      throw StateError(msg('No screen found to share'));
    }
    final source = sources.length == 1
        ? sources.first
        : await prompts.chooseScreen(sources);
    if (source == null) throw CaptureDenied();
    final stream = await navigator.mediaDevices.getDisplayMedia(
      <String, dynamic>{
        'video': {
          'deviceId': {'exact': source.id},
          'mandatory': {'frameRate': fps.toDouble()},
        },
        'audio': audio && audioSupported,
      },
    );
    return (stream: stream, screenId: sources.length > 1 ? source.id : null);
  }

  /// Stops the Android foreground service after sharing ends.
  static Future<void> stopService() async {
    if (Platform.isAndroid && FlutterBackground.isBackgroundExecutionEnabled) {
      await FlutterBackground.disableBackgroundExecution();
    }
  }
}

class CaptureDenied implements Exception {
  @override
  String toString() => msg('Screen sharing permission was not given');
}
