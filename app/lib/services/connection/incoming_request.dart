import 'dart:async';

enum StreamMode {
  /// The connecting device wants to see this device's screen.
  view,

  /// The connecting device wants to show its screen on this device.
  share,
}

/// A device asking to connect, waiting for the user to accept or decline.
class IncomingRequest {
  IncomingRequest({
    required this.name,
    required this.platform,
    required this.address,
    required this.mode,
    required this.alreadyTrusted,
  });

  final String name;
  final String platform;
  final String address;
  final StreamMode mode;

  /// True if this device is trusted already (no need to offer trust).
  final bool alreadyTrusted;

  /// Set by [accept]: let this device connect without a code next time.
  bool trust = false;

  /// Set by [accept]: let the viewer control this device.
  bool control = false;

  final _decision = Completer<bool>();

  /// Completes when the request is accepted, declined or expires.
  Future<bool> get decided => _decision.future;

  void accept({bool trust = false, bool control = false}) {
    this.trust = trust;
    this.control = control;
    if (!_decision.isCompleted) _decision.complete(true);
  }

  void decline() {
    if (!_decision.isCompleted) _decision.complete(false);
  }
}
