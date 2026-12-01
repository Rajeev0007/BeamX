import 'dart:ui' show AppExitResponse;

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
  String? orientation;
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
    // A platform call: only when the setting really changed.
    if (AppPlatform.isMobile && s.orientation != orientation) {
      orientation = s.orientation;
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
  // Settings changed in quick succession (sliders) are saved once they
  // settle; save at once when the app goes to the background or closes.
  AppLifecycleListener(
    onStateChange: (state) {
      if (state == AppLifecycleState.resumed) {
        connection.appResumed();
      } else {
        settings.flush();
      }
    },
    // Desktop: closing the window. Save before the app exits.
    onExitRequested: () async {
      try {
        await settings.flush();
      } catch (_) {}
      return AppExitResponse.exit;
    },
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
