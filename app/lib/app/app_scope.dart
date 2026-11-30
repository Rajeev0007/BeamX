import 'package:flutter/widgets.dart';

import '../services/connection/connection_service.dart';
import '../services/connection/discovery_service.dart';
import '../services/security/pairing_service.dart';
import '../services/security/trust_store.dart';
import '../services/session/transfer_service.dart';
import '../services/storage/settings_store.dart';

/// The app-wide services, created once at startup.
class AppServices {
  const AppServices({
    required this.settings,
    required this.discovery,
    required this.pairing,
    required this.connection,
    required this.trust,
    required this.transfers,
  });

  final SettingsStore settings;
  final DiscoveryService discovery;
  final PairingService pairing;
  final ConnectionService connection;
  final TrustStore trust;
  final TransferService transfers;

  /// Starts finding nearby devices and accepting connections. Called once
  /// the user has accepted the Terms, so nothing is announced on the
  /// network before that.
  void start() {
    discovery.start();
    connection.start();
  }
}

/// Makes [AppServices] available to every screen.
class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.services, required super.child});

  final AppServices services;

  SettingsStore get settings => services.settings;
  DiscoveryService get discovery => services.discovery;
  PairingService get pairing => services.pairing;
  ConnectionService get connection => services.connection;
  TrustStore get trust => services.trust;
  TransferService get transfers => services.transfers;

  static AppScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope not found in the widget tree');
    return scope!;
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) => false;
}
