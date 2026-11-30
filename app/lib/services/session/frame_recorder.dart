import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../core/diag_log.dart';
import '../../l10n/strings.dart';

/// Records a video track to MP4 on Windows and Linux, where the WebRTC
/// library has no recorder: frames are captured about 10 times a second
/// and encoded by FFmpeg, which must be installed. No sound.
class FrameRecorder {
  FrameRecorder._(this._process, this._track);

  static const _fps = 10;

  final Process _process;
  final MediaStreamTrack _track;
  final _errors = StringBuffer();
  bool _running = true;
  late final Future<void> _loop;

  /// Whether FFmpeg can be started.
  static Future<bool> available() async {
    try {
      final r = await Process.run('ffmpeg', ['-hide_banner', '-version']);
      return r.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// Starts recording [track] into the MP4 file at [path].
  static Future<FrameRecorder> start(
    MediaStreamTrack track,
    String path,
  ) async {
    if (!await available()) {
      throw StateError(
        tr(
          'Recording on this computer needs FFmpeg. Install it and try again.',
        ),
      );
    }
    // H.264 when this FFmpeg has it (some Linux builds leave it out),
    // otherwise MPEG-4, which every player opens.
    final encoders = await Process.run('ffmpeg', ['-hide_banner', '-encoders']);
    final codec = '${encoders.stdout}'.contains('libx264')
        ? ['-c:v', 'libx264', '-preset', 'veryfast', '-pix_fmt', 'yuv420p']
        : ['-c:v', 'mpeg4', '-q:v', '3'];
    final process = await Process.start('ffmpeg', [
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      // Frames arrive unevenly: time them by the clock, then write a steady
      // frame rate.
      '-use_wallclock_as_timestamps',
      '1',
      '-f',
      'image2pipe',
      '-i',
      '-',
      '-r',
      '$_fps',
      // Encoders need even sizes.
      '-vf',
      'scale=trunc(iw/2)*2:trunc(ih/2)*2',
      ...codec,
      path,
    ]);
    final r = FrameRecorder._(process, track);
    process.stdout.drain<void>();
    process.stderr.transform(utf8.decoder).listen((e) => r._errors.write(e));
    r._loop = r._capture();
    return r;
  }

  Future<void> _capture() async {
    const interval = Duration(milliseconds: 1000 ~/ _fps);
    while (_running) {
      final started = DateTime.now();
      try {
        final frame = await _track.captureFrame();
        if (!_running) break;
        _process.stdin.add(frame.asUint8List());
      } catch (e) {
        DiagLog.add('recording frame skipped: $e');
      }
      final left = interval - DateTime.now().difference(started);
      if (left > Duration.zero) await Future<void>.delayed(left);
    }
  }

  /// Stops and finishes the file. Throws if FFmpeg failed.
  Future<void> stop() async {
    _running = false;
    await _loop;
    try {
      await _process.stdin.close();
    } catch (_) {}
    final code = await _process.exitCode.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        _process.kill();
        return -1;
      },
    );
    if (code != 0) {
      final detail = _errors.toString().trim();
      DiagLog.add('ffmpeg exited with $code: $detail');
      throw StateError(tr('Saving the recording failed.'));
    }
  }
}
