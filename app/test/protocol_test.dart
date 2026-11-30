import 'dart:async';
import 'dart:convert';

import 'package:beamx/screens/pairing/qr_scan_screen.dart';
import 'package:beamx/services/connection/discovery_service.dart';
import 'package:beamx/services/connection/signaling.dart';
import 'package:beamx/services/input/input_injector.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTransport implements SignalingTransport {
  final incoming = StreamController<String>();
  final sent = <String>[];
  String? closedWith;

  @override
  Stream<String> get messages => incoming.stream;

  @override
  void send(String data) => sent.add(data);

  @override
  void close(String reason) {
    closedWith = reason;
    incoming.close();
  }

  @override
  String? get closeReason => closedWith;
}

void main() {
  group('SignalingChannel', () {
    test('delivers messages in order', () async {
      final t = _FakeTransport();
      final ch = SignalingChannel(t);
      t.incoming.add('{"t":"challenge","n":1}');
      t.incoming.add('{"t":"accept"}');
      expect((await ch.next('challenge'))['n'], 1);
      expect((await ch.next('accept'))['t'], 'accept');
    });

    test('a reject message throws with its reason and code', () async {
      final t = _FakeTransport();
      final ch = SignalingChannel(t);
      t.incoming.add(
        jsonEncode({
          't': 'reject',
          'reason': 'Wrong password',
          'code': 'bad-password',
        }),
      );
      await expectLater(
        ch.next('accept'),
        throwsA(
          isA<SignalingException>()
              .having((e) => e.message, 'message', 'Wrong password')
              .having((e) => e.code, 'code', 'bad-password'),
        ),
      );
    });

    test('invalid messages close the connection', () async {
      final t = _FakeTransport();
      final ch = SignalingChannel(t);
      t.incoming.add('not json');
      expect(await ch.closed, 'invalid message');
      expect(t.closedWith, 'invalid message');
    });

    test('messages over 64 KB close the connection', () async {
      final t = _FakeTransport();
      final ch = SignalingChannel(t);
      t.incoming.add('{"t":"x","d":"${'a' * (70 * 1024)}"}');
      expect(await ch.closed, 'message too large');
    });

    test('times out when the other device is silent', () async {
      final ch = SignalingChannel(_FakeTransport());
      await expectLater(
        ch.next('hello', timeout: const Duration(milliseconds: 50)),
        throwsA(isA<SignalingException>()),
      );
    });
  });

  group('discovery announcements', () {
    List<int> packet(Map<String, Object?> m) => utf8.encode(jsonEncode(m));
    final valid = {
      'app': 'beamx',
      'v': 1,
      'id': 'peer-id',
      'name': 'Laptop\u0007',
      'platform': 'Windows',
      'port': 47800,
    };

    test('parses a valid packet and cleans the text', () {
      final p = DiscoveryService.parseAnnouncement(
        packet(valid),
        '192.168.1.5',
        'self',
      )!;
      expect(p.name, 'Laptop');
      expect(p.platform, 'windows');
      expect(p.address, '192.168.1.5');
      expect(p.hidden, isFalse);
    });

    test('ignores this device, other apps and bad ports', () {
      expect(
        DiscoveryService.parseAnnouncement(packet(valid), '1.2.3.4', 'peer-id'),
        isNull,
      );
      expect(
        DiscoveryService.parseAnnouncement(
          packet({...valid, 'app': 'other'}),
          '1.2.3.4',
          'self',
        ),
        isNull,
      );
      expect(
        DiscoveryService.parseAnnouncement(
          packet({...valid, 'port': 70000}),
          '1.2.3.4',
          'self',
        ),
        isNull,
      );
      expect(
        DiscoveryService.parseAnnouncement(
          utf8.encode('garbage'),
          '1.2.3.4',
          'self',
        ),
        isNull,
      );
    });
  });

  group('QR pairing codes', () {
    String qr(Map<String, Object?> m) => jsonEncode({
      'app': 'beamx',
      'id': 'host',
      'name': 'Desk',
      'platform': 'linux',
      'port': 47800,
      'addrs': ['10.0.0.2'],
      'code': '123456',
      ...m,
    });

    test('parses a valid code', () {
      final s = ScannedPairing.parse(qr({}))!;
      expect(s.code, '123456');
      expect(s.peer.address, '10.0.0.2');
    });

    test('skips addresses that are not IPs', () {
      final s = ScannedPairing.parse(
        qr({
          'addrs': ['evil.example', '10.0.0.9'],
        }),
      )!;
      expect(s.peer.address, '10.0.0.9');
    });

    test('rejects broken codes', () {
      expect(ScannedPairing.parse(qr({'code': '12345'})), isNull);
      expect(ScannedPairing.parse(qr({'addrs': <String>[]})), isNull);
      expect(ScannedPairing.parse(qr({'app': 'x'})), isNull);
      expect(ScannedPairing.parse('x' * 3000), isNull);
      expect(ScannedPairing.parse(null), isNull);
    });
  });

  group('remote input', () {
    test('clamps coordinates to the screen', () {
      final e =
          RemoteInput.parse({'e': 'move', 'x': 2.0, 'y': -1}) as PointerMove;
      expect(e.x, 1.0);
      expect(e.y, 0.0);
    });

    test('accepts only known keys and buttons', () {
      expect(
        RemoteInput.parse({'e': 'key', 'k': 'enter', 'd': true}),
        isA<KeyPress>(),
      );
      expect(RemoteInput.parse({'e': 'key', 'k': 'power', 'd': true}), isNull);
      expect(RemoteInput.parse({'e': 'down', 'b': 5, 'x': 0, 'y': 0}), isNull);
      expect(RemoteInput.parse({'e': 'nav', 'a': 'reboot'}), isNull);
    });

    test('limits typed text and scroll distance', () {
      expect(RemoteInput.parse({'e': 'text', 's': 'x' * 1001}), isNull);
      final w =
          RemoteInput.parse({'e': 'wheel', 'dx': 0, 'dy': 99999}) as Wheel;
      expect(w.dy, 2000);
    });

    test('rejects NaN coordinates', () {
      expect(
        RemoteInput.parse({'e': 'move', 'x': double.nan, 'y': 0.5}),
        isNull,
      );
    });
  });
}
