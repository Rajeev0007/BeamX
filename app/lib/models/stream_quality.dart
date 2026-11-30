import 'package:flutter/foundation.dart';

import 'settings.dart';

/// The quality the viewer asks for. The sharing device applies it.
@immutable
class StreamQuality {
  const StreamQuality({
    required this.resolution,
    required this.fps,
    required this.autoBitrate,
    required this.mbps,
    required this.codec,
    required this.audio,
  });

  factory StreamQuality.fromSettings(BeamSettings s) => StreamQuality(
        resolution: s.resolution,
        fps: s.fps,
        autoBitrate: s.autoBitrate,
        mbps: s.bitrateMbps,
        codec: s.codec,
        audio: s.audioEnabled && s.audioOutput != AudioOutput.sender,
      );

  /// Parses untrusted input, clamping every value to a safe range.
  factory StreamQuality.fromJson(Object? j, StreamQuality fallback) {
    if (j is! Map) return fallback;
    int asInt(Object? v, int d, int lo, int hi) =>
        v is num ? v.round().clamp(lo, hi).toInt() : d;
    final codec =
        VideoCodec.values.where((c) => c.name == j['codec']).firstOrNull;
    return StreamQuality(
      resolution: asInt(j['resolution'], fallback.resolution, 360, 2160),
      fps: asInt(j['fps'], fallback.fps, 10, 120),
      autoBitrate: j['autoBitrate'] is bool
          ? j['autoBitrate'] as bool
          : fallback.autoBitrate,
      mbps: j['mbps'] is num
          ? (j['mbps'] as num).toDouble().clamp(1, 80).toDouble()
          : fallback.mbps,
      codec: codec ?? fallback.codec,
      audio: j['audio'] is bool ? j['audio'] as bool : fallback.audio,
    );
  }

  /// Target short side of the picture in pixels, e.g. 1080.
  final int resolution;
  final int fps;
  final bool autoBitrate;
  final double mbps;
  final VideoCodec codec;

  /// Whether the viewer wants the shared device's sound.
  final bool audio;

  /// The bitrate ceiling in bits per second.
  double get maxBitrate => autoBitrate ? autoMaxBitrate : mbps * 1e6;

  /// Bitrate ceiling for automatic mode: about 0.13 bits per pixel per
  /// frame, e.g. 1080p30 ≈ 8 Mbps, 1080p60 ≈ 14 Mbps, 4K30 ≈ 30 Mbps.
  double get autoMaxBitrate {
    final h = resolution.toDouble();
    final pixels = h * h * 16 / 9;
    final fpsFactor = fps <= 30 ? fps : 30 + (fps - 30) * 0.6;
    return (pixels * fpsFactor * 0.13).clamp(2e6, 60e6);
  }

  Map<String, Object> toJson() => {
        'resolution': resolution,
        'fps': fps,
        'autoBitrate': autoBitrate,
        'mbps': mbps,
        'codec': codec.name,
        'audio': audio,
      };

  @override
  bool operator ==(Object other) =>
      other is StreamQuality &&
      other.resolution == resolution &&
      other.fps == fps &&
      other.autoBitrate == autoBitrate &&
      other.mbps == mbps &&
      other.codec == codec &&
      other.audio == audio;

  @override
  int get hashCode =>
      Object.hash(resolution, fps, autoBitrate, mbps, codec, audio);
}

/// Live numbers measured from WebRTC, shown in the stats overlay.
@immutable
class StreamStats {
  const StreamStats({
    this.fps,
    this.width,
    this.height,
    this.kbps,
    this.rttMs,
    this.codec,
  });

  final double? fps;
  final int? width;
  final int? height;
  final double? kbps;
  final double? rttMs;
  final String? codec;
}
