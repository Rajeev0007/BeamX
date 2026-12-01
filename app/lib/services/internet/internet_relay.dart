import 'dart:math';

import 'package:flutter/foundation.dart';

import '../connection/signaling.dart';

export '../../core/internet_id.dart';

enum RelayState { off, connecting, online, error }

@immutable
class RelayStatus {
  const RelayStatus(this.state, {this.internetId, this.message});
  final RelayState state;

  /// This device's 9-digit Internet ID while online.
  final String? internetId;
  final String? message;
}

/// A way to reach devices over the internet: your own BeamX server
/// (RelayClient) or the free public server (PeerJsRelay).
abstract class InternetRelay {
  ValueNotifier<RelayStatus> get status;

  /// STUN/TURN servers to use for internet sessions.
  List<Map<String, dynamic>> get iceServers;

  void start();
  void stop();

  /// Retries at once if the server connection is down and waiting to
  /// retry (e.g. the app comes back from the background, where the wait
  /// may have grown to a minute).
  void refresh();

  /// Rings the device with [internetId]. Throws if it's offline or busy.
  Future<SignalingTransport> dial(String internetId);
}

/// A random 16-hex-digit session ID for a relayed signaling session.
String newRelaySessionId() {
  final r = Random.secure();
  return List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join();
}
