import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/app_scope.dart';
import 'core/platform.dart';
import 'l10n/strings.dart';
import 'services/connection/connection_service.dart';
import 'services/connection/discovery_service.dart';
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
    // A new language: rebuild every screen that's open, keeping its state.
    if (AppStrings.use(s.language)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        void rebuild(Element e) {
          e.markNeedsBuild();
          e.visitChildren(rebuild);
        }

        WidgetsBinding.instance.rootElement?.visitChildren(rebuild);
      });
    }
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
  final connection = ConnectionService(
    settings,
    pairing,
    trust,
    transfers,
    discovery,
  );
  // The shell starts the network services after the Terms are accepted.
  runApp(
    BeamXApp(
      services: AppServices(
        settings: settings,
        discovery: discovery,
        pairing: pairing,
        connection: connection,
        trust: trust,
        transfers: transfers,
      ),
    ),
  );
}
