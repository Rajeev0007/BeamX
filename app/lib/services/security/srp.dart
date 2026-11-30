import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Password login without giving anything away: SRP-6a (RFC 5054 group,
/// 2048 bits, SHA-256).
///
/// With the older proof, the connecting device sent HMAC(password key,
/// nonce) to whoever answered. A device pretending to be the host (for
/// example one holding its Internet ID on the public server while the real
/// one is offline) could then guess the password offline. With SRP the
/// answering device learns nothing it can test guesses against unless it
/// already knows the password key, and both sides prove that they know it.
///
/// The "password" here is the PBKDF2 key from [PasswordAuth.deriveKey],
/// which the host stores, so no new setup is needed.
abstract final class Srp {
  static final BigInt n = BigInt.parse(
    'AC6BDB41324A9A9BF166DE5E1389582FAF72B6651987EE07FC3192943DB56050'
    'A37329CBB4A099ED8193E0757767A13DD52312AB4B03310DCD7F48A9DA04FD50'
    'E8083969EDB767B0CF6095179A163AB3661A05FBD5FAAAE82918A9962F0B93B8'
    '55F97993EC975EEAA80D740ADBF4FF747359D041D5C33EA71D281E446B14773B'
    'CA97B43A23FB801676BD207A436C6481F1D2B9078717461A5B9D32E688F87748'
    '544523B524B0D57D5EA77A2775D2ECFA032CFBDBF52FB3786160279004E57AE6'
    'AF874E7303CE53299CCC041C7BC308D82A5698F3A8D0C38271AE35F8E9DBFBB6'
    '94B5C803D89F7AE435DE236D525F54759B65E372FCD68EF20FA7111F9E4AFF73',
    radix: 16,
  );
  static final BigInt g = BigInt.two;

  /// Length of a group element in bytes.
  static const _len = 256;

  /// k = H(N | PAD(g)).
  static final BigInt k = _hash([_pad(n), _pad(g)]);

  /// Group elements travel as fixed-length hex, so at most this long.
  static const maxHexLength = _len * 2;

  static List<int> _pad(BigInt v) {
    final hex = v.toRadixString(16).padLeft(_len * 2, '0');
    return [
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ];
  }

  static BigInt _hash(List<List<int>> parts) =>
      _toInt(sha256.convert([for (final p in parts) ...p]).bytes);

  static BigInt _toInt(List<int> bytes) {
    var v = BigInt.zero;
    for (final b in bytes) {
      v = (v << 8) | BigInt.from(b);
    }
    return v;
  }

  static String _hex(BigInt v) => v.toRadixString(16).padLeft(_len * 2, '0');

  static BigInt? _parse(String hex) {
    if (hex.isEmpty || hex.length > maxHexLength) return null;
    final v = BigInt.tryParse(hex, radix: 16);
    // A value that is 0 mod N would make the shared secret predictable.
    if (v == null || v % n == BigInt.zero) return null;
    return v;
  }

  static BigInt _random() {
    final r = Random.secure();
    return _toInt(List.generate(32, (_) => r.nextInt(256)));
  }

  /// x = H(salt | key). The salt binds the key to the host.
  static BigInt _x(String passwordKey, String hostId) =>
      _hash([utf8.encode('beamx-srp|$hostId'), utf8.encode(passwordKey)]);

  /// Everything both sides agree on, so proofs can't be replayed into a
  /// different session.
  static List<int> _context(String hostId, String clientId, String nonce) =>
      utf8.encode('beamx-srp|$hostId|$clientId|$nonce');

  static String _proof(List<List<int>> parts) =>
      sha256.convert([for (final p in parts) ...p]).toString();
}

/// The connecting device's side.
class SrpClient {
  SrpClient({
    required String passwordKey,
    required this.hostId,
    required this.clientId,
    required this.nonce,
    // Fixed only in tests; random otherwise.
    BigInt? secret,
  }) : _x = Srp._x(passwordKey, hostId),
       _a = secret ?? Srp._random() {
    _bigA = Srp.g.modPow(_a, Srp.n);
  }

  final String hostId;
  final String clientId;
  final String nonce;
  final BigInt _x;
  final BigInt _a;
  late final BigInt _bigA;
  String? _m1;
  String? _sessionKey;

  /// A, sent in the hello message.
  String get publicValue => Srp._hex(_bigA);

  /// Computes the proof M1 from the host's B. Null if B is invalid.
  String? respond(String bHex) {
    final b = Srp._parse(bHex);
    if (b == null) return null;
    final u = Srp._hash([Srp._pad(_bigA), Srp._pad(b)]);
    if (u == BigInt.zero) return null;
    final base = (b - Srp.k * Srp.g.modPow(_x, Srp.n)) % Srp.n;
    final s = base.modPow(_a + u * _x, Srp.n);
    final key = sha256.convert(Srp._pad(s)).bytes;
    _sessionKey = sha256.convert([
      ...utf8.encode('beamx-srp-session|'),
      ...key,
    ]).toString();
    final ctx = Srp._context(hostId, clientId, nonce);
    return _m1 = Srp._proof([
      utf8.encode('m1|'),
      ctx,
      Srp._pad(_bigA),
      Srp._pad(b),
      key,
    ]);
  }

  /// True if the host's proof M2 shows that it knows the password key too.
  bool verifyHost(String m2) {
    final m1 = _m1, sessionKey = _sessionKey;
    if (m1 == null || sessionKey == null) return false;
    return _constantTimeEquals(m2, _m2(m1, sessionKey));
  }

  /// The shared key for this session (authenticates the offer and answer).
  /// Only valid after [respond].
  String get sessionKey => _sessionKey!;
}

/// The host's side.
class SrpServer {
  SrpServer._(this._m1, this._m2Value, this.sessionKey, this._bigB);

  /// Starts a login from the client's A. Null if A is invalid.
  static SrpServer? start({
    required String passwordKey,
    required String hostId,
    required String clientId,
    required String nonce,
    required String aHex,
    // Fixed only in tests; random otherwise.
    BigInt? secret,
  }) {
    final a = Srp._parse(aHex);
    if (a == null) return null;
    final x = Srp._x(passwordKey, hostId);
    final v = Srp.g.modPow(x, Srp.n);
    final bSecret = secret ?? Srp._random();
    final b = (Srp.k * v + Srp.g.modPow(bSecret, Srp.n)) % Srp.n;
    final u = Srp._hash([Srp._pad(a), Srp._pad(b)]);
    if (u == BigInt.zero) return null;
    final s = (a * v.modPow(u, Srp.n)).modPow(bSecret, Srp.n);
    final key = sha256.convert(Srp._pad(s)).bytes;
    final sessionKey = sha256.convert([
      ...utf8.encode('beamx-srp-session|'),
      ...key,
    ]).toString();
    final ctx = Srp._context(hostId, clientId, nonce);
    final m1 = Srp._proof([
      utf8.encode('m1|'),
      ctx,
      Srp._pad(a),
      Srp._pad(b),
      key,
    ]);
    return SrpServer._(m1, _m2(m1, sessionKey), sessionKey, b);
  }

  final String _m1;
  final String _m2Value;
  final BigInt _bigB;

  /// The shared key for this session (authenticates the offer and answer).
  final String sessionKey;

  /// B, sent to the client.
  String get publicValue => Srp._hex(_bigB);

  /// True if the client's proof shows it knows the password key.
  bool verifyClient(String m1) => _constantTimeEquals(m1, _m1);

  /// The host's proof, sent once the client's proof checked out.
  String get proof => _m2Value;
}

String _m2(String m1, String sessionKey) =>
    Srp._proof([utf8.encode('m2|$m1|'), utf8.encode(sessionKey)]);

bool _constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}
