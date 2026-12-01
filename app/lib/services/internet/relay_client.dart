import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../l10n/strings.dart';
import '../connection/signaling.dart';
import 'internet_relay.dart';

/// Keeps this device reachable through your own BeamX internet server
/// (see server/README.md) and opens relayed signaling sessions.
///
/// The server only passes messages along. The pairing proof and the
/// authenticated offer/answer protect the session end to end, exactly as on
/// the local network.
class RelayClient implements InternetRelay {
  RelayClient({
    required this.url,
    required this.deviceId,
    required this.key,
    required this.onIncoming,
  });

  static const protocolVersion = 1;

  final String url;
  final String deviceId;

  /// Proves to the server that this device owns [deviceId].
  final String key;

  /// Called when another device rings us.
  final void Function(SignalingTransport transport, String fromInternetId)
  onIncoming;

  @override
  final ValueNotifier<RelayStatus> status = ValueNotifier(
    const RelayStatus(RelayState.off),
  );

  /// STUN/TURN servers from the relay, used for internet sessions.
  @override
  List<Map<String, dynamic>> iceServers = const [];

  WebSocket? _ws;
  bool _stopped = false;
  int _attempt = 0;
  Timer? _retry;
  final Map<String, RelayTransport> _sessions = {};
  final Map<String, Completer<String?>> _dialing = {};

  @override
  void start() {
    _stopped = false;
    _connect();
  }

  Future<void> _connect() async {
    if (_stopped) return;
    status.value = const RelayStatus(RelayState.connecting);
    final WebSocket ws;
    try {
      ws = await WebSocket.connect(url).timeout(const Duration(seconds: 10));
    } catch (e) {
      _lost(
        e is TimeoutException
            ? msg('Server did not respond')
            : msg('Can\'t reach the server'),
      );
      return;
    }
    // Stopped while connecting (e.g. the setting was switched off): don't
    // stay registered on the server.
    if (_stopped) {
      unawaited(ws.close(WebSocketStatus.normalClosure, 'stopped'));
      return;
    }
    ws.pingInterval = const Duration(seconds: 20);
    _ws = ws;
    ws.add(
      jsonEncode({
        't': 'hello',
        'v': protocolVersion,
        'id': deviceId,
        'key': key,
      }),
    );
    ws.listen(
      (d) {
        if (d is String &&
            d.length <= SignalingChannel.maxMessageBytes + 1024) {
          _onMessage(d);
        }
      },
      // Only the current socket may report a loss; an old one closing late
      // must not tear down the sessions of its replacement.
      onDone: () {
        if (!identical(_ws, ws)) return;
        final reason = ws.closeReason;
        _lost(
          reason == 'ID collision'
              ? msg('Another device has the same Internet ID on this server')
              : reason,
        );
      },
      onError: (Object _) {
        if (identical(_ws, ws)) _lost(null);
      },
      cancelOnError: true,
    );
  }

  void _lost(String? reason) {
    _ws = null;
    for (final t in _sessions.values.toList()) {
      t._remoteClosed(msg('Internet server connection lost'));
    }
    _sessions.clear();
    for (final c in _dialing.values) {
      if (!c.isCompleted) c.complete(msg('Internet server connection lost'));
    }
    _dialing.clear();
    if (_stopped) {
      status.value = const RelayStatus(RelayState.off);
      return;
    }
    status.value = RelayStatus(
      RelayState.error,
      message: reason == null || reason.isEmpty
          ? msg('Disconnected, retrying…')
          : reason,
    );
    // Retry with backoff: 2, 4, 8 … 60 seconds.
    final delay = min(60, 2 << min(_attempt++, 5));
    _retry?.cancel();
    _retry = Timer(Duration(seconds: delay), _connect);
  }

  void _send(Map<String, Object?> m) => _ws?.add(jsonEncode(m));

  void _onMessage(String raw) {
    Object? m;
    try {
      m = jsonDecode(raw);
    } catch (_) {
      return;
    }
    if (m is! Map) return;
    final sid = m['sid'];
    switch (m['t']) {
      case 'welcome':
        _attempt = 0;
        iceServers = const [];
        _takeIce(m['ice']);
        final id = m['shortId'];
        status.value = RelayStatus(
          RelayState.online,
          internetId: id is String ? id : InternetId.of(deviceId),
        );
      case 'ring' when sid is String && !_sessions.containsKey(sid):
        _takeIce(m['ice']);
        final from = m['from'];
        final t = RelayTransport._(this, sid);
        _sessions[sid] = t;
        onIncoming(t, from is String ? from : 'unknown');
      case 'ringing' when sid is String:
        _takeIce(m['ice']);
        _dialing.remove(sid)?.complete(null);
      case 'relay' when sid is String:
        final d = m['d'];
        if (d is String) _sessions[sid]?._incoming.add(d);
      case 'hangup' when sid is String:
        final text = switch (m['reason']) {
          'offline' => msg(
            'That device is not online. Check that BeamX is open on it '
            'and uses the same internet server.',
          ),
          'busy' => msg('That device is busy'),
          _ => msg('The other device disconnected'),
        };
        _dialing.remove(sid)?.complete(text);
        _sessions.remove(sid)?._remoteClosed(text);
    }
  }

  /// TURN passwords from the server expire (12 h). Servers since 1.1.2
  /// send fresh ones with every call, not only when connecting.
  void _takeIce(Object? ice) {
    if (ice is! List) return;
    iceServers = [
      for (final s in ice)
        if (s is Map) Map<String, dynamic>.from(s),
    ];
  }

  @override
  Future<RelayTransport> dial(String internetId) async {
    if (status.value.state != RelayState.online) {
      throw SignalingException(msg('Not connected to the internet server'));
    }
    final sid = newRelaySessionId();
    final t = RelayTransport._(this, sid);
    _sessions[sid] = t;
    final answer = Completer<String?>();
    _dialing[sid] = answer;
    _send({'t': 'dial', 'sid': sid, 'to': internetId});
    final error = await answer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => msg('The internet server did not respond'),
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
    _ws?.close(WebSocketStatus.normalClosure, 'stopped');
    _lost(null);
  }
}

/// One relayed signaling session with another device.
class RelayTransport implements SignalingTransport {
  RelayTransport._(this._client, this.sid);

  final RelayClient _client;
  final String sid;
  final _incoming = StreamController<String>();
  String? _closeReason;

  @override
  Stream<String> get messages => _incoming.stream;

  @override
  void send(String data) {
    if (_closeReason == null) {
      _client._send({'t': 'relay', 'sid': sid, 'd': data});
    }
  }

  @override
  void close(String reason) {
    if (_closeReason != null) return;
    _closeReason = reason;
    _client._send({'t': 'hangup', 'sid': sid});
    _client._sessions.remove(sid);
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
