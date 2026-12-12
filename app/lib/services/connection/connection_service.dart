import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../../core/app_config.dart';
import '../../core/credits.dart';
import '../../core/diag_log.dart';
import '../../core/format.dart';
import '../../core/platform.dart';
import '../../l10n/strings.dart';
import '../../models/peer_device.dart';
import '../../models/settings.dart';
import '../internet/internet_relay.dart';
import '../internet/peerjs_relay.dart';
import '../internet/relay_client.dart';
import '../platform/screen_capture.dart';
import '../security/pairing_service.dart';
import '../security/password_auth.dart';
import '../security/srp.dart';
import '../security/trust_store.dart';
import '../session/beam_session.dart';
import '../session/data_link.dart';
import '../session/transfer_service.dart';
import '../storage/settings_store.dart';
import 'discovery_service.dart';
import 'incoming_request.dart';
import 'signaling.dart';

export 'incoming_request.dart';

/// Accepts incoming connections and makes outgoing ones.
///
/// Every BeamX device runs a small WebSocket server on the configured port.
/// The handshake is: challenge (nonce) → hello (proof of the pairing code,
/// or of a trust key) → user approval → accept. After that the
/// [BeamSession] takes over the channel.
class ConnectionService {
  ConnectionService(
    this._settings,
    this._pairing,
    this._trust,
    this._transfers,
    this._discovery,
  ) {
    _port = _settings.value.port;
    _relayUrl = _relayTarget();
    _settings.addListener(_onSettings);
  }

  InternetRelay? _relay;
  late String _relayUrl;
  final _lockout = PasswordLockout();

  static const _publicServer = 'public';

  /// The internet server to use: your own (Settings), else the one built
  /// into official releases, else the free public one; '' when "connect
  /// from anywhere" is off.
  String _relayTarget() {
    final s = _settings.value;
    if (!s.internetEnabled) return '';
    final own = s.signalingServer.trim();
    if (own.isNotEmpty) return own;
    return AppConfig.hasDefaultServer ? AppConfig.defaultServer : _publicServer;
  }

  /// STUN/TURN servers for an internet session: the internet server's,
  /// plus the relay set in Settings, which lets devices connect when a
  /// direct path is blocked.
  List<Map<String, dynamic>> get _internetIceServers {
    final turn = _settings.value.turnServer ?? _defaultTurn;
    return [...?_relay?.iceServers, ?turn];
  }

  /// Local network sessions normally connect directly. Some networks
  /// still block that: phone hotspots (the phone sharing its connection
  /// often can't offer its hotspot address to WebRTC), guest Wi-Fi and
  /// mesh systems that keep devices apart. With "Connect from anywhere"
  /// on, the internet server's STUN/TURN servers are added as a fallback;
  /// a direct path is still preferred when one works.
  List<Map<String, dynamic>> get _localIceServers =>
      _settings.value.internetEnabled ? _internetIceServers : const [];

  /// The relay built into official releases, if any.
  static Map<String, dynamic>? get _defaultTurn =>
      AppConfig.defaultTurnUrl.isEmpty
      ? null
      : BeamSettings(
          turnUrl: AppConfig.defaultTurnUrl,
          turnUsername: AppConfig.defaultTurnUsername,
          turnPassword: AppConfig.defaultTurnPassword,
        ).turnServer;

  /// True when using the free public server rather than your own.
  bool get usingPublicServer => _relayUrl == _publicServer;

  /// This device's 9-digit ID, shown to people who want to connect.
  String get myId => InternetId.of(_trust.deviceId);

  /// Internet server connection state (off if no server is set).
  final ValueNotifier<RelayStatus> relayStatus = ValueNotifier(
    const RelayStatus(RelayState.off),
  );

  void _startRelay() {
    _relay?.status.removeListener(_onRelayStatus);
    _relay?.stop();
    _relay = null;
    relayStatus.value = const RelayStatus(RelayState.off);
    final url = _relayUrl.trim();
    if (url.isEmpty || kIsWeb) return;
    final InternetRelay r = url == _publicServer
        ? PeerJsRelay(
            internetId: myId,
            // A separate secret from the own-server key, so neither server
            // learns the other's.
            token: sha256
                .convert(utf8.encode('peerjs|${_trust.relayKey}'))
                .toString()
                .substring(0, 24),
            onIncoming: _onRelayIncoming,
          )
        : RelayClient(
            url: url,
            deviceId: _trust.deviceId,
            key: _trust.relayKey,
            onIncoming: _onRelayIncoming,
          );
    r.status.addListener(_onRelayStatus);
    _relay = r;
    r.start();
  }

  /// The app is in front again: reconnect to the internet server now
  /// rather than after the retry wait.
  void appResumed() => _relay?.refresh();

  void _onRelayStatus() {
    final st = _relay!.status.value;
    DiagLog.add(
      'internet: ${st.state.name}${st.message == null ? '' : ' (${st.message})'}',
    );
    relayStatus.value = st;
  }

  Future<void> _onRelayIncoming(SignalingTransport t, String from) async {
    final ch = SignalingChannel(t);
    await _hostChannel(
      ch,
      'Internet · ID ${InternetId.format(from)}',
      iceServers: _internetIceServers,
      overInternet: true,
    );
  }

  final SettingsStore _settings;
  final PairingService _pairing;
  final TrustStore _trust;
  final TransferService _transfers;
  final DiscoveryService _discovery;

  final ValueNotifier<IncomingRequest?> pending = ValueNotifier(null);
  final ValueNotifier<BeamSession?> session = ValueNotifier(null);
  final ValueNotifier<String?> serverError = ValueNotifier(null);

  HttpServer? _server;
  late int _port;
  bool _handshaking = false;

  bool get busy => session.value != null || _handshaking;

  SignalingChannel? _outgoing;

  /// Counts connection attempts, so a cancelled one can tell that it was
  /// cancelled even before its channel exists.
  int _attempt = 0;
  int? _cancelledAttempt;

  /// Gives up a connection attempt still waiting for the other device
  /// (e.g. the connect sheet was closed).
  void cancelConnect() {
    if (!_handshaking) return;
    DiagLog.add('connection attempt cancelled');
    _cancelledAttempt = _attempt;
    final ch = _outgoing;
    if (ch == null) return; // still dialing: checked once the channel opens
    ch.send({'t': 'bye'});
    ch.close('cancelled');
  }

  Future<void> _starting = Future.value();

  /// Starts (or restarts, after a port change) the connection server.
  /// Calls run one after another, so two quick port changes can't leave
  /// an old server listening.
  Future<void> start() =>
      _starting = _starting.then((_) => _start()).catchError((Object _) {});

  Future<void> _start() async {
    if (kIsWeb) return;
    if (_relay == null) _startRelay();
    await _server?.close(force: true);
    _server = null;
    try {
      final server = await HttpServer.bind(InternetAddress.anyIPv4, _port);
      _server = server;
      serverError.value = null;
      server.listen(_onRequest, onError: (Object e) {});
    } catch (e) {
      // SocketException when the port is taken; ArgumentError for a port
      // outside 0-65535.
      final detail = e is SocketException ? e.message : '$e';
      serverError.value = tr(
        'Can\'t receive connections on port {port} ({detail}). '
        'Change the port in Settings.',
        {'port': _port, 'detail': detail},
      );
    }
  }

  void _onSettings() {
    final port = _settings.value.port;
    if (port != _port) {
      _port = port;
      start();
    }
    final url = _relayTarget();
    if (url != _relayUrl) {
      _relayUrl = url;
      _startRelay();
    }
  }

  Future<void> _onRequest(HttpRequest req) async {
    if (req.uri.path != '/beamx' ||
        !WebSocketTransformer.isUpgradeRequest(req)) {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
      return;
    }
    final WebSocket ws;
    try {
      ws = await WebSocketTransformer.upgrade(req);
    } catch (e) {
      // A broken or hostile client: nothing to clean up.
      DiagLog.add('incoming connection failed to open: $e');
      return;
    }
    ws.pingInterval = const Duration(seconds: 30);
    final ch = SignalingChannel(WebSocketTransport(ws));
    final address = req.connectionInfo?.remoteAddress.address ?? 'unknown';
    await _hostChannel(ch, address, iceServers: _localIceServers);
  }

  /// Runs the host side of the handshake on [ch], from the local network or
  /// the internet relay.
  Future<void> _hostChannel(
    SignalingChannel ch,
    String address, {
    List<Map<String, dynamic>> iceServers = const [],
    bool overInternet = false,
  }) async {
    if (busy) {
      ch.send({
        't': 'reject',
        'reason': msg('The device is busy with another session'),
      });
      ch.close('busy');
      return;
    }
    _handshaking = true;
    DiagLog.add('incoming connection from $address');
    try {
      await _handshakeAsHost(ch, address, iceServers, overInternet);
      DiagLog.add('incoming connection accepted');
    } on SignalingException catch (e) {
      DiagLog.add('incoming connection refused: ${e.message}');
      ch.close(e.message);
    } catch (e) {
      DiagLog.add('incoming connection failed: $e');
      ch.close('handshake failed');
    } finally {
      _handshaking = false;
      pending.value = null;
    }
  }

  static const _appVersion = Credits.version;

  /// The other device's BeamX version, if it differs from ours.
  final ValueNotifier<String?> versionMismatch = ValueNotifier(null);

  void _checkVersion(Object? theirs, String name) {
    final v = theirs is String && theirs.length <= 32
        ? theirs
        : tr('older than 1.0.1');
    if (v != _appVersion && v != 'dev' && _appVersion != 'dev') {
      DiagLog.add('version mismatch: this device $_appVersion, $name $v');
      versionMismatch.value = tr(
        '{name} runs BeamX {theirs} and this device runs {ours}. Install the '
        'same version on both if anything goes wrong.',
        {'name': name, 'theirs': v, 'ours': _appVersion},
      );
    } else {
      versionMismatch.value = null;
    }
  }

  Map<String, Object> _me() {
    final s = _settings.value;
    return {
      'id': _trust.deviceId,
      'name': s.deviceName,
      'platform': AppPlatform.name,
      'app': _appVersion,
    };
  }

  Future<void> _handshakeAsHost(
    SignalingChannel ch,
    String address,
    List<Map<String, dynamic>> iceServers,
    bool overInternet,
  ) async {
    final s = _settings.value;
    final nonce = PairingService.newNonce();
    ch.send({
      't': 'challenge',
      'v': SignalingChannel.protocolVersion,
      'nonce': nonce,
      // This host supports SRP logins with passwords and codes (see Srp).
      'srp': 1,
      ..._me(),
    });

    // Short timeouts before the other device has proven anything: while a
    // handshake runs, other devices get "busy".
    final hello = await ch.next('hello', timeout: const Duration(seconds: 10));
    final id = hello['id'];
    final name = hello['name'];
    final platform = hello['platform'];
    final proof = hello['proof'];
    final mode = switch (hello['mode']) {
      'view' => StreamMode.view,
      'share' => StreamMode.share,
      _ => null,
    };
    if (hello['v'] != SignalingChannel.protocolVersion) {
      _reject(ch, msg('Update BeamX on both devices to the same version'));
    }
    if (id is! String ||
        id.length > 64 ||
        name is! String ||
        platform is! String ||
        proof is! String ||
        mode == null) {
      _reject(ch, msg('Invalid request'));
    }
    final safeName = cleanText(name, 40);
    final safePlatform = cleanText(platform, 16, fallback: 'unknown');

    // A trust key, the owner's password, or the current pairing code.
    final String key;
    final bool usedTrust;
    var usedPassword = false;
    String? srpProof;
    final auth = hello['auth'] ?? (hello['trusted'] == true ? 'trust' : 'code');
    if (auth == 'srp') {
      final pk = _trust.passwordKey;
      if (!s.passwordAccess || pk == null) {
        _reject(
          ch,
          '${s.deviceName} doesn\'t accept passwords. '
          'Use its pairing code.',
          code: 'no-password',
        );
      }
      if (_lockout.locked) {
        _reject(
          ch,
          msg('Too many wrong passwords. Try again in 10 minutes.'),
          code: 'locked',
        );
      }
      final srp = await _srpExchange(ch, hello, pk, id, nonce);
      if (srp == null) {
        _lockout.fail();
        // A short delay slows down guessing even before the lock.
        await Future<void>.delayed(const Duration(seconds: 2));
        _reject(ch, msg('Wrong password'), code: 'bad-password');
      }
      _lockout.success();
      key = srp.sessionKey;
      srpProof = srp.proof;
      usedTrust = false;
      usedPassword = true;
    } else if (auth == 'password') {
      // Older BeamX versions: still accepted, as only the connecting side
      // is at risk with this proof.
      final pk = _trust.passwordKey;
      if (!s.passwordAccess || pk == null) {
        _reject(
          ch,
          '${s.deviceName} doesn\'t accept passwords. '
          'Use its pairing code.',
          code: 'no-password',
        );
      }
      if (_lockout.locked) {
        _reject(
          ch,
          msg('Too many wrong passwords. Try again in 10 minutes.'),
          code: 'locked',
        );
      }
      if (!PairingService.constantTimeEquals(
        PairingService.proof(pk, nonce, id),
        proof,
      )) {
        _lockout.fail();
        // A short delay slows down guessing even before the lock.
        await Future<void>.delayed(const Duration(seconds: 2));
        _reject(ch, msg('Wrong password'), code: 'bad-password');
      }
      _lockout.success();
      key = pk;
      usedTrust = false;
      usedPassword = true;
    } else if (auth == 'trust') {
      final secret = _trust.secretFor(id);
      if (secret == null ||
          !PairingService.constantTimeEquals(
            PairingService.proof(secret, nonce, id),
            proof,
          )) {
        _reject(
          ch,
          '${s.deviceName} no longer trusts this device. '
          'Enter its pairing code.',
          code: 'untrusted',
        );
      }
      key = secret;
      usedTrust = true;
    } else if (auth == 'srp-code') {
      final srp = await _srpExchange(ch, hello, _pairing.code.value, id, nonce);
      if (srp == null) {
        _pairing.recordFailure();
        // Like wrong passwords, slow down guessing.
        await Future<void>.delayed(const Duration(seconds: 2));
        _reject(ch, msg('Wrong pairing code'), code: 'bad-code');
      }
      key = srp.sessionKey;
      srpProof = srp.proof;
      usedTrust = false;
    } else {
      // Older BeamX versions send an HMAC proof of the code.
      key = _pairing.code.value;
      usedTrust = false;
      if (!_pairing.verify(nonce, id, proof)) {
        // Like wrong passwords, slow down guessing.
        await Future<void>.delayed(const Duration(seconds: 2));
        _reject(ch, msg('Wrong pairing code'), code: 'bad-code');
      }
    }
    if (mode == StreamMode.view && !ScreenCapture.supported) {
      _reject(ch, ScreenCapture.unsupportedReason);
    }
    // Only after the other device proved itself, so strangers can't put
    // their own text in the version banner.
    _checkVersion(hello['app'], safeName);
    // Parsed before accepting, so a bad value can't end the session right
    // after the other device was told it may start.
    final own = StreamQuality.fromSettings(_settings.value);
    final theirQuality = mode == StreamMode.view
        ? StreamQuality.fromJson(hello['quality'], own)
        : own;

    var grantTrust = false;
    var allowControl = usedPassword && s.passwordControl;
    final skipApproval =
        (usedTrust && s.autoConnectTrusted) || (usedPassword && !s.passwordAsk);
    if (s.requireApproval && !skipApproval) {
      final req = IncomingRequest(
        name: safeName,
        platform: safePlatform,
        address: address,
        mode: mode,
        alreadyTrusted: usedTrust,
      );
      pending.value = req;
      // If the other device gives up while waiting, close the prompt.
      unawaited(ch.closed.then((_) => req.decline()));
      final ok = await req.decided.timeout(
        const Duration(seconds: 60),
        onTimeout: () {
          req.decline();
          return false;
        },
      );
      pending.value = null;
      if (!ok) {
        _reject(ch, '${s.deviceName} declined the request', code: 'declined');
      }
      grantTrust = req.trust && !usedTrust;
      allowControl = req.control || allowControl;
    }

    // One-time code: the next pairing needs a new one.
    if (!usedTrust && !usedPassword) _pairing.regenerate();

    ch.send({
      't': 'accept',
      'name': s.deviceName,
      'srp': ?srpProof,
      if (mode == StreamMode.share) 'quality': own.toJson(),
    });

    final role = mode == StreamMode.view
        ? SessionRole.sharer
        : SessionRole.viewer;
    Map<String, Object>? trustPayload;
    if (grantTrust) {
      final secret = _trust.trust(
        id: id,
        name: safeName,
        platform: safePlatform,
      );
      trustPayload = {..._me(), 'secret': secret};
    }
    _begin(
      BeamSession(
        role: role,
        peerName: safeName,
        channel: ch,
        code: key,
        quality: theirQuality,
        link: DataLink(
          peerName: safeName,
          settings: _settings,
          transfers: _transfers,
          trust: _trust,
          isSharer: role == SessionRole.sharer,
          allowControl: allowControl && role == SessionRole.sharer,
          expectedPeerId: id,
          trustToSend: trustPayload,
        ),
        iceServers: iceServers,
        overInternet: overInternet,
        wantMic: role == SessionRole.viewer && s.micSharing,
      ),
    );
  }

  /// Runs the host side of SRP with [secret] (the password key or the
  /// pairing code). Returns null if the other device's proof is wrong.
  Future<SrpServer?> _srpExchange(
    SignalingChannel ch,
    Map<String, dynamic> hello,
    String secret,
    String clientId,
    String nonce,
  ) async {
    final aHex = hello['srpA'];
    final srp = aHex is String
        ? SrpServer.start(
            passwordKey: secret,
            hostId: _trust.deviceId,
            clientId: clientId,
            nonce: nonce,
            aHex: aHex,
          )
        : null;
    if (srp == null) _reject(ch, msg('Invalid request'));
    ch.send({'t': 'srp-b', 'B': srp.publicValue});
    final m = await ch.next('srp-m1', timeout: const Duration(seconds: 10));
    final m1 = m['m1'];
    return m1 is String && srp.verifyClient(m1) ? srp : null;
  }

  /// Finds the device with [internetId]: on the local network first (even
  /// if it's hidden), otherwise through the internet server.
  Future<PeerDevice> resolveId(String internetId) async {
    if (internetId == myId) {
      throw SignalingException(msg('That\'s this device\'s own ID'));
    }
    final local = await _discovery.findById(internetId);
    if (local != null) return local;
    await _waitForRelay();
    if (relayStatus.value.state == RelayState.online) {
      return PeerDevice.internet(internetId);
    }
    throw SignalingException(
      relayStatus.value.state == RelayState.off
          ? msg(
              'No device with that ID on this network. To reach devices '
              'elsewhere, turn on Connect from anywhere in Settings.',
            )
          : msg(
              'No device with that ID on this network, and the internet '
              'server isn\'t connected right now.',
            ),
    );
  }

  /// Waits a few seconds for the internet server connection if it's being
  /// (re)made, e.g. right after the app came back from the background.
  Future<void> _waitForRelay() async {
    final relay = _relay;
    if (relay == null || relayStatus.value.state == RelayState.online) return;
    relay.refresh();
    final online = Completer<void>();
    void check() {
      if (relayStatus.value.state == RelayState.online && !online.isCompleted) {
        online.complete();
      }
    }

    relayStatus.addListener(check);
    try {
      await online.future.timeout(const Duration(seconds: 8));
    } on TimeoutException {
      // dial() reports that the server isn't connected.
    } finally {
      relayStatus.removeListener(check);
    }
  }

  /// True if [peer] gave this device a trust key, so no code is needed.
  bool isTrustedBy(PeerDevice peer) => _trust.keyFor(peer.id) != null;

  /// Connects to [peer] with the pairing [code] shown on it, or with a
  /// saved trust key if [code] is null. Completes when the other device
  /// accepts; throws a [SignalingException] with a readable message otherwise.
  Future<BeamSession> connect({
    required PeerDevice peer,
    required String? code,
    required StreamMode mode,
    bool allowControl = false,
    String? password,
  }) async {
    if (busy) {
      throw SignalingException(msg('Finish the current session first'));
    }
    if (mode == StreamMode.share && !ScreenCapture.supported) {
      throw SignalingException(ScreenCapture.unsupportedReason);
    }
    _handshaking = true;
    final attempt = ++_attempt;
    DiagLog.add(
      'connecting to ${peer.viaInternet ? 'internet ID ${peer.internetId}' : peer.address} '
      '(${mode.name}, ${password != null
          ? 'password'
          : code != null
          ? 'code'
          : 'trusted'})',
    );
    try {
      final SignalingChannel ch;
      var target = peer;
      if (peer.internetId case final internetId?) {
        final relay = _relay;
        if (relay == null) {
          throw SignalingException(
            msg('Turn on Connect from anywhere in Settings first'),
          );
        }
        await _waitForRelay();
        ch = SignalingChannel(await relay.dial(internetId));
      } else {
        SignalingChannel? local;
        try {
          local = await SignalingChannel.connect(peer.address, peer.port);
        } catch (e) {
          DiagLog.add(
            'local connection to ${peer.address}:${peer.port} failed: $e',
          );
        }
        if (local != null) {
          ch = local;
        } else {
          // Seen on this network, but its connection port can't be
          // reached: a firewall, Wi-Fi that keeps devices apart, a VPN.
          // Try the same device through the internet server instead.
          final relay = _relay;
          if (relay == null || _cancelledAttempt == attempt) {
            throw SignalingException(
              tr(
                'Can\'t reach {name} on this network. Turn on Connect from '
                'anywhere on both devices, or check that BeamX is open on '
                'it and allowed through its firewall.',
                {'name': peer.name},
              ),
            );
          }
          final id = InternetId.of(peer.id);
          DiagLog.add('trying the internet server instead (ID $id)');
          target = PeerDevice.internet(
            id,
            id: peer.id,
            name: peer.name,
            platform: peer.platform,
          );
          try {
            await _waitForRelay();
            ch = SignalingChannel(await relay.dial(id));
          } catch (e) {
            DiagLog.add('internet fallback failed: $e');
            throw SignalingException(
              tr(
                'Can\'t reach {name} on this network or over the internet. '
                'Check that BeamX is open on it and Connect from anywhere '
                'is on there too.',
                {'name': peer.name},
              ),
            );
          }
        }
      }
      final internetId = target.internetId;
      if (_cancelledAttempt == attempt) {
        ch.close('cancelled');
        throw SignalingException(msg('Cancelled'));
      }
      _outgoing = ch;
      try {
        final session = await _handshakeAsClient(
          ch,
          target,
          code,
          password,
          mode,
          allowControl,
          internetId != null ? _internetIceServers : _localIceServers,
          overInternet: internetId != null,
        );
        DiagLog.add('connected, starting stream');
        return session;
      } on SignalingException catch (e) {
        DiagLog.add('connection failed: ${e.message}');
        ch.close('failed');
        throw _localized(e, peer.name);
      } catch (e) {
        DiagLog.add('connection failed: $e');
        ch.close('failed');
        rethrow;
      }
    } finally {
      _handshaking = false;
      _outgoing = null;
    }
  }

  Future<BeamSession> _handshakeAsClient(
    SignalingChannel ch,
    PeerDevice peer,
    String? code,
    String? password,
    StreamMode mode,
    bool allowControl,
    List<Map<String, dynamic>> iceServers, {
    required bool overInternet,
  }) async {
    final challenge = await ch.next(
      'challenge',
      timeout: const Duration(seconds: 10),
    );
    final nonce = challenge['nonce'];
    final hostId = challenge['id'];
    if (nonce is! String ||
        nonce.length > 100 ||
        hostId is! String ||
        hostId.length > 64) {
      throw SignalingException(
        msg('Not a BeamX device, or an older BeamX version'),
      );
    }
    // Over the internet, check that the answering device's ID matches the
    // one we dialed. This stops mix-ups; SRP (below) is what stops a device
    // that only pretends to be the host from learning anything useful.
    final dialed = peer.internetId;
    if (dialed != null && InternetId.of(hostId) != dialed) {
      throw SignalingException(
        tr(
          'Security check failed: the device answering isn\'t the real '
          '{id}. Nothing was sent.',
          {'id': InternetId.format(dialed)},
        ),
      );
    }
    final trustKey = code == null && password == null
        ? _trust.keyFor(hostId)
        : null;
    final passwordKey = password == null
        ? null
        : await PasswordAuth.deriveKey(password, hostId);
    final key = code ?? passwordKey ?? trustKey;
    if (key == null) {
      throw SignalingException(
        tr('Enter the password or pairing code of {name}', {'name': peer.name}),
        code: 'need-code',
      );
    }
    // Passwords only go through SRP, which gives a device pretending to
    // be the host nothing to guess the password from. Older hosts don't
    // support it, so they can't be reached with a password any more.
    SrpClient? srp;
    if (passwordKey != null) {
      if (challenge['srp'] != 1) {
        throw SignalingException(
          tr(
            'Update BeamX on {name} to connect with a password, or use its '
            'pairing code.',
            {'name': peer.name},
          ),
          code: 'update-needed',
        );
      }
      srp = SrpClient(
        passwordKey: passwordKey,
        hostId: hostId,
        clientId: _trust.deviceId,
        nonce: nonce,
      );
    } else if (code != null) {
      // Pairing codes use SRP too, so a device pretending to be the host
      // can't work the code out from the proof. Every host since 1.1.0
      // supports it; refusing the old proof stops a fake host from
      // asking for it.
      if (challenge['srp'] != 1) {
        throw SignalingException(
          tr(
            'Update BeamX on {name} to connect to it, or use the same '
            'version on both devices.',
            {'name': peer.name},
          ),
          code: 'update-needed',
        );
      }
      srp = SrpClient(
        passwordKey: code,
        hostId: hostId,
        clientId: _trust.deviceId,
        nonce: nonce,
      );
    }
    final auth = srp != null
        ? (passwordKey != null ? 'srp' : 'srp-code')
        : trustKey != null
        ? 'trust'
        : 'code';

    final s = _settings.value;
    final own = StreamQuality.fromSettings(s);
    ch.send({
      't': 'hello',
      'v': SignalingChannel.protocolVersion,
      ..._me(),
      'mode': mode.name,
      'trusted': trustKey != null,
      'auth': auth,
      'proof': srp != null
          ? ''
          : PairingService.proof(key, nonce, _trust.deviceId),
      'srpA': ?srp?.publicValue,
      if (mode == StreamMode.view) 'quality': own.toJson(),
    });

    if (srp != null) {
      final reply = await ch.next(
        'srp-b',
        timeout: const Duration(seconds: 20),
      );
      final b = reply['B'];
      final m1 = b is String ? srp.respond(b) : null;
      if (m1 == null) {
        throw SignalingException(
          tr('Security check failed: {name} sent an invalid reply.', {
            'name': peer.name,
          }),
        );
      }
      ch.send({'t': 'srp-m1', 'm1': m1});
    }

    // Waits while the other person decides.
    // An "untrusted" refusal isn't authenticated, so the saved key is kept
    // (a fake host could otherwise delete it); the code the user enters
    // next replaces it.
    final accept = await ch.next(
      'accept',
      timeout: const Duration(seconds: 75),
    );
    // The host must prove it knows the password key or code too.
    if (srp != null) {
      final m2 = accept['srp'];
      if (m2 is! String || !srp.verifyHost(m2)) {
        throw SignalingException(
          msg(
            'Security check failed: the device answering doesn\'t know the '
            'password or code. Nothing was shared.',
          ),
        );
      }
    }
    final role = mode == StreamMode.view
        ? SessionRole.viewer
        : SessionRole.sharer;
    final acceptName = accept['name'];
    final peerName = acceptName is String
        ? cleanText(acceptName, 40)
        : peer.name;
    _checkVersion(challenge['app'], peerName);
    final session = BeamSession(
      role: role,
      peerName: peerName,
      channel: ch,
      // With SRP the offer and answer are authenticated with the fresh
      // session key instead of the password key.
      code: srp?.sessionKey ?? key,
      quality: role == SessionRole.sharer
          ? StreamQuality.fromJson(accept['quality'], own)
          : own,
      link: DataLink(
        peerName: peerName,
        settings: _settings,
        transfers: _transfers,
        trust: _trust,
        isSharer: role == SessionRole.sharer,
        allowControl: allowControl && role == SessionRole.sharer,
        expectedPeerId: hostId,
      ),
      iceServers: iceServers,
      overInternet: overInternet,
      wantMic: role == SessionRole.viewer && s.micSharing,
    );
    _begin(session);
    return session;
  }

  void _begin(BeamSession s) {
    session.value = s;
    unawaited(s.start());
    s.ended.then((_) {
      if (session.value == s) session.value = null;
    });
  }

  /// The other device's refusal in this device's language. Reasons that
  /// name the other device arrive in English, so they're rebuilt here from
  /// their code; the rest are translated by [SignalingException.toString].
  static SignalingException _localized(SignalingException e, String peer) {
    final text = switch (e.code) {
      'no-password' => tr(
        '{name} doesn\'t accept passwords. Use its pairing code.',
        {'name': peer},
      ),
      'untrusted' => tr(
        '{name} no longer trusts this device. Enter its pairing code.',
        {'name': peer},
      ),
      'declined' => tr('{name} declined the request', {'name': peer}),
      _ => null,
    };
    return text == null ? e : SignalingException(text, code: e.code);
  }

  Never _reject(SignalingChannel ch, String reason, {String? code}) {
    ch.send({'t': 'reject', 'reason': reason, 'code': ?code});
    throw SignalingException(reason, code: code);
  }
}
