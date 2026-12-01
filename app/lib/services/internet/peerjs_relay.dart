import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../core/diag_log.dart';
import '../../l10n/strings.dart';
import '../connection/signaling.dart';
import 'internet_relay.dart';

/// "Connect from anywhere" with no setup, through the free public PeerJS
/// server (0.peerjs.com), run by the PeerJS open-source project.
///
/// The server only routes small messages by ID; it sets the sender of every
/// message itself, so senders can't be faked. BeamX's own handshake
/// (password / code / trust proof, authenticated offer and answer) runs on
/// top, so the server can't read or alter sessions.
///
/// Limits: it's a free community service with no guarantee, and there is
/// no TURN relay, so some mobile networks can't connect. For those, run
/// your own server (server/README.md).
class PeerJsRelay implements InternetRelay {
  PeerJsRelay({
    required this.internetId,
    required this._token,
    required this.onIncoming,
  });

  static const host = '0.peerjs.com';
  static const _idPrefix = 'beamx1-';

  /// This device's 9-digit ID.
  final String internetId;

  /// Keeps our ID ours while we're connected (PeerJS ID token).
  final String _token;
  final void Function(SignalingTransport transport, String fromInternetId)
  onIncoming;

  @override
  final ValueNotifier<RelayStatus> status = ValueNotifier(
    const RelayStatus(RelayState.off),
  );

  @override
  List<Map<String, dynamic>> get iceServers => const [
    {
      'urls': ['stun:stun.l.google.com:19302', 'stun:stun.cloudflare.com:3478'],
    },
  ];

  WebSocket? _ws;
  Timer? _heartbeat;
  Timer? _retry;
  bool _stopped = false;
  int _attempt = 0;

  /// ID-TAKEN replies in a row.
  int _idTaken = 0;
  final Map<String, _PeerJsTransport> _sessions = {};
  final Map<String, Completer<String?>> _dialing = {};

  static String peerIdFor(String internetId) => '$_idPrefix$internetId';

  @override
  void start() {
    _stopped = false;
    _connect();
  }

  Future<void> _connect() async {
    if (_stopped) return;
    status.value = const RelayStatus(RelayState.connecting);
    final url = Uri(
      scheme: 'wss',
      host: host,
      port: 443,
      path: '/peerjs',
      queryParameters: {
        'key': 'peerjs',
        'id': peerIdFor(internetId),
        'token': _token,
        'version': '1.5.4',
      },
    );
    final WebSocket ws;
    try {
      ws = await WebSocket.connect(url.toString())
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      _lost(msg('Can\'t reach the public server'));
      return;
    }
    // Stopped while connecting: close at once, otherwise this socket keeps
    // holding our ID and the next connection gets ID-TAKEN.
    if (_stopped) {
      unawaited(ws.close());
      return;
    }
    _ws = ws;
    ws.listen(
      (d) {
        if (d is String && d.length <= SignalingChannel.maxMessageBytes * 2) {
          _onMessage(d);
        }
      },
      // Ignore a late close from a socket that was already replaced.
      onDone: () {
        if (identical(_ws, ws)) _lost(null);
      },
      onError: (Object _) {
        if (identical(_ws, ws)) _lost(null);
      },
      cancelOnError: true,
    );
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _ws?.add(jsonEncode({'type': 'HEARTBEAT'})),
    );
  }

  void _lost(String? reason) {
    _heartbeat?.cancel();
    // After a server ERROR the socket may still be open: close it so it
    // doesn't keep holding our ID.
    final old = _ws;
    _ws = null;
    old?.close();
    for (final t in _sessions.values.toList()) {
      t._remoteClosed(msg('Internet connection lost'));
    }
    _sessions.clear();
    for (final c in _dialing.values) {
      if (!c.isCompleted) c.complete(msg('Internet connection lost'));
    }
    _dialing.clear();
    if (_stopped) {
      status.value = const RelayStatus(RelayState.off);
      return;
    }
    if (status.value.state != RelayState.error || reason != null) {
      status.value = RelayStatus(
        RelayState.error,
        message: reason ?? msg('Disconnected, retrying…'),
      );
    }
    final delay = min(60, 2 << min(_attempt++, 5));
    _retry?.cancel();
    _retry = Timer(Duration(seconds: delay), _connect);
  }

  /// The public server only forwards messages shaped like PeerJS ICE
  /// candidates, and drops the whole connection for a message over ~16 KB.
  /// So BeamX messages travel as JSON text inside a candidate, in parts if
  /// needed. The text is JSON-encoded twice on the way, which can make a
  /// part much bigger than its own length (every line break in an offer
  /// grows), so parts are sized by what actually goes on the wire.
  static const maxWireBytes = 12 * 1024;

  /// How many parts a receiver accepts. BeamX 1.1.0 and older accept 8.
  static const maxParts = 32;

  @visibleForTesting
  static String frame(String toInternetId, Map<String, Object?> payload) =>
      jsonEncode({
        'type': 'CANDIDATE',
        'dst': peerIdFor(toInternetId),
        'payload': {
          'candidate': {
            'candidate': jsonEncode({'beamx': 1, ...payload}),
            'sdpMid': '0',
            'sdpMLineIndex': 0,
          },
          'type': 'data',
          'connectionId': 'dc_beamx',
        },
      });

  static int _wireSize(String frame) => utf8.encode(frame).length;

  void _send(String toInternetId, Map<String, Object?> payload) {
    final f = frame(toInternetId, payload);
    _ws?.add(f);
  }

  /// The frames that carry [data] to [to]: one if it fits, otherwise parts
  /// that each fit in [maxWireBytes].
  @visibleForTesting
  static List<String> frames(String to, String sid, String data) {
    final single = frame(to, {'k': 'relay', 'sid': sid, 'd': data});
    if (_wireSize(single) <= maxWireBytes) return [single];
    var size = 6000;
    while (true) {
      final parts = <String>[];
      for (var o = 0; o < data.length;) {
        var end = min(data.length, o + size);
        // Never cut between the two halves of an emoji.
        if (end < data.length && _isHighSurrogate(data.codeUnitAt(end - 1))) {
          end--;
        }
        parts.add(data.substring(o, end));
        o = end;
      }
      final out = [
        for (var i = 0; i < parts.length; i++)
          frame(to, {
            'k': 'part',
            'sid': sid,
            'i': i,
            'n': parts.length,
            'd': parts[i],
          }),
      ];
      if (out.every((f) => _wireSize(f) <= maxWireBytes) || size <= 500) {
        return out;
      }
      size = size * 3 ~/ 4;
    }
  }

  static bool _isHighSurrogate(int c) => c >= 0xD800 && c <= 0xDBFF;

  void _sendData(String to, String sid, String data) {
    final out = frames(to, sid, data);
    if (out.length > 1) {
      DiagLog.add('internet: ${data.length} chars sent in ${out.length} parts');
    }
    for (final f in out) {
      _ws?.add(f);
    }
  }

  /// Unwraps a BeamX message from a PeerJS candidate payload.
  static Map<dynamic, dynamic>? _unwrap(Object? payload) {
    if (payload is! Map) return null;
    final c = payload['candidate'];
    final text = c is Map ? c['candidate'] : null;
    if (text is! String || text.length > SignalingChannel.maxMessageBytes) {
      return null;
    }
    try {
      final m = jsonDecode(text);
      return m is Map && m['beamx'] == 1 ? m : null;
    } catch (_) {
      return null;
    }
  }

  /// The 9-digit ID of a PeerJS sender, or null if it isn't BeamX.
  static String? _senderId(Object? src) {
    if (src is! String || !src.startsWith(_idPrefix)) return null;
    final id = src.substring(_idPrefix.length);
    return RegExp(r'^\d{9}$').hasMatch(id) ? id : null;
  }

  void _onMessage(String raw) {
    Object? m;
    try {
      m = jsonDecode(raw);
    } catch (_) {
      return;
    }
    if (m is! Map) return;
    switch (m['type']) {
      case 'OPEN':
        _attempt = 0;
        _idTaken = 0;
        status.value = RelayStatus(RelayState.online, internetId: internetId);
        return;
      case 'ID-TAKEN':
        // Usually an old connection of this device the server hasn't
        // dropped yet (it forgets it within ~90 s). Try again later.
        _ws?.close();
        // An old connection is gone within ~90 s. If the ID stays taken,
        // another device most likely has the same 9-digit ID.
        status.value = RelayStatus(
          RelayState.error,
          message: ++_idTaken >= 3
              ? msg(
                  'Another device seems to use the same Internet ID. Use '
                  'your own server (Settings), or connect with the '
                  'pairing code nearby.',
                )
              : msg('ID still in use by an earlier connection, retrying…'),
        );
        _attempt = 5; // next retry in about a minute
        return;
      case 'ERROR':
        final p = m['payload'];
        final text = p is Map && p['msg'] is String
            ? p['msg'] as String
            : msg('Server error');
        _lost(text.length > 120 ? text.substring(0, 120) : text);
        return;
      case 'EXPIRE':
        // A message to a device that isn't online expired.
        final from = _senderId(m['src']);
        if (from == null) return;
        for (final e in _dialing.entries.toList()) {
          if (_sessions[e.key]?.peer == from && !e.value.isCompleted) {
            e.value.complete(_offline);
          }
        }
        return;
      case 'CANDIDATE':
        break;
      default:
        return;
    }

    final from = _senderId(m['src']);
    final p = _unwrap(m['payload']);
    if (from == null || p == null) return;
    final sid = p['sid'];
    if (sid is! String || !RegExp(r'^[0-9a-f]{16}$').hasMatch(sid)) return;
    switch (p['k']) {
      case 'dial':
        // A repeated dial must not replace the session it started.
        if (_sessions.containsKey(sid)) return;
        if (_sessions.length >= 4) {
          _send(from, {'k': 'hangup', 'sid': sid, 'reason': 'busy'});
          return;
        }
        final t = _PeerJsTransport._(this, sid, from);
        _sessions[sid] = t;
        _send(from, {'k': 'ringing', 'sid': sid});
        onIncoming(t, from);
      case 'ringing':
        if (_sessions[sid]?.peer == from) _dialing.remove(sid)?.complete(null);
      case 'relay':
        final d = p['d'];
        final t = _sessions[sid];
        if (t != null &&
            t.peer == from &&
            d is String &&
            d.length <= SignalingChannel.maxMessageBytes) {
          t._incoming.add(d);
        }
      case 'part':
        final t = _sessions[sid];
        final i = p['i'], n = p['n'], d = p['d'];
        if (t == null ||
            t.peer != from ||
            i is! int ||
            n is! int ||
            d is! String) {
          return;
        }
        if (n < 2 || n > maxParts || i < 0 || i >= n) return;
        if (i == 0) t._parts.clear();
        if (t._parts.length != i) return; // out of order: drop
        t._parts.add(d);
        if (t._parts.length == n) {
          final whole = t._parts.join();
          t._parts.clear();
          if (whole.length <= SignalingChannel.maxMessageBytes) {
            t._incoming.add(whole);
          }
        }
      case 'hangup':
        final t = _sessions[sid];
        if (t == null || t.peer != from) return;
        final reason = p['reason'] == 'busy'
            ? msg('That device is busy')
            : msg('The other device disconnected');
        _dialing.remove(sid)?.complete(reason);
        _sessions.remove(sid)?._remoteClosed(reason);
    }
  }

  static String get _offline => msg(
    'That device is not online. Check that BeamX is open on it and '
    '"Connect from anywhere" is on.',
  );

  @override
  Future<SignalingTransport> dial(String targetId) async {
    if (status.value.state != RelayState.online) {
      throw SignalingException(msg('Not connected to the internet yet'));
    }
    final sid = newRelaySessionId();
    final t = _PeerJsTransport._(this, sid, targetId);
    _sessions[sid] = t;
    final answer = Completer<String?>();
    _dialing[sid] = answer;
    _send(targetId, {'k': 'dial', 'sid': sid});
    final error = await answer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => _offline,
    );
    _dialing.remove(sid);
    if (error != null) {
      _sessions.remove(sid);
      throw SignalingException(error);
    }
    return t;
  }

  @override
  void refresh() {
    if (_stopped || _ws != null) return;
    if (status.value.state == RelayState.connecting) return;
    _retry?.cancel();
    _attempt = 0;
    _connect();
  }

  @override
  void stop() {
    _stopped = true;
    _retry?.cancel();
    _ws?.close();
    _lost(null);
  }
}

class _PeerJsTransport implements SignalingTransport {
  _PeerJsTransport._(this._relay, this.sid, this.peer);

  final PeerJsRelay _relay;
  final String sid;

  /// The other device's 9-digit ID.
  final String peer;
  final _incoming = StreamController<String>();
  final List<String> _parts = [];
  String? _closeReason;

  @override
  Stream<String> get messages => _incoming.stream;

  @override
  void send(String data) {
    if (_closeReason == null) _relay._sendData(peer, sid, data);
  }

  @override
  void close(String reason) {
    if (_closeReason != null) return;
    _closeReason = reason;
    _relay._send(peer, {'k': 'hangup', 'sid': sid});
    _relay._sessions.remove(sid);
    _incoming.close();
  }

  void _remoteClosed(String reason) {
    if (_closeReason != null) return;
    _closeReason = reason;
    _incoming.close();
  }

  @override
  String? get closeReason => _closeReason;
}
