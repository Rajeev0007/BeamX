import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../core/format.dart';
import '../../core/internet_id.dart';
import '../../core/platform.dart';
import '../../l10n/strings.dart';
import '../../models/peer_device.dart';
import '../storage/settings_store.dart';

/// Finds other BeamX devices on the same local network.
///
/// Each device broadcasts a small JSON announcement over UDP every
/// [_interval] and listens for announcements from others. Packets are
/// untrusted input, so they are size-limited and strictly validated.
///
/// Note: iOS blocks UDP broadcast unless Apple grants a special entitlement,
/// so on iOS this service only listens; pairing by QR code or IP address is
/// used there instead.
class DiscoveryService {
  DiscoveryService(this._settings, this.selfId);

  static const discoveryPort = 47801;
  static const _magic = 'beamx';
  static const _protocolVersion = 1;
  static const _maxPacketBytes = 1024;
  static const _interval = Duration(seconds: 2);
  static const _expireAfter = Duration(seconds: 8);

  final SettingsStore _settings;

  /// This device's permanent ID (see TrustStore).
  final String selfId;

  final ValueNotifier<List<PeerDevice>> peers = ValueNotifier(const []);
  final ValueNotifier<String?> error = ValueNotifier(null);

  final Map<String, PeerDevice> _peers = {};
  RawDatagramSocket? _socket;
  Timer? _timer;

  static bool get canBroadcast => !kIsWeb && !Platform.isIOS;

  bool _starting = false;

  Future<void> start() async {
    // A second call while the first is still binding would open a second
    // socket and timer.
    if (kIsWeb || _socket != null || _starting) return;
    _starting = true;
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        discoveryPort,
        reuseAddress: true,
      );
      socket.broadcastEnabled = true;
      socket.listen((event) {
        if (event == RawSocketEvent.read) {
          final dg = socket.receive();
          if (dg != null) _handle(dg);
        }
      });
      _socket = socket;
      error.value = null;
      _timer = Timer.periodic(_interval, (_) => _tick());
      _tick();
    } on SocketException catch (e) {
      error.value = tr('Local discovery unavailable: {error}', {
        'error': e.message,
      });
    } finally {
      _starting = false;
    }
  }

  List<int> _announcement({bool hidden = false}) {
    final s = _settings.value;
    return utf8.encode(
      jsonEncode({
        'app': _magic,
        'v': _protocolVersion,
        'id': selfId,
        'name': s.deviceName,
        'platform': AppPlatform.name,
        'port': s.port,
        if (hidden) 'hidden': true,
      }),
    );
  }

  late final String _myInternetId = InternetId.of(selfId);
  final Map<String, Completer<PeerDevice>> _finding = {};

  /// Looks for the device with [internetId] on the local network, including
  /// hidden devices (they answer only someone who knows their exact ID).
  Future<PeerDevice?> findById(
    String internetId, {
    Duration timeout = const Duration(milliseconds: 1500),
  }) async {
    for (final p in peers.value) {
      if (InternetId.of(p.id) == internetId) return p;
    }
    if (_socket == null || !canBroadcast) return null;
    final c = _finding.putIfAbsent(internetId, Completer.new);
    final query = utf8.encode(
      jsonEncode({'app': _magic, 'v': _protocolVersion, 'q': internetId}),
    );
    for (final target in {'255.255.255.255', ..._subnetBroadcasts}) {
      try {
        _socket?.send(query, InternetAddress(target), discoveryPort);
      } on SocketException catch (_) {}
    }
    try {
      return await c.future.timeout(timeout);
    } on TimeoutException {
      return null;
    } finally {
      _finding.remove(internetId);
    }
  }

  void _tick() {
    final s = _settings.value;
    if (canBroadcast && s.discoverable) {
      final packet = _announcement();
      // 255.255.255.255 only leaves through the default network, so also
      // send to each network's own broadcast address. This makes discovery
      // work over a phone hotspot or USB tethering next to Wi-Fi.
      for (final target in {'255.255.255.255', ..._subnetBroadcasts}) {
        try {
          _socket?.send(packet, InternetAddress(target), discoveryPort);
        } on SocketException catch (_) {
          // Some networks refuse broadcasts; the others still work.
        }
      }
    }
    if (++_ticks % 5 == 1) _refreshInterfaces();
    _prune();
  }

  int _ticks = 0;
  Set<String> _subnetBroadcasts = {};

  /// Assumes /24 networks, which home Wi-Fi, hotspots and tethering use.
  Future<void> _refreshInterfaces() async {
    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      _subnetBroadcasts = {
        for (final i in ifaces)
          for (final a in i.addresses)
            if (!a.isLoopback && !a.isLinkLocal)
              '${a.address.substring(0, a.address.lastIndexOf('.'))}.255',
      };
    } catch (_) {}
  }

  void _handle(Datagram dg) {
    if (dg.data.length > _maxPacketBytes) return;
    // Someone asks for our exact ID: answer them directly, even if hidden.
    try {
      final j = jsonDecode(utf8.decode(dg.data));
      if (j is Map && j['app'] == _magic && j['q'] is String) {
        if (j['q'] == _myInternetId && !Platform.isIOS) {
          _socket?.send(
            _announcement(hidden: !_settings.value.discoverable),
            dg.address,
            dg.port,
          );
        }
        return;
      }
    } catch (_) {
      return;
    }
    final peer = parseAnnouncement(dg.data, dg.address.address, selfId);
    if (peer == null) return;
    final waiting = _finding[InternetId.of(peer.id)];
    if (waiting != null && !waiting.isCompleted) waiting.complete(peer);
    if (peer.hidden) return; // never listed
    _peers[peer.id] = peer;
    _publish();
  }

  /// Parses and validates an announcement packet. Returns null if invalid
  /// or if it came from this device.
  @visibleForTesting
  static PeerDevice? parseAnnouncement(
    List<int> data,
    String address,
    String selfId,
  ) {
    try {
      final j = jsonDecode(utf8.decode(data));
      if (j is! Map) return null;
      if (j['app'] != _magic || j['v'] != _protocolVersion) return null;
      final id = j['id'];
      final name = j['name'];
      final platform = j['platform'];
      final port = j['port'];
      if (id is! String || id.length > 64 || id == selfId) return null;
      if (name is! String || platform is! String || port is! int) return null;
      if (port < 1 || port > 65535) return null;
      return PeerDevice(
        id: id,
        name: cleanText(name, 40),
        platform: cleanText(platform, 16, fallback: 'unknown').toLowerCase(),
        address: address,
        port: port,
        lastSeen: DateTime.now(),
        hidden: j['hidden'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  void _prune() {
    final now = DateTime.now();
    final before = _peers.length;
    _peers.removeWhere((_, p) => now.difference(p.lastSeen) > _expireAfter);
    if (_peers.length != before) _publish();
  }

  void _publish() {
    final list = _peers.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    peers.value = List.unmodifiable(list);
  }

  void dispose() {
    _timer?.cancel();
    _socket?.close();
    _socket = null;
  }
}
