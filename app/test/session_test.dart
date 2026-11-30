import 'package:beamx/models/settings.dart';
import 'package:beamx/services/session/encoding.dart';
import 'package:beamx/services/session/stats_reader.dart';
import 'package:flutter_test/flutter_test.dart';

const _sdp =
    'v=0\r\n'
    'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
    'a=rtpmap:111 opus/48000/2\r\n'
    'a=fmtp:111 minptime=10\r\n'
    'm=video 9 UDP/TLS/RTP/SAVPF 96 98\r\n'
    'a=rtpmap:96 VP8/90000\r\n'
    'a=rtpmap:98 H264/90000\r\n'
    'a=fmtp:98 profile-level-id=42e01f\r\n';

void main() {
  group('withStartBitrate', () {
    final out = withStartBitrate(_sdp, startKbps: 5000).split('\r\n');

    test('adds the hint to existing video fmtp lines', () {
      expect(
        out,
        contains(
          'a=fmtp:98 profile-level-id=42e01f;'
          'x-google-start-bitrate=5000;x-google-min-bitrate=300',
        ),
      );
    });

    test('adds an fmtp line for video codecs without one', () {
      final i = out.indexOf('a=rtpmap:96 VP8/90000');
      expect(
        out[i + 1],
        'a=fmtp:96 x-google-start-bitrate=5000;x-google-min-bitrate=300',
      );
    });

    test('leaves audio alone', () {
      expect(out, contains('a=fmtp:111 minptime=10'));
    });

    test('is applied only once', () {
      final twice = withStartBitrate(out.join('\r\n'), startKbps: 5000);
      expect('x-google-start-bitrate'.allMatches(twice).length, 2);
    });
  });

  test('codec MIME types', () {
    expect(codecMimeType(VideoCodec.h264), 'video/h264');
    expect(codecMimeType(VideoCodec.h265), 'video/h265');
    expect(codecMimeType(VideoCodec.av1), 'video/av1');
  });

  group('StatsReader', () {
    List<StatsEntry> reports(int bytes) => [
      const StatsEntry('c1', 'codec', {'mimeType': 'video/H264'}),
      StatsEntry('r1', 'inbound-rtp', {
        'kind': 'video',
        'framesPerSecond': 59.9,
        'frameWidth': 1920,
        'frameHeight': '1080', // some platforms send strings
        'bytesReceived': bytes,
        'codecId': 'c1',
      }),
      const StatsEntry('p1', 'candidate-pair', {
        'nominated': 'true',
        'state': 'succeeded',
        'currentRoundTripTime': 0.012,
      }),
    ];

    test('reads size, frame rate, codec and ping', () {
      final st = StatsReader(outbound: false).read(reports(0));
      expect(st.width, 1920);
      expect(st.height, 1080);
      expect(st.fps, closeTo(59.9, 0.01));
      expect(st.codec, 'H264');
      expect(st.rttMs, closeTo(12, 0.01));
      expect(st.kbps, isNull); // needs two readings
    });

    test('measures the bitrate between two readings', () {
      final r = StatsReader(outbound: false);
      final t = DateTime(2026);
      r.read(reports(0), now: t);
      final st = r.read(
        reports(1000000),
        now: t.add(const Duration(seconds: 1)),
      );
      expect(st.kbps, closeTo(8000, 0.1)); // 1 MB in 1 s = 8 Mbps
    });

    test('ignores the other direction', () {
      final st = StatsReader(outbound: true).read(reports(0));
      expect(st.width, isNull);
    });
  });
}
