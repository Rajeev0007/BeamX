import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../l10n/strings.dart';
import '../../models/peer_device.dart';
import '../../services/internet/internet_relay.dart';
import '../../services/security/trust_store.dart';
import '../pairing/pairing_sheet.dart';
import '../../widgets/liquid.dart';

/// Devices that trust this one, reachable over the internet with one tap.
class InternetTrustedDevices extends StatelessWidget {
  const InternetTrustedDevices({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<RelayStatus>(
      valueListenable: scope.connection.relayStatus,
      builder: (context, relay, _) =>
          ValueListenableBuilder<List<TrustedDevice>>(
            valueListenable: scope.trust.trustsMe,
            builder: (context, list, _) {
              if (relay.state != RelayState.online || list.isEmpty) {
                return const SizedBox.shrink();
              }
              return Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                child: GlassCard(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                        child: Text(
                          tr('Your trusted devices · over the internet'),
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: scheme.primary,
                              ),
                        ),
                      ),
                      for (final d in list)
                        ListTile(
                          leading: const Icon(Icons.public_rounded),
                          title: Text(d.name),
                          subtitle: Text(
                            tr('Internet ID {id}', {
                              'id': InternetId.format(InternetId.of(d.id)),
                            }),
                          ),
                          trailing: const Icon(Icons.arrow_forward_rounded),
                          onTap: () => showPairingSheet(
                            context,
                            peer: PeerDevice.internet(
                              InternetId.of(d.id),
                              id: d.id,
                              name: d.name,
                              platform: d.platform,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
    );
  }
}
