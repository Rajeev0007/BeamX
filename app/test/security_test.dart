import 'dart:convert';

import 'package:beamx/services/security/pairing_service.dart';
import 'package:beamx/services/security/password_auth.dart';
import 'package:beamx/services/security/srp.dart';
import 'package:flutter_test/flutter_test.dart';

String _hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('PBKDF2-HMAC-SHA256', () {
    // Published test vectors for PBKDF2-HMAC-SHA256, P="password", S="salt".
    List<int> derive(int c) => PasswordAuth.pbkdf2Sha256(
      utf8.encode('password'),
      utf8.encode('salt'),
      c,
    );

    test('1 iteration', () {
      expect(
        _hex(derive(1)),
        '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
      );
    });
    test('2 iterations', () {
      expect(
        _hex(derive(2)),
        'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43',
      );
    });
    test('4096 iterations', () {
      expect(
        _hex(derive(4096)),
        'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a',
      );
    });
  });

  group('password rules', () {
    test('rejects weak passwords', () {
      expect(PasswordAuth.weakness('short'), isNotNull);
      expect(PasswordAuth.weakness('12345678901'), isNotNull); // digits only
      expect(PasswordAuth.weakness('aaaaaaaaaa'), isNotNull);
      expect(PasswordAuth.weakness('x' * 129), isNotNull);
    });
    test('accepts a good password', () {
      expect(PasswordAuth.weakness('correct horse battery'), isNull);
    });
  });

  test('lockout after 5 wrong passwords, cleared by a right one', () {
    final l = PasswordLockout();
    for (var i = 0; i < 4; i++) {
      l.fail();
    }
    expect(l.locked, isFalse);
    l.fail();
    expect(l.locked, isTrue);
    l.success();
    expect(l.locked, isFalse);
  });

  group('PairingService', () {
    test('accepts the proof for the current code only', () {
      final p = PairingService();
      final nonce = PairingService.newNonce();
      final good = PairingService.proof(p.code.value, nonce, 'client');
      expect(p.verify(nonce, 'client', good), isTrue);
      expect(p.verify(nonce, 'other-client', good), isFalse);
    });

    test('replaces the code after 5 wrong proofs', () {
      final p = PairingService();
      final first = p.code.value;
      final nonce = PairingService.newNonce();
      for (var i = 0; i < PairingService.maxFailures; i++) {
        p.verify(nonce, 'c', 'wrong');
      }
      // The new random code equals the old one once in a million runs.
      expect(p.code.value, isNot(first));
    });

    test('codes are 6 digits', () {
      expect(RegExp(r'^\d{6}$').hasMatch(PairingService().code.value), isTrue);
    });
  });

  group('SRP', () {
    const key =
        '1111111111111111111111111111111111111111111111111111111111111111';
    final host = 'a' * 32, client = 'b' * 32;
    const nonce = 'nonce123';

    test('matches an independent implementation', () {
      // Computed with a separate Python implementation of the same steps.
      final c = SrpClient(
        passwordKey: key,
        hostId: host,
        clientId: client,
        nonce: nonce,
        secret: BigInt.parse(
          '1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef',
          radix: 16,
        ),
      );
      expect(
        c.publicValue.substring(0, 32),
        'a90641f549f4d15a32a9cec052ac65f3',
      );
      final s = SrpServer.start(
        passwordKey: key,
        hostId: host,
        clientId: client,
        nonce: nonce,
        aHex: c.publicValue,
        secret: BigInt.parse(
          'fedcba0987654321fedcba0987654321fedcba0987654321fedcba0987654321',
          radix: 16,
        ),
      )!;
      expect(
        s.publicValue.substring(0, 32),
        '8348e9f6afadccb4f41f8d00a92ae910',
      );
      final m1 = c.respond(s.publicValue)!;
      expect(
        m1,
        '26933628c7775510fb2f03465856eeb6b42af2409728a846a17ea42a1b3e5ea0',
      );
      expect(s.verifyClient(m1), isTrue);
      expect(
        s.proof,
        '8c99f301da1b36b88fe173b494e0e893a9c54badb9d5362457d6cf96c27d288a',
      );
      expect(c.verifyHost(s.proof), isTrue);
      expect(
        c.sessionKey,
        'f819e9ef16b24429c474df81968fa38bd0d3d0878f07a03c7520f08620ee4d01',
      );
      expect(s.sessionKey, c.sessionKey);
    });

    test('both sides agree with random secrets', () {
      final c = SrpClient(
        passwordKey: key,
        hostId: host,
        clientId: client,
        nonce: nonce,
      );
      final s = SrpServer.start(
        passwordKey: key,
        hostId: host,
        clientId: client,
        nonce: nonce,
        aHex: c.publicValue,
      )!;
      final m1 = c.respond(s.publicValue)!;
      expect(s.verifyClient(m1), isTrue);
      expect(c.verifyHost(s.proof), isTrue);
      expect(c.sessionKey, s.sessionKey);
    });

    test('a wrong password fails on both sides', () {
      final c = SrpClient(
        passwordKey: '2' * 64,
        hostId: host,
        clientId: client,
        nonce: nonce,
      );
      final s = SrpServer.start(
        passwordKey: key,
        hostId: host,
        clientId: client,
        nonce: nonce,
        aHex: c.publicValue,
      )!;
      final m1 = c.respond(s.publicValue)!;
      expect(s.verifyClient(m1), isFalse);
      expect(c.verifyHost(s.proof), isFalse);
    });

    test('a proof from another session is refused', () {
      final c = SrpClient(
        passwordKey: key,
        hostId: host,
        clientId: client,
        nonce: nonce,
      );
      final s = SrpServer.start(
        passwordKey: key,
        hostId: host,
        clientId: client,
        nonce: 'other nonce',
        aHex: c.publicValue,
      )!;
      expect(s.verifyClient(c.respond(s.publicValue)!), isFalse);
    });

    test('rejects values that would make the key predictable', () {
      SrpServer? start(String a) => SrpServer.start(
        passwordKey: key,
        hostId: host,
        clientId: client,
        nonce: nonce,
        aHex: a,
      );
      expect(start('0'), isNull);
      expect(start(Srp.n.toRadixString(16)), isNull);
      expect(start('zz'), isNull);
      expect(start('1' * 600), isNull);
      final c = SrpClient(
        passwordKey: key,
        hostId: host,
        clientId: client,
        nonce: nonce,
      );
      expect(c.respond('0'), isNull);
      expect(c.verifyHost('anything'), isFalse); // before respond
    });
  });
}
