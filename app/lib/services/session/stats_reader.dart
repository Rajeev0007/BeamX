import '../../models/stream_quality.dart';

/// One WebRTC stats report, reduced to what [StatsReader] reads.
class StatsEntry {
  const StatsEntry(this.id, this.type, this.values);
  final String id;
  final String type;
  final Map<dynamic, dynamic> values;
}

/// Turns WebRTC stats reports into the numbers in the stats overlay.
///
/// The bitrate needs two readings, so keep one reader per session and call
/// [read] about once a second.
class StatsReader {
  StatsReader({required this.outbound});

  /// True on the sharing device (sent video), false on the viewer.
  final bool outbound;

  int? _lastBytes;
  DateTime? _lastTime;

  StreamStats read(Iterable<StatsEntry> reports, {DateTime? now}) {
    final rtpType = outbound ? 'outbound-rtp' : 'inbound-rtp';
    double? fps, rtt;
    int? w, h, bytes;
    String? codecId;
    final codecs = <String, String>{};
    for (final r in reports) {
      final v = r.values;
      if (r.type == 'codec') {
        codecs[r.id] = '${v['mimeType'] ?? ''}'.replaceFirst('video/', '');
      } else if (r.type == rtpType &&
          (v['kind'] == 'video' || v['mediaType'] == 'video')) {
        fps = _num(v['framesPerSecond'])?.toDouble();
        w = _num(v['frameWidth'])?.toInt();
        h = _num(v['frameHeight'])?.toInt();
        bytes = _num(outbound ? v['bytesSent'] : v['bytesReceived'])?.toInt();
        codecId = v['codecId']?.toString();
      } else if (r.type == 'candidate-pair' &&
          (v['nominated'] == true || v['nominated'] == 'true') &&
          v['state'] == 'succeeded') {
        final s = _num(v['currentRoundTripTime']);
        if (s != null) rtt = s * 1000;
      }
    }

    // Report timestamps use different units on different platforms
    // (ms, µs, ns), which made the bitrate read up to 1000× too low, so
    // measure the interval with the system clock instead.
    final time = now ?? DateTime.now();
    double? kbps;
    final lastBytes = _lastBytes, lastTime = _lastTime;
    if (bytes != null && lastBytes != null && lastTime != null) {
      final dtMs = time.difference(lastTime).inMicroseconds / 1000;
      if (dtMs > 0 && bytes >= lastBytes) {
        kbps = (bytes - lastBytes) * 8 / dtMs;
      }
    }
    _lastBytes = bytes;
    _lastTime = bytes == null ? null : time;

    return StreamStats(
      fps: fps,
      width: w,
      height: h,
      kbps: kbps,
      rttMs: rtt,
      codec: codecId == null ? null : codecs[codecId],
    );
  }

  static num? _num(Object? v) => v is num ? v : num.tryParse('$v');
}
