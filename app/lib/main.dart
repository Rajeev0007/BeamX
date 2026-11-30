import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/app_scope.dart';
import 'core/platform.dart';
import 'services/connection/connection_service.dart';
import 'services/connection/discovery_service.dart';
import 'services/platform/save_location.dart';
import 'services/platform/window_control.dart';
import 'services/security/pairing_service.dart';
import 'services/security/trust_store.dart';
import 'services/session/transfer_service.dart';
import 'services/storage/settings_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await WindowControl.init();
  final settings = await SettingsStore.load();
  final trust = await TrustStore.load();
  void applyDeviceSettings() {
    final s = settings.value;
    SaveLocation.custom = s.saveFolder;
    if (AppPlatform.isMobile) {
      SystemChrome.setPreferredOrientations(switch (s.orientation) {
        'portrait' => const [DeviceOrientation.portraitUp],
        'landscape' => const [
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ],
        _ => const <DeviceOrientation>[],
      });
    }
  }

  applyDeviceSettings();
  settings.addListener(applyDeviceSettings);
  final discovery = DiscoveryService(settings, trust.deviceId);
  final pairing = PairingService();
  final transfers = TransferService();
  final connection = ConnectionService(settings, pairing, trust, transfers, discovery);
  runApp(BeamXApp(
    services: AppServices(
      settings: settings,
      discovery: discovery,
      pairing: pairing,
      connection: connection,
      trust: trust,
      transfers: transfers,
    ),
  ));
  discovery.start();
  connection.start();
}
