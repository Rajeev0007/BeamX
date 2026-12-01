/// SDP and encoder helpers for the outgoing video. Pure functions, so they
/// are easy to test.
library;

import '../../models/settings.dart';

/// The WebRTC MIME type of [codec].
String codecMimeType(VideoCodec codec) => switch (codec) {
  VideoCodec.h264 => 'video/h264',
  VideoCodec.h265 => 'video/h265',
  VideoCodec.av1 => 'video/av1',
};

final _videoRtpmap = RegExp(r'^a=rtpmap:(\d+) (H264|VP8|VP9|AV1|H265)/');
final _anyRtpmap = RegExp(r'^a=rtpmap:(\d+) ');
final _fmtp = RegExp(r'^a=fmtp:(\d+) ');

/// Adds a start and minimum bitrate hint to every video codec in [sdp].
///
/// Only the start bitrate is set here; the ceiling stays adjustable at any
/// time through encodings[0].maxBitrate. A low floor lets congestion
/// control back off on weak Wi-Fi instead of building up delay.
String withStartBitrate(
  String sdp, {
  required int startKbps,
  int minKbps = 300,
}) {
  final lines = sdp.split('\r\n');
  final video = <String>{};
  var inVideo = false;
  for (final l in lines) {
    if (l.startsWith('m=')) inVideo = l.startsWith('m=video');
    final m = _videoRtpmap.firstMatch(l);
    if (inVideo && m != null) video.add(m.group(1)!);
  }
  final extra =
      'x-google-start-bitrate=$startKbps;x-google-min-bitrate=$minKbps';
  final out = <String>[];
  final hasFmtp = <String>{};
  var section = '';
  for (final l in lines) {
    if (l.startsWith('m=')) section = l;
    final m = _fmtp.firstMatch(l);
    if (m != null &&
        section.startsWith('m=video') &&
        video.contains(m.group(1))) {
      hasFmtp.add(m.group(1)!);
      // Already hinted (e.g. applied twice): keep the line as it is.
      out.add(l.contains('x-google-start-bitrate') ? l : '$l;$extra');
    } else {
      out.add(l);
    }
  }
  // Codecs without an fmtp line (e.g. VP8) get one after their rtpmap.
  final result = <String>[];
  section = '';
  for (final l in out) {
    result.add(l);
    if (l.startsWith('m=')) section = l;
    final m = _anyRtpmap.firstMatch(l);
    if (m != null &&
        section.startsWith('m=video') &&
        video.contains(m.group(1)) &&
        !hasFmtp.contains(m.group(1))) {
      result.add('a=fmtp:${m.group(1)} $extra');
    }
  }
  return result.join('\r\n');
}

/// How much to scale a [width]×[height] screen down for a [target]
/// resolution ("1080p" = short side 1080), so every encoder accepts it.
///
/// The short side is kept at or below [target], and the long side at or
/// below a 16:9 picture of that size (1920 for 1080p). Tall phones
/// (1080×2400) and ultrawide monitors (3440×1440) otherwise produce frames
/// that many hardware H.264 encoders refuse, so no video ever arrives.
/// Never scales up.
double encodeScale(int width, int height, int target) {
  if (width <= 0 || height <= 0 || target <= 0) return 1;
  final short = width < height ? width : height;
  final long = width < height ? height : width;
  final maxLong = (target * 16 / 9).roundToDouble();
  final byShort = short / target;
  final byLong = long / maxLong;
  final s = byShort > byLong ? byShort : byLong;
  return s < 1 ? 1 : (s > 16 ? 16 : s);
}
