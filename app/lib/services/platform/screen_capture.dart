import 'dart:io' show Platform;

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_background/flutter_background.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../core/diag_log.dart';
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
      // Starting the service only asks Android to start it; capturing
      // before it's really running fails with "Media projections require
      // a foreground service of type mediaProjection".
      await _waitForService();
      try {
        return (stream: await _androidCapture(), screenId: null);
      } catch (e) {
        if (!'$e'.contains('FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION')) rethrow;
        DiagLog.add('capture refused before the service was ready, retrying');
        await Future<void>.delayed(const Duration(seconds: 1));
        return (stream: await _androidCapture(), screenId: null);
      }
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

  static Future<MediaStream> _androidCapture() => navigator.mediaDevices
      .getDisplayMedia(<String, dynamic>{'video': true, 'audio': false});

  static const _native = MethodChannel('beamx/input');

  /// Waits up to 5 seconds for the screen-sharing service to be running.
  static Future<void> _waitForService() async {
    final started = DateTime.now();
    while (DateTime.now().difference(started) < const Duration(seconds: 5)) {
      try {
        if (await _native.invokeMethod<bool>('captureServiceRunning') == true) {
          final ms = DateTime.now().difference(started).inMilliseconds;
          DiagLog.add('step: sharing service running after $ms ms');
          return;
        }
      } catch (_) {
        return; // older build without the check: carry on as before
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    DiagLog.add('sharing service not reported running after 5 s');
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
