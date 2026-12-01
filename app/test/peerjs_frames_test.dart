import 'dart:convert';

import 'package:beamx/services/internet/peerjs_relay.dart';
import 'package:flutter_test/flutter_test.dart';

/// An offer like a phone's: many short SDP lines, so lots of line breaks
/// that grow each time the text is JSON-encoded.
String _offer(int lines) {
  final sdp = StringBuffer('v=0\r\n');
  for (var i = 0; i < lines; i++) {
    sdp.write('a=rtcp-fb:${96 + i % 30} nack pli\r\n');
  }
  return jsonEncode({'t': 'offer', 'sdp': sdp.toString(), 'mac': 'f' * 64});
}

String _reassemble(List<String> frames) {
  final parts = <String>[];
  for (final f in frames) {
    final outer = jsonDecode(f) as Map;
    final inner =
        jsonDecode(outer['payload']['candidate']['candidate'] as String) as Map;
    expect(inner['beamx'], 1);
    if (inner['k'] == 'relay') return inner['d'] as String;
    expect(inner['i'], parts.length);
    parts.add(inner['d'] as String);
  }
  return parts.join();
}

void main() {
  test('every frame stays under the public server limit', () {
    for (final lines in [10, 200, 600, 1200]) {
      final data = _offer(lines);
      final frames = PeerJsRelay.frames('123456789', 'a' * 16, data);
      for (final f in frames) {
        expect(
          utf8.encode(f).length,
          lessThanOrEqualTo(PeerJsRelay.maxWireBytes),
          reason: '$lines lines',
        );
      }
      expect(frames.length, lessThanOrEqualTo(PeerJsRelay.maxParts));
      expect(_reassemble(frames), data);
    }
  });

  test('parts keep a safety margin below the ~16 KB limit', () {
    // The old fixed 12,000-character parts reached about 15 KB on the wire
    // for offers with many short lines, close to where the public server
    // drops the connection.
    final frames = PeerJsRelay.frames('123456789', 'a' * 16, _offer(1200));
    for (final f in frames) {
      expect(utf8.encode(f).length, lessThanOrEqualTo(12 * 1024));
    }
  });

  test('small messages go in one frame', () {
    final frames = PeerJsRelay.frames('123456789', 'a' * 16, '{"t":"hello"}');
    expect(frames, hasLength(1));
  });

  test('emoji are never cut in half', () {
    final data = jsonEncode({'t': 'x', 'd': '😀' * 5000});
    final frames = PeerJsRelay.frames('123456789', 'a' * 16, data);
    expect(_reassemble(frames), data);
  });
}
