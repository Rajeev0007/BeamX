import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../l10n/strings.dart';
import '../../models/peer_device.dart';
import '../../services/connection/discovery_service.dart';
import '../../widgets/app_footer.dart';
import '../../widgets/appear_in.dart';
import '../../widgets/info_banner.dart';
import '../../widgets/page_header.dart';
import '../../widgets/radar.dart';
import '../pairing/pairing_sheet.dart';
import '../pairing/qr_scan_screen.dart';
import 'connect_to_id.dart';
import 'device_card.dart';
import 'internet_trusted.dart';
import 'this_device_card.dart';

class DevicesScreen extends StatelessWidget {
  const DevicesScreen({super.key});

  Future<void> _scan(BuildContext context) async {
    final result = await Navigator.of(context).push<ScannedPairing>(
      MaterialPageRoute(builder: (_) => const QrScanScreen()),
    );
    if (result == null || !context.mounted) return;
    await showPairingSheet(context, peer: result.peer, code: result.code);
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: PageHeader(
            title: tr('Devices'),
            subtitle: tr('Connect to share or view a screen'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (qrScanSupported) ...[
                  IconButton.filledTonal(
                    tooltip: tr('Scan pairing QR'),
                    onPressed: () => _scan(context),
                    icon: const Icon(Icons.qr_code_scanner_rounded),
                  ),
                  const SizedBox(width: 8),
                ],
                FilledButton.tonalIcon(
                  onPressed: () => showPairingSheet(context),
                  icon: const Icon(Icons.qr_code_2_rounded),
                  label: Text(tr('Pair')),
                ),
              ],
            ),
          ),
        ),
        const SliverToBoxAdapter(child: ThisDeviceCard()),
        const SliverToBoxAdapter(child: ConnectToId()),
        for (final message in [
          scope.connection.versionMismatch,
          scope.connection.serverError,
          scope.discovery.error,
        ])
          SliverToBoxAdapter(child: InfoBannerListener(message: message)),
        const SliverToBoxAdapter(child: InternetTrustedDevices()),
        ValueListenableBuilder<List<PeerDevice>>(
          valueListenable: scope.discovery.peers,
          builder: (context, peers, _) {
            if (peers.isEmpty) {
              return const SliverFillRemaining(
                hasScrollBody: false,
                child: _EmptyState(),
              );
            }
            return SliverPadding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 340,
                  mainAxisExtent: 168,
                  crossAxisSpacing: 16,
                  mainAxisSpacing: 16,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, i) => AppearIn(
                    key: ValueKey(peers[i].id),
                    delay: i * 60,
                    child: DeviceCard(peer: peers[i]),
                  ),
                  childCount: peers.length,
                ),
              ),
            );
          },
        ),
        const SliverToBoxAdapter(child: AppFooter()),
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Radar(
              child: CircleAvatar(
                radius: 28,
                backgroundColor: scheme.primary,
                child: Icon(
                  Icons.wifi_tethering_rounded,
                  color: scheme.onPrimary,
                ),
              ),
            ),
            const SizedBox(height: 24),
            Text(
              tr('Looking for devices…'),
              style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              DiscoveryService.canBroadcast
                  ? tr(
                      'Open BeamX on another device on the same Wi-Fi,\n'
                      'or tap Pair to connect with a code.',
                    )
                  : tr('Tap Pair to connect with a code or QR.'),
              textAlign: TextAlign.center,
              style: t.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
